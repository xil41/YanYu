#pragma once
#include "SharedWords.hpp"
#include <array>
#include <cstdint>
#include <cstring>
#include <algorithm>

// Same edit space as the Swift fallback. One stack buffer, no intermediate
// strings. Only exact verified terminal offsets cross the language boundary.
namespace YYEdit {
using Byte=uint8_t;
static constexpr auto adjacent=[](){
    std::array<uint32_t,26> z{};
    constexpr const char *rows[]={"qwertyuiop","asdfghjkl","zxcvbnm"};
    constexpr int width[]={10,9,7};
    for(int r=0;r<3;r++) for(int i=0;i<width[r];i++)
      for(int s=0;s<3;s++)for(int j=0;j<width[s];j++)
        if(i-j<=1 && j-i<=1 && r-s<=1 && s-r<=1 && (r!=s||i!=j))
            z[rows[r][i]-'a']|=1u<<(rows[s][j]-'a');
    z['n'-'a']|=1u<<('l'-'a');
    z['l'-'a']|=1u<<('n'-'a');
    return z;
}();
}
extern "C" int32_t yyEditLookup(const uint8_t* key, int32_t n, const uint8_t* data, uint32_t length,
 const uint16_t* third, const uint8_t* filter,uint32_t* out) {
    using namespace YYEdit;
    if(n<4||n>18||length<2824||!third||!filter)return -1;
    const uint32_t* head=reinterpret_cast<const uint32_t*>(data);
    unsigned count=head[1];
    bool joint=head[0]==0x35575959u;
    if((!joint&&head[0]!=0x32505959u)||count>=0x1000000)return -1;
    const unsigned base=(706+(count>>8))*4+2*(count+1);
    if(base>=length)return -1;
    const auto *rel=reinterpret_cast<const uint16_t*>(data+(706+(count>>8))*4);
    auto offset=[&](unsigned row){return base+head[705+(row>>8)]+unsigned(rel[row]);};
    unsigned used=0;
    const auto* slots=head+(joint?16:2);
    const Byte* dict=joint?data:nullptr;
    Byte buf[20];
    for(int i=0;i<n;i++){if(unsigned(key[i]-97)>=26)return -1;buf[i]=key[i];}
    auto offer=[&](int len,unsigned factor){
        uint64_t mask=uint64_t(len)<<40 | uint64_t(buf[0])<<32 | uint64_t(buf[1])<<24 |
            uint64_t(buf[2])<<16 | uint64_t(buf[len-2])<<8 | buf[len-1];
        unsigned hash=(mask*0x9e3779b97f4a7c15ULL)>>45;
        if(!(filter[hash>>3] & (1u<<(hash&7))))return;
        unsigned p=(buf[0]-97)*27+buf[1]-96;
        unsigned q=p*27+buf[2]-97;
        if(joint){
            SharedWords::Table words(dict,dict,third);
            SharedWords::Table::Range r;
            if(used>=448||!words.find(buf,len,r)||!words.accepts(r,r.lo,buf,len,false))return;
            auto w=words.row(r.lo);
            if(!w)return;auto form=words.form(w);
            if(form.n==1||words.weight(w,form)<16)return;
            out[used++]=(r.lo<<4)|factor;
            return;
        }
        unsigned lo=head[2+p]+third[q],hi=head[2+p]+third[q+1];
        if(lo>=hi||hi>count)return;
        bool match=false;
        while(lo<hi) {
            unsigned m=(lo+hi)>>1,pos=offset(m);
            if(pos<base||pos>=length)return;
            int w=data[pos]&63;
            if(w<3||length-pos<unsigned(w))return;
            int cmp=w-len;
            for(int j=3;j<std::min(w,len);j++){
                int diff=(data[pos+j-1]&127)-buf[j];
                if(diff){cmp=diff;break;}
            }
            if(cmp<0)lo=m+1;else{hi=m;match=!cmp;}
        }
        if(!match)return;
        unsigned start=offset(lo)+len-1;
        // First byte contains length-1, followed by an unsigned weight.
        if(start>=length||(data[start]&7)==0||data[start]<128||used>=448)return;
        out[used++]=(lo<<4)|factor;
    };
    for(int i=0;i<=n;i++) {
        if(i>=2){
            int p=(buf[0]-97)*27+buf[1]-96;
            if(slots[p]==slots[p+1])break;
            if(i>=3){int q=p*27+buf[2]-97;if(third[q]==third[q+1])break;}
        }
        if(i<n){
            if(i+1<n&&buf[i]!=buf[i+1]){
                std::swap(buf[i],buf[i+1]);offer(n,12);std::swap(buf[i],buf[i+1]);
            }
            std::memmove(buf+i,key+i+1,n-i-1);
            offer(n-1,3);
            std::memcpy(buf+i,key+i,n-i);
            auto bits=adjacent[key[i]-97];
            while(bits){buf[i]=97+__builtin_ctz(bits);bits&=bits-1;offer(n,2);}
            buf[i]=key[i];
        }
        std::memcpy(buf+i+1,key+i,n-i);
        for(auto ch:"aouienghrlv")if(ch){buf[i]=ch;offer(n+1,3);}
        std::memcpy(buf+i,key+i,n-i);
    }
    return int32_t(used);
}
