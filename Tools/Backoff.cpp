// Build-time only. Input: little-endian ReadGram records from the pinned Wanxiang LTS archive.
#include <algorithm>
#include <cstdio>
#include <vector>
#include <cstdint>
#include <cmath>
using namespace std;
int main(){
 vector<uint32_t> p; p.reserve(152000000);
 uint32_t u[3];while(fread(u,4,3,stdin)==3){
 if(u[1]<65536 || u[2]<150000 || u[2]>210000)continue;
 p.push_back(u[0]); p.push_back(u[1]);p.push_back((u[1]<<16)|(u[0]>>16));
 }
 sort(p.begin(),p.end()); uint64_t total=p.size();
 // A count is the number of observed four-character contexts containing
 // a transition, including repetitions at different positions. No text is kept.
 constexpr unsigned lo=0x4e00, hi=0xa000;
 vector<uint32_t> freq(hi-lo), offsets(hi-lo+1);
 for(auto k:p) {
  unsigned a=k>>16,b=k&65535;
  if(a<lo||a>=hi||b<lo||b>=hi) return 3;
  ++freq[a-lo];++freq[b-lo];
 }
 struct Cell {uint16_t tail; uint8_t count;};
 vector<Cell> cells;
 auto quant=[](double x){return uint8_t(clamp<long>(lround(x),1,255));};
 for(size_t i=0,j;i<p.size();i=j) {
  for(j=i+1;j<p.size() && p[j]==p[i];++j) {}
  if(j-i<13) continue;
  ++offsets[(p[i]>>16)-lo+1];
  cells.push_back({uint16_t(p[i]),quant(12*log2(j-i))});
 }
 if(ferror(stdin)||total!=139363839)return 4;
 uint32_t header[]={0x31504259,uint32_t(cells.size())};
 fwrite(header,4,2,stdout);
 for(size_t i=1;i<offsets.size();++i)offsets[i]+=offsets[i-1];
 fwrite(offsets.data(),4,offsets.size(),stdout);
 for(auto v:freq)putchar(quant(10*log2(v/2+128)));
 for(auto v:cells)fwrite(&v,1,3,stdout);
 return fflush(stdout)!=0;
}
