#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <algorithm>
using namespace std;
using U=uint64_t; using I=uint32_t;using H=uint16_t;using B=uint8_t;

#include <cstddef>
#include <cstdint>
#include <cstring>

// Read-only, little-endian sparse word-pair bonuses. Input packs one to
// four BMP Han characters per term, oldest first. The mapping must outlive
// this view. Absent or malformed data gives neutral scores.
struct WordLinks {
    const unsigned char *data=nullptr;
    uint32_t buckets=0, seed=0;

    WordLinks()=default;
    WordLinks(const void* bytes, size_t length) {
        if (!bytes || length<16) return;
        uint32_t header[4]; std::memcpy(header,bytes,sizeof(header));
        if (header[0]!=0x314c5759u || !header[1] || header[1]>1048576 ||
            length!=size_t(header[1]+1)*16 || header[3]>4*header[1]) return;
        buckets=header[1]; seed=header[2];
        data=static_cast<const unsigned char*>(bytes)+16;
    }
    static inline uint64_t hash(uint64_t left, uint64_t right, uint32_t seed) {
        auto h=left*0x9e3779b97f4a7c15ULL ^ right*0xbea225f9eb34556dULL ^ seed;
        return (h^(h>>29))*0x94d049bb133111ebULL;
    }
    inline int score(uint64_t prev, uint64_t next) const {
        if (!data || !prev || !next) return 0;
        uint64_t h=hash(prev,next,seed);
        uint32_t b=uint32_t(((h>>32)*buckets)>>32);
        uint32_t tag=uint32_t(h)<<7;
        uint32_t words[4]; std::memcpy(words,data+size_t(b)*16,sizeof(words));
        uint32_t result=0;
        for (int j=0;j<4;j++) result|=((words[j]^tag)<128u?words[j]:0);
        return int(result&127);
    }
    // The previous commit may cover only the beginning or end of a word.
    // Let every known suffix compete, but never count overlapping evidence twice.
    int boundary(U previous,U current) const {
        int evidence=score(previous,current);
        if(previous>0xffffffffULL)evidence=max(evidence,score(I(previous),current)-2);
        if(previous>65535)evidence=max(evidence,score(H(previous),current)-4);
        return evidence;
    }
};

// Word boundaries matter. In the middle of a composition, keep the
// spelling cost separate from the score for the previous complete term.
static constexpr int pairWeight=115,syntax=80,start=14,term=6,classCredit=3,budget=9,beam=4,early=5,segment=133,linkBias=0,slow=2;
// A second, bounded finite-state search for well-formed everyday phrases.
// Only adjacent word classes allowed by a prefix of a complete rule survive.
struct Dialogue {
 struct Word {H text[4],read[4],cat,rank;};
 struct Edge {H from,to,weight;};
 const B* masks=nullptr;I maskCount=0;
 U mask(I node)const{U m=0;if(node<maskCount)memcpy(&m,masks+8*node,8);return m;}
 const H *byInitial=nullptr,*byClass=nullptr;
 const Word *words=nullptr; const Edge *arcs=nullptr;
 I classes=0,count=0,edges=0;
 Dialogue()=default;
 void attach(const H* data,size_t length){
   if(!data || length<2*(12720+5) || data[0]!=0x5943)return;
   classes=data[1];count=data[2];edges=data[3];
   size_t offset=2*(4+12720+classes+1)+sizeof(Word)*count+sizeof(Edge)*edges;
   if(length<=offset || (length-offset)%8)return;
   masks=(const B*)data+offset;maskCount=I((length-offset)/8);
   byInitial=data+4;byClass=byInitial+12720;
   words=(const Word*)(byClass+classes+1);arcs=(const Edge*)(words+count);
 }
};


struct LM {
 Dialogue speech;
 WordLinks links;
 const B* degree=nullptr;
 // Packed four-bit priors in the same posting order as c.bin.
 template<int j> int neighbors(int offset)const{
   int k=j==2?(offset-1074)/2:21101+(offset-43276)/3;
   if(!degree || unsigned(k)>=39710)return 0;
   return (degree[k>>1]>>((k&1)*4))&15;
 }
 const B* block=nullptr;
 const B* terms=nullptr;
 const I *offset; const H*rel; const H *entries,*word; const B*continuation=nullptr,*tags;
 U salt,cells;
 I spell[2048]={}; H value[2048]={};bool retro[512]={}; B alpha[512]={};
 static constexpr int single=12,four=0,scale=65,back=80,grammar=90;
 static constexpr int abbr=32,wordlen=0,multi=7;
 const int8_t* joins;
 LM(const I*t,const I*lm,const I*bg,const I*small){

  joins=(const int8_t*)(small+1);
  int m=t[0],n=t[1];t+=2;
  for(int i=0;i<m;i++,t+=2){I s=t[0],u=(s*2654435761u)>>21;while(spell[u])u=(u+1)&2047; spell[u]=s;value[u]=(t[1]&511);retro[value[u]]=t[1]>>16;while(s>26)s/=27;alpha[value[u]]=idx(s-1);}
  word=(const H*)t;offset=t+n;rel=(const H*)(offset+100);entries=rel+25399;

  // Share the two read-only mappings used by the sentence decoder.
  if(lm && bg){
    // Header words: format, span, UInt32 seed, entry count, dense offset.
    cells=lm[1]; salt=lm[2];
    dir=(const B*)(lm+5); denseBase=lm[4]-2*cells;
    ranks16=dir+8*((cells+63)>>6); tags=ranks16+2*((cells+63)>>6);
    bankB=tags+3*denseBase/2;bankC=bankB+3*cells/2;
    continuation=(const B*)(bg+2);
  }
  populate();
  flag(u"我你您他她它咱谁",1);
  flag(u"是要想就先才都还再也会让给把请能去别在已经不没快得正刚马上只多",2);
  flag(u"买查听看走说来问做给开关换发收带写拿订用帮送打借找上回取去到交传吃喝等接读放睡起见改搬付转装跑",4);
  flag(u"啊吧吗呀呢啦哦了嘛哎呗",8);
  flag(u"几一二两三四五六七八九十半每这那",16);
  flag(u"个次条天件份小时点分钟趟页张本只位块杯台种间年周月",32);
  flag(u"今明昨晚早午下周天号时",64);
  flag(u"的得地着过样里后去下上到好给了来",128);
 }
 B bits[0x5200]={};
 // Compact transitions between common word classes. Only existing
 // pronunciation postings participate. No text or request is cached here.
 enum Role : I {Person=1, Time=2, Modal=4, Verb=8, Measure=16, Place=32, Object=64,
   Question=128, Particle=256, Move=512, Locative=1024, Food=2048, Eat=4096,
   Number=8192, Send=16384, Media=32768, Event=65536, Device=131072, Control=262144,
   Negative=524288, Pronoun=1048576, End=2097152, Adverb=4194304, Day=8388608,
   Booking=1u<<24, BookingOp=1u<<25, Transit=1u<<26, Vicinity=1u<<27};
 struct Word {I code=0,roles=0;};
 Word roles[1024];
 static I bucket(I k){return (k*2654435761u)>>22;}
 void add(I role,const char16_t *s) {
   I word=0;
   for(;;++s){
    if(*s && *s!=u' '){word=word<<16|*s;continue;}
    if(word){
      I k=bucket(word);
      for(int j=0;roles[k].code && roles[k].code!=word;++j){
        if(j>=1022)return;
        k=(k+1)&1023;
      }
      roles[k].code=word;roles[k].roles|=role;word=0;
    }
    if(!*s)break;
   }
 }
 I tag(I word)const{
   I k=bucket(word);
   for(int j=0;j<1024&&roles[k].code;++j){if(roles[k].code==word)return roles[k].roles;k=(k+1)&1023;}
   return 0;
 }
 void populate(){
   add(Person,u"我 你 他 她 您 我们 咱们 大家 他们 谁 同事 老师 朋友 妈妈 爸爸 孩子 领导 老板 客户 邻居 师傅 同学");
   add(Day|Time,u"今天 明天 昨天 周末 周一 周二 周三 周四 周五 周六 周日 周天 下周 本周 上周 下月 明年 今年 后天 每天 星期 工作");
   add(Time,u"一早 早上 中午 晚上 上午 下午 凌晨 早 晚 现在 刚才 回头 平时 最近 这次 刚刚 这周 下次 昨晚 今晚 明早 今天 此时");
   add(Modal,u"能 要 想 会 可 得 可以 想要 应该 准备 打算 可能 愿意 需要 方便 希望 是否 正在 记得 记住 一起 麻烦 请 劳驾 帮 帮忙 必须 别 不要 不用 不能 没有 应当");
   add(Adverb,u"已经 终于 还 再 又 也 先 才 刚 要 只 都 快 很 正 大概 差点 快要 马上 赶紧 直接 早点 晚点 提前 一直 尽量 顺便 重新 暂时 一定 首先 以后 然后");
   add(Negative,u"没 不 无 没有 不要 别 未 不用 不会 不能");
   add(Verb,u"见 找 买 卖 看 试 读 把 将 跟 给 让 帮 等 等待 打 带 拿 取 寄 拍 写 做 查 填 交 提 说 问 接 借 还 讲 换 送 唱 听 约 帮忙 搬 联系 支付 修改 更新 安排 选择 确认 处理 参加 告诉 打听 预约 预订 取消 订 准备 办理 检查 讨论 试试 问问 看看");
   add(Verb|Move,u"来 出 回 去 在 从 到 往 进 走 向 离 过 跑 下 上 放 放在 放到 到了 来到 出发 准备 经过 路过 赶 坐 到达 走到 住 搬到 赶到 经过 进入 离开 回到 到家");
   add(Verb|Eat,u"吃 喝 买 做 点 订 带 尝 尝尝 试试 炒 烧 煮 热 想吃");
   add(Verb|Send,u"发 打 回 传 给 寄 写 交 看 查 转发 发送 回复 修改 保存 提交 分享 整理 打印 转给 更新");
   add(Object|Media,u"信息 消息 通知 电话 邮件 短信 文档 照片 视频 图片 报告 材料 论文 表格 账单 链接 地址 位置 定位 号码 资料 合同 文件 代码 计划 方案 预算 申请 数据 答案 结果 任务 订单 发票 数据 报表");
   add(Object|Food,u"水果 肉 面 汤 菜 饭 早饭 早餐 中饭 午饭 午餐 晚饭 晚餐 面包 米饭 饮料 牛奶 水 茶 咖啡 奶茶 火锅 面条 饺子 外卖 披萨 苹果 鸡蛋 蛋糕 酸奶 点心 零食 冰");
   add(Event,u"出门 下班 上班 出发 开会 会议 学习 加班 休息 工作 放假 上课 下课 起床 睡觉 回家 回来 吃饭 见面 旅游 出差 结束 开始 完成 过去 过来 离开 到家 洗澡 回去 起来 进去 活动 出去 下楼 上楼 见到 下雨 下雪 迟到 下单 有空 落地 起飞 到达 出车 运动 锻炼");
   add(Question,u"谁 什么 哪个 哪儿 哪里 怎么 如何 几 几点 多少 哪天 何时 多久 多远 多长 几号 哪 啥 还是 哪位 为何");
   add(Pronoun,u"那 这 这个 那个 一些 那些 这些 这里 那里 这么 那么");
   add(Object,u"钱 件 书 门 钥匙 雨伞 伞 书包 衣服 车 快递 费用 机票 车票 票 行李 号 事情 时间 问题 人 东西 路 行程 机会 声音 药 事情 项目 客户 桌子 单子 位 座");
   add(Place,u"家 楼 厅 室 站 学校 公司 单位 地铁 公园 酒店 商场 医院 饭店 银行 公司 门口 路口 图书 馆 办公 超市 餐厅 机场 车站 店里 家里 这边 那边 这里 那里 外面 楼上 楼下 北京 上海 广州 深圳 厨房 房间 里面 门外 门前");
   add(Locative,u"里 东 南 西 北 出口 入口 旁边 前面 后面 外 上 下 附近 左边 右边 下面 上面 旁 边 口");
   add(Measure,u"分钟 秒 分 天 小时 点 月 日 周 岁 年 人 公里 页 件 趟 份 个 条 号 周 次 本 家 张 只 下 一下 一点 台 位 遍 声 种 杯 箱 点儿 一趟 一次 一遍 站 会儿 一会 一块");
   add(Number,u"几 一 两 三 四 五 六 七 八 九 十 二 半 每 多 多少 第一 一个 两个");
   add(Device|Object,u"电话 电脑 手机 电池 灯 空调 电视 设备 电源 风扇 屏幕 冰箱 门 窗 相机 电梯 耳机 软件 网络 系统 机器 车");
   add(Control|Verb,u"开 关 用 操作 打开 开启 关闭 关掉 修 启动 充电 安装 更新 下载 升级 连接 断开 维修 重启 关机 运行 删 删除 清理 关上 换");
   add(Particle,u"了 的 一下 完 好 到 过 着 出 来 走 去 清楚 到了 好了 一遍 起来 完了");
   // Allow topic–comment and object–action order. Only tag words
   // already in the postings; no spelling or whole sentence is inserted.
   add(Booking,u"订单 机票 车票 门票 票 船票 座位 预约 酒店 房间 行程 航班 课程");
   add(BookingOp|Verb,u"预订 预定 改期 改签 退订 退票 预留 取消 延期 变更 确认 改到 订好 退掉 延后");
   add(Transit|Place,u"地铁 车站 公交 大巴 地点 商铺 餐馆 餐厅 景点 医院 商场 银行 超市 酒店 车库");
   add(Vicinity,u"附近 周边 旁边 对面 沿途 周围 这边 这里 最近 那边 那里");
   add(Send|Verb,u"备份 归档 保存 上传 同步 复制 分享 导出 导入 整理 校对 审核 转交 转告 转发 打印 删除 恢复 修改 编辑 修订 发送 转存");
   add(Media|Object,u"文件 名单 记录 资料 文章 数据 邮件 日志 订单 账单 清单 笔记 音频 表格 合同 信息 消息 文档 照片 报表 方案 短信 相册 视频 资源 内容");
   add(End,u"了 吗 嘛 吧 呢 啊 呀 呗 哦 哈 啦 没 没有 好吗 行吗 可以 行 不 么");
 }
 int binding(I a,I b)const{
   if(!b||!a)return 0;
   int z=0;
   if((a&Person)&&(b&(Modal|Verb|Event|Time|Adverb|Negative)))z+=17;
   if((a&Time)&&(b&(Question|Event|Person|Modal|Verb)))z+=23;
   if((a&Day)&&(b&Time))z+=14;
   if((a&(Adverb|Negative|Modal|Question))&&(b&(Verb|Event)))z+=22;
   if((a&(Adverb|Question))&&(b&(Modal|Negative)))z+=15;
   if((a&Verb)&&(b&(Person|Object|Question|Measure|Particle|Number)))z+=17;
   if((a&Send)&&(b&Media))z+=29;
   if((a&Media)&&(b&Send))z+=36;
   if((a&Booking)&&(b&BookingOp))z+=40;
   if((a&Vicinity)&&(b&Transit))z+=24;
   if((a&Control)&&(b&Device))z+=29;
   if((a&Eat)&&(b&Food))z+=31;
   if((a&Move)&&(b&Place))z+=32;
   if((a&Place)&&(b&Locative))z+=29;
   if((a&Pronoun)&&(b&Measure))z+=17;
   if((a&Number)&&(b&Measure))z+=32;
   if((a&Measure)&&(b&(Place|Object|Event)))z+=19;
   if((a&(Event|Object|Place|Particle))&&(b&End))z+=22;
   return z;
 }


 void flag(const char16_t* s,B tag){for(;*s;++s)bits[*s-0x4e00]|=tag;}
 const B *dir=nullptr,*ranks16=nullptr,*bankB=nullptr,*bankC=nullptr;U denseBase=0;
 int role(U x,H b)const {
    if(I(b-0x4e00)>=0x5200 || (x && I(H(x)-0x4e00)>=0x5200))return 0;
    B cur=bits[b-0x4e00];
    if(!x)return (cur&1?36:cur&64?13:cur&8?-65:0);
    H a=H(x);B prev=bits[a-0x4e00];
    int bonus=(prev&1 && cur&6 ? 30:0)+(prev&2 && cur&4 ? 18:0)
             +(prev&4 && cur&129 ? 14:0)+(prev&16 && cur&32 ? 28:0);
    if(cur&8 && !(prev&8))bonus+=11;
    if(prev&8 && a!=u'了' && b!=u'了')bonus-=37;
    return bonus;
 }
 static int idx(int x){return x-(x>8)-(x>19)-(x>20);}
 int off(int i)const {return offset[i>>8]+rel[i];}
 int id(I s) const { I u=(s*2654435761u)>>21;while(spell[u]){if(spell[u]==s)return value[u];u=(u+1)&2047;}return 0; }

 // Bit-map rank selects a packed 12-bit tag from the sparse first bank.
 int v(const B* bank,U x)const{H w;memcpy(&w,bank+x+x/2,2);return w>>((x&1)*4);}
 int sparse(U x)const{
    U mask; H base; const U r=x>>6;memcpy(&mask,dir+r*8,8);
    U bit=U(1)<<(x&63);
    memcpy(&base,ranks16+2*r,2);
    int t=v(tags,base+((r*(r+118478))>>12)+__builtin_popcountll(mask&(bit-1)));
    return mask&bit?t:0;
 }
 int hint(U h)const{
  h+=salt;h=(h^(h>>30))*0xbf58476d1ce4e5b9ull;h=(h^(h>>27))*0x94d049bb133111ebull;h^=h>>31;
  U a=I(h)*cells>>32,b=I(h>>21)*cells>>32,c=I((h>>42)|(h<<22))*cells>>32;
  return (h^(h>>15)^(h>>44)^sparse(a)^v(bankB,b)^v(bankC,c))&4095;
 }
 int cont(H a,H b)const{
  unsigned r=a-0x4e00,s=b-0x4e00;
  if(r>=0x5200||s>=0x5200)return 0;
  U left,right;
  memcpy(&left,continuation+8*r,8);memcpy(&right,continuation+8*s,8);
  const B*payload=continuation+8*0x5200;
  constexpr unsigned size=1312262-8-8*0x5200;
  unsigned start=left&0x1fffff,col=(right>>35)&8191,block=col>>6,blocks=(left>>28)&127;
  int z=20;
  if(block<blocks){
    unsigned offset=start+block*10;
    if(offset+10>size)return 0;
    U mask,bit=1ull<<(col&63);
    memcpy(&mask,payload+offset,8);
    if(mask & bit){
      H base;
      memcpy(&base,payload+offset+8,2);
      unsigned i=start+base+__builtin_popcountll(mask & (bit-1));
      if(i>=size)return 0;
      z=payload[i];
    }
  }else if(col!=8191){
    unsigned width=(left>>21)&127;
    if(width){
      unsigned l=start+blocks*10;
      if(l+width*3>size)return 0;
      while(width>1){
        unsigned half=width>>1,mid=l+half*3;
        H k;memcpy(&k,payload+mid,2);
        l=k<=b?mid:l;width-=half;
      }
      H k;memcpy(&k,payload+l,2);
      if(k==b)z=payload[l+2];
    }
  }
  int f=int((left>>48)&255)+int((right>>48)&255);
  return (z*10-f*4+214)/10;
 }
 int quick(U x,H first)const{
  if(!x || I(H(x)-0x4e00)>=0x5200 || I(first-0x4e00)>=0x5200)return 0;
  int i=continuation[8*(H(x)-0x4e00)+7],j=continuation[8*(first-0x4e00)+7];
  return i&&j&&i<256&&j<256 ? joins[(i<<8)+j] : -5;
 }
 int join(U x,U w,int n,bool deep,bool brief)const{
  if(!dir)return 0;
  int head=w>>((n-1)*16);
  int credit=(brief?104:grammar)*role(x,head)/100;
  if(!x)return credit;
  // A cheap class prior precedes pruning even when we skip the larger tables.
  if(!deep)return credit+quick(x,head);

  if(brief)return credit+(82*cont(x,head))/100;
  bool two=hint((H(x)*65536u)|head)==2;int tri=0;
  if(x>65535){int z=hint((U(I(x))<<16)|head);if(z==3||z==5)tri=z;}
  if(n>=2&&tri<5){int z=hint((U(H(x))<<32)|(w>>((n-2)*16)));if(z==3||z==5)tri=z;}
  bool four=(x>0xffffffff&&hint((x<<16)|head)==6)||(n>=2&&x>65535&&hint((x<<32)|(w>>((n-2)*16)))==6)||(n>=3&&hint((x<<48)|(w>>((n-3)*16)))==6);
  return credit+(scale*((four?80:tri?tri*16:two?22:0)+11*two+(tri?11:0))+back*cont(x,head))/100;
 }
};
struct Path {U last,part;int score;short prev;B source,units,shorts,length; I syntax;};
struct Unit {short id,start;};
struct Layer {U auxiliary=0;int used=0,nt=0;Unit tok[10];Path p[beam];};
static constexpr int freqBonus=6;
struct Search {
 const LM& lm;Layer layers[97]; Layer initials[2];int end=0;bool brief=false;U ctx=0;B key[97]={};
 struct Note {
  int score;H id,word;B jump,prev,units,slots,shorts,len;
 };
 struct Clauses {
  U mask=0;Note paths[7],finish; B n;
  void offer(Note x) {
    int i=0;
    while(i<n && paths[i].id!=x.id)++i;
    if(i<n && paths[i].score>=x.score)return;
    if(i==n){
      if(i==7){if(paths[6].score>=x.score)return;--i;}
      else ++n;
    }
    while(i>0 && paths[i-1].score<x.score){paths[i]=paths[i-1];--i;}
    paths[i]=x;
  }
 };
 static constexpr int bound=22;
 Clauses clauses[bound+1]{};
 inline static U packed(const Dialogue::Word& w){
   U v=0;for(int i=0;i<4&&w.text[i];++i)v=(v<<16)|w.text[i];return v;
 }
 template<int j>void phrase(int t,int a,int bin,int first,const int* ids,int compressed) {
   const auto& lex=lm.speech;
   if(!lex.byInitial || t>bound || (a && !clauses[a].n))return;
   U valid=a?clauses[a].mask:lex.mask(0);if(!valid)return;
   I lo=lex.byInitial[bin],hi=lex.byInitial[bin+1];if(hi>lex.count)return;
   auto &now=clauses[t];
   for(I i=lo;i<hi;++i){
     auto &w=lex.words[i];if(!(valid&(1ull<<(w.cat&63))))continue;
     if((j==3 && w.read[3]) || (j==4 && !w.read[3]))continue;
     if(j==4 && (w.read[0]>=512 || lm.alpha[w.read[0]]!=first))continue;
     bool ok=true;
     for(int p=0;p<j;++p){
        int v=ids[p],u=w.read[j-1-p];
        if(u>=512 || (v>1 && u!=v) || (v==1 && !lm.retro[u])){ok=false;break;}
     }
     if(!ok||w.cat>=lex.classes)continue;
     I e=lex.byClass[w.cat],end=lex.byClass[w.cat+1];
     if(end>lex.edges)continue;
     if(a && e<end && !lex.arcs[e].from)++e;
     for(;e<end;++e) {
       auto &link=lex.arcs[e];
       if(!a && link.from)break;
       if(a && !link.from)continue;
       int slot=0,c=0,n=j,prior=0;
       if(a){
         auto& active=clauses[a];
         while(slot<active.n && active.paths[slot].id!=link.from)++slot;
         if(slot>=active.n)continue;
         auto &old=active.paths[slot];
         c=old.slots;n+=old.len;prior=old.score;
         prior+=lm.links.score(packed(lex.words[old.word]),packed(w))/2;
       }else if(ctx)prior+=lm.links.boundary(ctx,packed(w));
       int m=compressed+(a?clauses[a].paths[slot].shorts:0);
       Note x={prior+9*j-8-int(w.rank)*2+7*(j-compressed),link.to,H(i),B(a),B(slot),B(j),B(c+1),B(m),B(n)};
       if(link.to)now.offer(x);
       if(link.weight && m && n>=2){
          x.score+=link.weight;
          if(x.score>now.finish.score)now.finish=x;
       }
     }
   }
 }
 void emitPhrase(int n,H*dest,int*meta)const{
   meta[14]=0;
   if(n>bound)return;
   const Note*x=&clauses[n].finish;
   if(x->score<=0)return;
   int p=x->len;meta[14]=p;meta[15]=x->score;meta[16]=x->slots;meta[17]=x->shorts;
   for(;;){
     p-=x->units;
     memcpy(dest+388+p,lm.speech.words[x->word].text,2*x->units);
     if(!x->jump)break;
     x=&clauses[x->jump].paths[x->prev];
   }
 }


 Search(const LM& l):lm(l){layers[0].used=1;layers[0].p[0]={};}
 __attribute__((always_inline)) void append(int t,const H* row,int j,int shorts,int cost,int base){
  Layer& out=layers[t];const Layer& left=layers[base];
  if(!left.used)return;
  constexpr int width=beam;
  int minVal=out.used<width?-999999:out.p[width-1].score;
  U w=0;for(int i=1;i<=j;i++)w=(w<<16)+lm.word[(row[i]&8191)*2];
  int prior=-cost-(brief||!base?65:segment)-lm.abbr*shorts+(j-1)*lm.wordlen+(j==1?lm.single:j==4?lm.four:0);
  I cat=j<=2?lm.tag(I(w)):0;
  if(cat)prior+=(brief||t<=2?0:classCredit)+(j==2?freqBonus:0);
  for(int i=0;i<left.used;i++){
   auto &old=left.p[i];
   int s=old.score+prior;
   bool deep=t>=early && i<slow && (j>=2 || shorts==0) && s+124>=minVal;
   if(s+178<minVal)break;
   if((!brief || (!base && ctx)) && (base || ctx) && i<2 && s+105>=minVal && (i==0 || j>1 || shorts==0 || old.units>1 || ctx)) {
     int evidence=base?lm.links.score(old.part,w):lm.links.boundary(ctx,w);
     if(evidence)s+=pairWeight*evidence/100+linkBias;
   }
   s+=lm.join(old.last,w,j,deep,brief);
   if(cat && s+130>minVal){
    if(i==0&&base==0&&cat&(LM::Modal|LM::Time|LM::Question|LM::Adverb))s+=(brief||t<=2?6:start);
    if(cat&LM::End && j==1 && !(cat&LM::Negative))s+=term;
    if(base>0)s+=(brief?60:syntax)*lm.binding(old.syntax,cat)/100;
   }
   if(s<=minVal)continue;
   U u=j>=3?w:((old.last<<(j*16))|w); u&=0xffffffffffffull;
   int k=0;
   if(t>5 && j>=3 && base>0 && shorts+old.shorts && t>j+1){
    // Keep at most two distinct histories, in the original four slots.
    int previous=-1;
    while(k<out.used){
      auto&other=out.p[k];
      if(other.last==u){
        if(other.prev==base && other.source==i)break;
        if(previous>=0)break;
        previous=k;
      }
      ++k;
    }
   }else while(k<out.used&&out.p[k].last!=u)k++;
   if(k<out.used&&out.p[k].score>=s)continue;
   if(k==out.used){if(k==width)k--;else out.used++;}
   while(k>0&&out.p[k-1].score<s){out.p[k]=out.p[k-1];k--;}
   out.p[k]={u,w,s,short(base),B(i),B(j),B(shorts+old.shorts),B(j+old.length),cat};
   if(out.used==width)minVal=out.p[width-1].score;
  }
 }
 // Keep a single attested whole term outside the beam. This only
 // examines direct spans, never partial words or arbitrary text.
 // Prefix groups are implicit in the bucket. Rebuild the original 64-bit
 // comparison key before considering the record, including score and length.
 template<int j> inline void whole(Layer& v,int bucket,int first,const int* ids) {
  if(!lm.block || I(bucket)>=12167)return;
  static constexpr H base[23]={0,39,243,537,756,790,925,1102,1320,1650,1766,2050,2233,2331,2342,2478,2654,2722,3045,3219,3359,3607,3958};
  I head;memcpy(&head,lm.block+3*bucket,4);
  I n3=(head>>19)&3, count=j==3?n3:(head>>21)&7;
  if(!count)return;
  I pos=(head&0x7ffff)+(j==3?0:4*n3);
  constexpr int width=j==3?4:6;
  if(pos+count*width>304020)return;
  const I off2=base[I(bucket)%23],off1=base[(I(bucket)/23)%23],off0=base[I(bucket)/529];
  const B* p=lm.terms+pos;
  for(I i=0;i<count;++i,p+=width) {
    I a,b,c,x=0,score;
    if constexpr(j==3){
      I r;memcpy(&r,p,4);
      score=r/(362*362*362);
      a=r/(362*362)%362+off0;b=r/362%362+off1;c=r%362+off2;
    }else{
      U r;memcpy(&r,p,8);
      score=I((r>>40)&127);x=I(r>>27)&8191;
      a=I((r>>18)&511)+off0;b=I((r>>9)&511)+off1;c=I(r&511)+off2;
    }
    if(score<(v.auxiliary>>53))break; // each length is sorted by descending score
    U item=(U(score)<<53)|(U(j-3)<<52)|(((U(c)<<26)|(U(b)<<13)|a)<<(13*(j-3)))|x;
    if(item<=v.auxiliary || a>=4320 || b>=4320 || c>=4320 || x>=4320)continue;
    bool ok=true;
    for(int z=j-1;z>=0;--z) {
     I rid=(item>>((j-z-1)*13))&8191;
     I code=lm.word[rid*2+1],constraint=ids[z];
     if(code>=512||(z==3&&lm.alpha[code]!=first)||(constraint>1&&constraint!=code)||(constraint==1&&!lm.retro[code])){ok=false;break;}
    }
    if(ok){v.auxiliary=item;break;}
  }
 }
 template<int j=1>void expand(int t,int pos,int bin,int* ids,int shorts){
  const Layer& v=layers[pos];constexpr int off[]={0,0,23,552,12719},pow[]={0,1,23,529};
  for(int i=0;i<v.nt;i++){
   auto [id,a]=v.tok[i];int first=LM::idx(key[a]-97);
   int b=bin;if constexpr(j<=3)b+=first*pow[j];
   int idx=b+off[j]; ids[j-1]=id;
   if constexpr(j==1){
     if(id>1)idx=24886+id;
     else if(id==1)idx=24886+(key[a]=='z'?0:key[a]=='s'?1:2);
   }
   if constexpr(j>=3)if(a==0 && shorts+(id<2)>0)
     whole<j>(layers[t],b,first,ids);
   if(t<=bound)phrase<j>(t,a,idx>=12719?(j==1 ? first : 552+b):idx,first,ids,shorts+(id<2));
   int lo=lm.off(idx),hi=lm.off(idx+1); if(lo<hi){
    int count=0,maxItems=t<5 ? (j==1?6:4) : (j==1 && id==0 ? 8 : j<=2?budget:lm.multi);
    // Pure, short initials have no extra syllable constraint. A few
    // more whole readings are cheap here, even for a very dense bucket.
    const bool compact=j>1 && a==0 && t==j && shorts+(id<2)==j && !brief;
    if(compact && j<=3)maxItems=ctx?12:7;
    if(hi>229095 || (hi-lo)%(j==1?2:j))continue;
    if constexpr(j==1) {
     // Exact, initial and zh/ch/sh postings have already been filtered
     // by reading. Do not rescan their syllables on every keystroke.
     const H* stop=lm.entries+min(hi,lo+maxItems*2);
     for(auto r=lm.entries+lo;r<stop;r+=2) {
      if((r[1]&8191)<4320)append(t,r,1,shorts+(id<2),r[0],a);
     }
    } else {
    const H *stop=lm.entries+hi;
    // Pure initials are already checked in the bucket prefix. Each
    // partially or fully spelled syllable still has a mandatory check.
    bool quick=j<4 && id==0;
    for(int p=0;p<j-1;++p)quick &= ids[p]==0;
    for(auto r=lm.entries+lo;r<stop;r+=(j==1?2:j)){
     bool hit=true;
     if(!quick)for(int k=0;k<j;k++){
      int rid=(r[j-k-(j>1)]&8191);if(rid>=4320){hit=false;break;}int constraint=ids[k],sy=lm.word[rid*2+1];
      if(sy>=512||(j==4&&k==3&&lm.alpha[sy]!=first)||(constraint>1&&constraint!=sy)||(constraint==1&&!lm.retro[sy])){hit=false;break;}
     }
     if(quick){for(int z=0;z<j;z++)hit &= ((r[z]&8191)<4320); }if(!hit)continue;
     {
      H scratch[5];int cost=0;
      for(int x=0;x<j;x++){cost|=(r[x]>>13)<<(x*3); scratch[1+x]=r[x]&8191;}
      int adjusted=cost*2;
      if constexpr(j<=3)if(compact && lm.degree){
        const int deg=lm.neighbors<j>(int(r-lm.entries));
        adjusted-=(j==2?9:5)*(deg-(j==2?7:4));
      }
      if constexpr(j<=3)if(compact && lm.degree) {
         U term=0; for(int x=1;x<=j;x++)term=term<<16|lm.word[scratch[x]*2];
         int confidence=-adjusted-65-32*j;
         if(ctx)confidence+=lm.links.boundary(ctx,term);
         Layer& alternatives=initials[j-2];
         int slot=alternatives.used;
         if(slot<beam || confidence>alternatives.p[beam-1].score){
           if(slot==beam)--slot;else ++alternatives.used;
           while(slot>0 && confidence>alternatives.p[slot-1].score){
            alternatives.p[slot]=alternatives.p[slot-1];--slot;
           }
           alternatives.p[slot]={term,term,confidence,0,0,j,j,j,0};
         }
         if(count>=4){if(++count>=maxItems)break;continue;}
      }
      append(t,scratch,j,shorts+(id<2),cost*2,a);
     }
     if(++count>=maxItems)break;
    }
    }
   }
   if constexpr(j<4)if(a>0)expand<j+1>(t,a,b,ids,shorts+(id<2));
  }
 }
 int run(const B*k,int n,U context,H*dest,int*meta){
  int a=0;
  if(context==ctx)while(a<n&&a<end&&key[a]==k[a])a++;
  memcpy(key,k,n);end=n;ctx=context;layers[0].p[0].last=context;
  for(int t=a+1;t<=n;t++){
   auto &v=layers[t];v.auxiliary=0;v.used=v.nt=0;int c=k[t-1];
   if(c!='i'&&c!='u'&&c!='v')v.tok[v.nt++]={0,short(t-1)};
   if(t>=2&&c=='h'&&(k[t-2]=='s'||k[t-2]=='c'||k[t-2]=='z'))v.tok[v.nt++]={1,short(t-2)};
   I u=0,factor=1;
   for(int p=t-1;p>=0&&p>=t-6;p--){
    u+=(k[p]-96)*factor;factor*=27;int id=lm.id(u);if(id)v.tok[v.nt++]={short(id),short(p)};
   }
   // A short spelling with a vowel competes with a one-key repair.
   // Score each frontier using only its own prefix so edits stay incremental.
   constexpr I vowels=(1u<<0)|(1u<<4)|(1u<<8)|(1u<<14)|(1u<<20)|(1u<<21);
   brief=false;
   if(t<=5)for(int b=0;b<t;b++)brief|=((1u<<(k[b]-97))&vowels)!=0;
   if(t<=bound){clauses[t].n=0;clauses[t].finish.score=0;}
   if(t==2 || t==3)initials[t-2].used=0;
   int ids[4];expand(t,t,0,ids,0);
   if(t<=bound) {
     Clauses &c=clauses[t];U m=0;
     for(int i=0;i<c.n;i++)m|=lm.speech.mask(c.paths[i].id);
     c.mask=m;
   }

  }
  const Layer* final=&layers[n];
  if(n==2 || n==3) {
     const Layer& alternatives=initials[n-2];
     if(alternatives.used && (n==2 || !final->used || final->p[0].prev==0 || alternatives.p[0].score+12>final->p[0].score))final=&alternatives;
  }
  int count=final->used;
  for(int i=0;i<count;i++){
   const Path& z=final->p[i];int t=n,l=z.length,index=i;
   meta[3*i]=z.score;meta[3*i+1]=l;meta[3*i+2]=z.shorts+(z.prev==0?256:0);
   while(t>0){const auto &p=(t==n?*final:layers[t]).p[index];U q=p.part;
    for(int b=0;b<p.units;b++){dest[i*96+--l]=q&65535;q>>=16;}
    index=p.source;t=p.prev;
   }
  }
  U term=layers[n].auxiliary;
  meta[12]=0;
  if(term){
   int len=3+int((term>>52)&1);
   for(int i=0;i<len;i++)dest[384+i]=lm.word[2*((term>>(13*i))&8191)];
   meta[12]=len;meta[13]=term>>53;
  }
  emitPhrase(n,dest,meta);
  return count;
 }
};
extern "C" LM* loadLM(const I*t,const I*lm,const I*bg,const I*small){return new LM(t,lm,bg,small);}
extern "C" void attachDialogue(LM*l,const H*data,size_t n){l->speech.attach(data,n);}
extern "C" void attachTerms(LM*l,const void*data,size_t n) {
 if(!data||n!=340524)return;
 l->block=(const B*)data;
 l->terms=l->block+3*12167;
}
extern "C" void attachLinks(LM*l,const void*data,size_t n){l->links=WordLinks(data,n);}
extern "C" void attachDegree(LM*l,const void*data,size_t n){
 l->degree=data && n==19855?(const B*)data:nullptr;
}
extern "C" bool supportedClause(const LM*l,const H*text,int n){
 if(!l || !l->dir || n<4 || n>6)return false;
 U prior=0;
 for(int p=0;p<n;p++) {
  prior=(prior<<16)|text[p];
  if(p>=3 && l->hint(prior)==6)return true;
  if(p>=2){
   int h=l->hint(prior&0xffffffffffffull);
   if(n>=5 && (h==3||h==5))return true;
  }
 }
 if(n==4)return l->links.score((I(text[0])<<16)|text[1],(I(text[2])<<16)|text[3])>20;
 return false;
}
extern "C" int checkPairHint(const LM*l,U x){return l->hint(x);}
extern "C" Search* createSearch(const LM*l){
 auto d=new Search(*l);
 return d;
}
extern "C" void deleteSearch(Search*p){delete p;}
extern "C" int runSearch(Search*p,const B*k,int n,U ctx,H*dest,int*meta){
 if(n>96||n<1)return 0;
 for(int i=0;i<n;i++)if(k[i]<97||k[i]>122)return 0;
 return p->run(k,n,ctx,dest,meta);
}


#include "EditLookup.hpp"
#include "FastSlip.hpp"
