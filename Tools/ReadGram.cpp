// Read short basic-Han collocations from the published little endian gram format.
// Format sources and dataset attribution in NOTICE.md.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <sys/mman.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <cstring>

static const uint32_t *units;
static uint32_t count;
static uint32_t bins[7][64];
static inline uint32_t base(uint32_t i){
    const uint32_t v=units[i];
    uint32_t p=i^((v>>10)<<((v>>6)&8));
    if(p>=count) std::abort();
    return p;
}
static void visit(uint32_t i, uint64_t text, int n) {
    uint32_t a=base(i);
    if(n>=2 && units[i]&256) {
        uint32_t value=units[a]&0x7fffffff;
        bins[n][value/5000<63?value/5000:63]++;
        uint32_t entry[3]={uint32_t(text),uint32_t(text>>32),value};
        fwrite(entry,sizeof(entry),1,stdout);
    }
    if(n==4)return;
    for(uint32_t b=142;b<=225;b++) {
        uint32_t sub=a^b;
        if((units[sub]&0x800000ff)!=b)continue;
        uint32_t pos=base(sub);
        for(uint32_t c=(b==225?142:1);c<=(b==225?223:255);c++) {
            uint32_t t=pos^c;
            if((units[t]&0x800000ff)!=c)continue;
            uint32_t code=b==225?(c-64)<<8:((b-64)<<8)+c;
            if(code>=0x4e00&&code<0xa000)visit(t,(text<<16)|code,n+1);
        }
    }
}
int main(int argc,char**argv){
    if(argc!=2)return 1;
    int fd=open(argv[1],O_RDONLY);
    struct stat st;
    if(fd<0||fstat(fd,&st)||st.st_size<44)return 1;
    const auto* m=static_cast<const uint32_t*>(mmap(nullptr,st.st_size,PROT_READ,MAP_PRIVATE,fd,0));
    if(m==MAP_FAILED||memcmp(m,"Rime::Grammar/1.0",17)||m[10]!=4||st.st_size!=44+int64_t(m[9])*4||m[9]%256)return 2;
    units=m+11;count=m[9]; visit(0,0,0);
    for(int k=2;k<=4;k++){
        for(int j=0;j<64;j++)if(bins[k][j])fprintf(stderr,"%d %d %d\n",k,j*5000,bins[k][j]);
    }
    return fflush(stdout)!=0;
}
