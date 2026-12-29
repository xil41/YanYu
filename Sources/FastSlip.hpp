#pragma once
#include <array>
#include <cstring>
// Enumerate valid one-edit paths without allocating edited strings. The
// reverse automaton and scoring rules are identical to SlipGraph.enumerate.
// Only paths with a reachable left prefix are forwarded to Swift.
namespace YYSuffix {
struct Keyboard {
 std::array<uint32_t,26> neighbours{};
 std::array<uint8_t,26> row{};
 constexpr Keyboard(){
  const char* rows[]={"qwertyuiop","asdfghjkl","zxcvbnm"};
  int width[]={10,9,7};
  for(int y=0;y<3;y++)for(int x=0;x<width[y];x++){
   int k=rows[y][x]-97;row[k]=y;
   for(int r=0;r<3;r++)for(int j=0;j<width[r];j++)
     if(j-x<=1&&x-j<=1&&y-r<=1&&r-y<=1&&(r!=y||x!=j))neighbours[k]|=1u<<(rows[r][j]-97);
  }
 }
};
static constexpr Keyboard keyboard{};
}
extern "C" int32_t yySuffixEdits(const uint32_t *graph,
 const uint32_t* ranks,int root,int length,int entryCount,int big,
 const uint8_t *key,int n,const intptr_t *boundaries,uint64_t *out) {
 using namespace YYSuffix;
 struct Cursor{unsigned state,rank;};
 auto read=[graph](unsigned p){return graph[p];};
 auto next=[&](Cursor &x,uint32_t arc){
  unsigned r=arc>>19;
  x.rank+=r<unsigned(big)?r:ranks[r-big];
  x.state=arc&524287;
  return x.state<unsigned(length);
 };
 auto step=[&](Cursor &x,unsigned letter){
  if(letter-97>=26)return false;
  unsigned bit=1u<<(letter-97),mask=read(x.state);
  if(!(mask&bit))return false;
  unsigned i=x.state+1+__builtin_popcount(mask&(bit-1));
  return i<unsigned(length)&&next(x,read(i));
 };
 int used=0;
 auto follow=[&](Cursor x,int i,unsigned kind,unsigned from,unsigned to,unsigned penalty){
  for(;;){
   if((read(x.state)&0x80000000u) && i<n && x.rank<unsigned(entryCount) && boundaries[i]<boundaries[i+1]){
    if(used>=128){used=129;return;}
    out[used++]=uint64_t(x.rank)|(uint64_t(i)<<32)|(uint64_t(kind)<<40)|(uint64_t(from)<<42)|(uint64_t(to)<<50)|(uint64_t(penalty-1)<<58);
   }
   if(!i||n-i>=21||!step(x,key[--i]))break;
  }
 };
 int i=n;
 Cursor x{unsigned(root),0};
 for(;;){
  unsigned typed=i?key[i-1]:0,last=i<n?key[i]:0;
  unsigned hdr=read(x.state),mask=hdr&0x3ffffff, start=x.state+1;
  unsigned adjacent=typed-97<26?keyboard.neighbours[typed-97]:0;
  while(mask){
   unsigned idx=__builtin_ctz(mask),c=idx+97;
   mask&=mask-1;
   if(start>=unsigned(length))return -1;
   Cursor y=x;
   auto arc=read(start++);
   if(!next(y,arc))continue;
   if(c!=last){
    unsigned penalty=c=='h'||c=='n'||c=='g'?44:(c=='a'||c=='e'||c=='i'||c=='o'||c=='u'?50:62);
    follow(y,i,0,0,c,penalty);
   }
   if(adjacent&(1u<<idx))follow(y,i-1,1,typed,c,keyboard.row[typed-97]==keyboard.row[idx]?55:62);
  }
  if(!i||n-i>20)break;
  if(last!=typed)follow(x,i-1,2,typed,0,(i>1&&key[i-2]==typed)?18:64);
  if(i>1&&key[i-2]!=typed){
   Cursor y=x;
   if(step(y,key[i-2])&&step(y,typed))follow(y,i-2,3,key[i-2],typed,24);
  }
  if(!step(x,key[--i]))break;
 }
 return used>128?-1:used;
}
