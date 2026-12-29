#pragma once
#include <cstdint>
#include <algorithm>
#include <cstring>

// Read the immutable word inventory produced by Tools/PackShared.py.
// Every initials posting is a 20-bit byte offset into a full word. The
// two lookup paths share pronunciations, text and exact integer weights.
namespace SharedWords {
using Byte=uint8_t;
template<typename T> inline T read(const Byte* p) {T x;std::memcpy(&x,p,sizeof x);return x;}
struct Hit {uint32_t weight,length;Byte utf8[24];};
static_assert(sizeof(Hit)==32);
// The layout table is prevalidated once when the mapping is opened.
struct Format {Byte n,b,size,used;uint32_t bias;};
static_assert(sizeof(Format)==8);
struct Table {
 const Byte *tab,*full,*wbody,*sym,*pos,*body;
 const uint16_t* sig;
 const uint16_t* third;
 unsigned count,wlen,nids,nbody;
 bool initials;
 Table(const Byte* t,const Byte* words,const uint16_t* bounds):tab(t),full(words),third(bounds){
   initials=tab!=full;
   count=read<uint32_t>(tab+4);
   wbody=full+read<uint32_t>(full+24);
   sym=full+read<uint32_t>(full+20);
   sig=reinterpret_cast<const uint16_t*>(tab+read<uint32_t>(tab+12));
   pos=tab+read<uint32_t>(tab+16);
   body=tab+read<uint32_t>(tab+24);
   nids=read<uint32_t>(full+32);
   wlen=read<uint32_t>(full+28)-read<uint32_t>(full+24);
   nbody=initials?74393:wlen;
 }
 inline Format form(const Byte*w)const{
   return read<Format>(sym+8*unsigned(*w));
 }
 inline unsigned bound(unsigned k)const{return read<uint32_t>(tab+64+4*k);}
 inline unsigned offset(unsigned i)const{
   unsigned a=read<uint32_t>(pos+3*(i>>4))&0xffffff;
   const Byte *r=pos+3*((count+16)>>4);
   if(!(a&0x800000))return a+r[i];
   unsigned p=count+1+(a&0x7fffff)+3*(i&15);
   return p+3<=unsigned(body-r)?read<uint32_t>(r+p)&0xffffff:nbody;
 }
 inline unsigned ref(unsigned p)const{
   return initials?((read<uint32_t>(body+5*(p>>1)+2*(p&1))>>((p&1)*4))&1048575):p;
 }
 inline const Byte* row(unsigned i)const{
   unsigned p=offset(i);if(p>=nbody)return nullptr;
   unsigned k=ref(p);
   return k<wlen && k+form(wbody+k).size<=wlen?wbody+k:nullptr;
 }
 // Words are byte-aligned. Only the last record needs the file's zero pad.
 inline uint32_t symbol(const Byte* word,unsigned off,unsigned bits)const{
   unsigned id=(read<uint32_t>(word+1+(off>>3))>>(off&7))&((1u<<bits)-1);
   return id<nids?read<uint32_t>(sym+2048+4*id):0;
 }
 static inline unsigned weight(const Byte* w,Format f){
   unsigned shift=f.b*f.n;
   return f.bias+((read<uint32_t>(w+1+(shift>>3))>>(shift&7))&((1u<<f.used)-1));
 }
 inline bool fill(const Byte*w,Hit& hit,unsigned floor=0)const{
   if(!w)return false;
   auto d=form(w);
   if(d.size>unsigned(wbody+wlen-w))return false;
   unsigned n=d.n,b=d.b;
   auto f=weight(w,d);
   if(f<=floor)return false;
   hit.weight=f;hit.length=3*n;
   for(unsigned j=0;j<n;j++){
      uint16_t u=uint16_t(symbol(w,j*b,b));
      if(!u)return false;
      Byte*o=hit.utf8+j*3;
      o[0]=224|(u>>12);o[1]=128|((u>>6)&63);o[2]=128|(u&63);
   }
   return true;
 }
 // Reconstruct spelling only on long suffix ties or explicit syllable cuts.
 inline int compare(unsigned i,const Byte* key,unsigned n,bool prefix,unsigned skip=0)const{
   auto w=row(i);if(!w)return 1;
   auto d=form(w);
   unsigned m=d.n,b=d.b,at=initials?skip:0;
   for(unsigned j=at;j<m;j++){
     unsigned ch=symbol(w,j*b,b),sz=initials?1:(ch>>16)&7;
     if(at+sz<=skip){at+=sz;continue;}
     unsigned code=ch>>19;
     if(code>=408)return 1;
     unsigned q=read<uint32_t>(sym+2048+4*(nids+code));
     for(unsigned k=0;k<sz;k++){
       if(at>=n)return prefix?0:1;
       int c=int(q&31)+96-key[at++];
       if(c)return c;
       q>>=5;
     }
   }
   return int(at)-int(n);
 }
 struct Range {unsigned lo,hi,tag,mask; bool longKey;};
 inline bool find(const Byte* key,unsigned n,Range& r)const{
   if(!n||n>(initials?8u:32u))return false;
   unsigned slot=(key[0]-97)*27+(n==1?0:key[1]-96);
   unsigned lo=bound(slot),hi=bound(slot+(n==1?27:1));
   if(!initials && !third && n>=2){
     // A missing optional third-letter accelerator must not disable the dictionary.
     if(hi>count)return false;
     while(lo<hi && compare(lo,key,n,true)<0)++lo;
     if(lo>=hi || compare(lo,key,n,true)!=0)return false;
     r={lo,hi,0,0,true};return true;
   }
   if(!initials && n>2){
     unsigned j=slot*27+key[2]-97;
     hi=lo+third[j+1];lo+=third[j];
   }
   if(lo>=hi||hi>count)return false;
   unsigned skip=initials?2:3;
   unsigned sigKey=0,mask=0;
   if(n>skip){
     unsigned k=std::min(3u,n-skip);
     for(unsigned j=0;j<k;j++)sigKey|=unsigned(key[skip+j]-96)<<(11-5*j);
     mask=65535u<<(16-5*k)&65535u;
     if(n>skip+3){sigKey|=1;mask|=1;}
     unsigned a=lo,z=hi;
     while(a<z){
       unsigned m=(a+z)>>1;
       if(sig[m]<sigKey)a=m+1;else z=m;
     }
     if(a>=hi||(sig[a]&mask)!=sigKey)return false;
     lo=a;
     if(n>skip+3){
       unsigned e=hi;
       while(lo<e){
         unsigned m=(lo+e)>>1;
         if(sig[m]==sigKey && compare(m,key,n,true,skip+3)<0)lo=m+1;else e=m;
       }
       if(lo>=hi||sig[lo]!=sigKey||compare(lo,key,n,true,skip+3))return false;
     }
   }
   r={lo,hi,sigKey,mask,n>skip+3};return true;
 }
 inline bool accepts(const Range&r,unsigned i,const Byte*key,unsigned n,bool prefix)const{
   if(i>=r.hi)return false;
   if(n==1)return prefix||i<bound((key[0]-97)*27+1);
   if(!initials && !third)return !compare(i,key,n,prefix);
   if(n==2&&!initials){
     unsigned slot=(key[0]-97)*27+key[1]-96;
     return prefix||i<bound(slot)+third[slot*27];
   }
   if((sig[i]&(prefix?r.mask:65535u))!=r.tag)return false;
   return !r.longKey || !compare(i,key,n,prefix,initials?5:6);
 }
};
}
extern "C" int32_t yyLexSearch(const uint8_t* map,const uint8_t* full,const uint16_t* third,
  const uint8_t* key,int32_t len,uint64_t cuts,int32_t budget,int32_t mode,SharedWords::Hit *out) {
 using namespace SharedWords;
 if(len<=0||len>32||!key)return -1;
 for(int j=0;j<len;j++)if(unsigned(key[j]-97)>=26)return -1;
 Table table(map,full,third);Table::Range r;
 if(!table.find(key,unsigned(len),r))return -1;
 if(mode==2)return int(table.accepts(r,r.lo,key,len,false));
 if(mode==3)return int(r.lo);
 if(mode==4){
   unsigned a=r.lo,b=r.hi;
   while(a<b){
     auto mid=(a+b)/2;
     if(table.accepts(r,mid,key,len,true))a=mid+1;else b=mid;
   }
   return int(a);
 }
 bool complete=mode==1;
 int count=0;
 for(unsigned i=r.lo;budget>0&&table.accepts(r,i,key,len,complete);i++){
   if(cuts){
     // A cut at the end of the typed prefix may be internal to a
     // completion. Only accept it if the full reading has a boundary there.
     auto w=table.row(i);if(!w)return -1;
     auto d=table.form(w);unsigned count=d.n,b=d.b,at=0;
     uint64_t allowed=0;
     for(unsigned j=0;j<count;j++){
       at+=table.initials?1:unsigned(table.symbol(w,j*b,b)>>16)&7;
       if(!table.initials)allowed|=1ULL<<at;
     }
     if(cuts & ((1ULL<<at)-1) & ~allowed)continue;
   }
   unsigned p=table.offset(i),end=table.offset(i+1);
   if(end>table.nbody||p>=end)return -1;
   while(p<end&&budget-->0){
     unsigned offset=table.ref(p);
     if(offset>=table.wlen)return -1;
     auto w=table.wbody+offset;
     p+=table.initials?1:table.form(w).size;
     if(!complete){
       if(!table.fill(w,out[count]))return -1;
       ++count;
     }else{
       Hit h{};
       if(!table.fill(w,h,count==3?out[2].weight:0))continue;
       int j=std::min(count,2);
       while(j>0&&out[j-1].weight<h.weight){out[j]=out[j-1];j--;}
       out[j]=h;
       if(count<3)++count;
     }
   }
 }
 return count;
}
extern "C" int32_t yyLexFirst(const uint8_t* data,const uint16_t* bounds,int32_t id,SharedWords::Hit* hit) {
 SharedWords::Table t(data,data,bounds);
 return unsigned(id)<t.count&&t.fill(t.row(id),*hit,19);
}

extern "C" int32_t yyLexContains(const uint8_t*map,const uint8_t*full,const uint16_t*third,
  const uint8_t* key,int32_t len,const uint8_t*text,int32_t count){
 using namespace SharedWords;
 if(len<1||len>32||count%3)return 0;
 for(int j=0;j<len;j++)if(unsigned(key[j]-97)>=26)return 0;
 Table table(map,full,third);Table::Range r;
 if(!table.find(key,unsigned(len),r))return 0;
 int budget=384;
 for(unsigned i=r.lo;budget>0&&table.accepts(r,i,key,len,false);i++){
    unsigned p=table.offset(i),e=table.offset(i+1);
    if(e>table.nbody)return 0;
    while(p<e&&budget-->0){
        auto pos=table.ref(p);
        if(pos>=table.wlen)return 0;
        auto w=table.wbody+pos;
        p+=table.initials?1:table.form(w).size;
        if(table.form(w).n*3!=count)continue;
        Hit h{};
        if(table.fill(w,h)&&!std::memcmp(h.utf8,text,count))return 1;
    }
 }
 return 0;
}
