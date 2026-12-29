#include <vector>
#include <cstdio>
#include <cstdint>
#include <algorithm>
// Three independent table ranges. Peel singleton vertices and fill the
// equations in reverse. Every training key must pass a final lookup.
using namespace std;
static uint64_t mix(uint64_t x) {
    x ^= x >> 30;
    x *= 0xbf58476d1ce4e5b9ULL;
    x ^= x >> 27;
    x *= 0x94d049bb133111ebULL;
    return x ^ (x >> 31);
}
struct Item { uint64_t key; unsigned value; };
struct Slots {
    uint32_t p[3];
    uint16_t tag;
    Slots(uint64_t k,uint32_t n,uint32_t seed) {
        auto h=mix(k+seed);
        p[0]=uint32_t(((h&0xffffffffULL)*n)>>32);
        p[1]=n+uint32_t((((h>>21)&0xffffffffULL)*n)>>32);
        p[2]=2*n+uint32_t(((((h>>42)|(h<<22))&0xffffffffULL)*n)>>32);
        tag=uint16_t((h>>15)^(h>>44)^h)&4095;
    }
};
int main(){
    uint32_t rec[3];
    vector<Item> items;
    while(fread(rec,4,3,stdin)==3){
        const uint64_t word=(uint64_t(rec[1])<<32)|rec[0];
        const auto weight=rec[2];
        // Integer tiers are used only for transitions between words.
        unsigned value=0;
        if(word<0x100000000ULL) value=2;
        else if(word<0x1000000000000ULL) value=weight>=150000?5:3;
        else value=weight>=180500?6:0;
        if(value)items.push_back({word,value});
    }
    const uint32_t n=uint32_t(items.size()*43/100)+11;
    vector<uint32_t> degree(n*3),edge(n*3),queue,order;
    vector<uint16_t> cells(n*3);
    for(uint32_t seed=1;seed<=24;seed++){
        auto slots=[&](uint32_t i){return Slots(items[i].key,n,seed);};
        queue.clear();order.clear();
        fill(degree.begin(),degree.end(),0);
        fill(edge.begin(),edge.end(),0);
        for(uint32_t i=0;i<items.size();++i)
            for(auto j:slots(i).p) {degree[j]++;edge[j]^=i;}
        for(uint32_t p=0;p<3*n;++p)if(degree[p]==1)queue.push_back(p);
        while(!queue.empty()) {
            auto p=queue.back();queue.pop_back();
            if(!degree[p]) continue;
            order.push_back(p);
            uint32_t e=edge[p];
            for(auto j:slots(e).p) {
                if(j==p) {degree[j]=0;continue;}
                edge[j]^=e;
                if(--degree[j]==1)queue.push_back(j);
            }
        }
        if(order.size()!=items.size())continue;
        for(auto it=order.rbegin();it!=order.rend();++it) {
            auto e=edge[*it];auto a=slots(e);
            uint16_t v=a.tag^items[e].value;
            for(auto j:a.p) v^=cells[j];
            cells[*it]=v;
        }
        for(uint32_t i=0;i<items.size();++i) {
            auto a=slots(i);uint16_t v=a.tag;
            for(auto j:a.p) v^=cells[j];
            if(v!=items[i].value)return 3;
        }
        fprintf(stderr,"keys %zu width %u seed %u bytes %zu\n",items.size(),n,seed,(3*cells.size()+1)/2);
        uint32_t head[]={0x31524759,n,seed,(uint32_t)items.size()};
        fwrite(head,sizeof(head),1,stdout);
        for(size_t i=0;i<cells.size();i+=2) {
            uint32_t w=cells[i];
            if(i+1<cells.size())w|=uint32_t(cells[i+1])<<12;
            fwrite(&w,1,3,stdout);
        }
        return fflush(stdout)!=0;
    }
    return 2;
}
