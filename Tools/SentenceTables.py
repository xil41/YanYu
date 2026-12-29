"""Offline generator for whole-sentence word priors. See NOTICE.md for attribution.
Usage: python3 -B Tools/SentenceTables.py path/to/dicts.zip Resources/Lattice.yyp
"""
import collections
import functools
import hashlib
import io
import math
from pathlib import Path
import struct
import sys
import unicodedata
import zipfile

folder = Path(__file__).resolve().parents[1] / 'Resources'
archive = Path(sys.argv[1])
if hashlib.sha256(archive.read_bytes()).hexdigest() != '1ddb6a1c5ddb1ccca7409f5e71e873317bfa943baed85343f36c77f5038eaaba':
    sys.exit("Unexpected dictionary archive. See NOTICE.md for revision.")
terms = {}
@functools.lru_cache(None)
def spelling(s):
    s = unicodedata.normalize('NFD', s).replace('u\u0308','v')
    s = ''.join(c for c in s if 'a' <= c <= 'z')
    if s.startswith(('jv','qv','xv','yv')):
        s = s[0]+'u'+s[2:]
    return s

def insert(code, word, v):
    if (0 < len(code) <= 24 and code.isascii() and code.isalpha() and code.islower()
            and v > 0 and 1 <= len(word) <= 4 and all(0x4e00 <= ord(c) < 0xa000 for c in word)):
        terms[code,word] = max(v, terms.get((code,word),0))

with zipfile.ZipFile(archive) as z:
    for name in ('zi','jichu'):
        with io.TextIOWrapper(z.open('dicts/'+name+'.dict.yaml'),encoding='utf-8') as source:
            for line in source:
                row = line.rstrip().split('\t')
                if len(row)!=3:continue
                w,p,f = row
                n = len(w)
                if not 1<=n<=4 or not f.isdigit():continue
                v = int(f)
                if v < (70,195,675,870)[n-1]:continue
                k = ''.join(spelling(x) for x in p.split())
                insert(k,w,v if n>1 else v**0.89)
for name in ('Words','Pinyin'):
    with (folder/(name+'.tsv')).open(encoding='utf-8') as rows:
        for line in rows:
            p,w,f = line.rstrip().split('\t')
            v = int(f)
            k = p.replace("'","")
            if name=='Pinyin':
                insert(k,w,v*(1.1 if len(w)==1 else 1.3))
            elif len(w)==1:insert(k,w,v*0.45)
            elif len(w)==2 and v>=26:insert(k,w,v*3.4)
            elif v>=90:insert(k,w,v*2.0)

technical=set()
for line in (folder/'Technical.lex').read_text(encoding='utf-8').splitlines():
    k,w = line.split('\t')
    assert 2 <= len(w) <= 4
    insert(k,w,(6200,3800,2700)[len(w)-2])
    technical.add(w)

# Closed functional classes influence word boundaries. Scientific terms are
# ordinary competing readings, with a boost when supported by context.
verbs=set('要 想 会 能 能够 可以 需要 应该 得 想要 必须 记得 试着 先 请 麻烦 帮忙 帮我 让我 让你 来 你 我 他 我们 他们 你们 大家 请你 准备 等下 现在 一会儿 稍后 然后 最后 再 还 刚 刚才 已经 今天 明天 后天 早上 晚上 下午 中午 上午 周末'.split())
actions=set('去 做 说 看 走 问 发 约 改 试 读 写 取 拿 查 放 打 等 来 回 交 买 卖 找 学 换 讲 算 加 开 调 确认 处理 讨论 修改 核对 计算 测试 考虑 听 申请 发给 带 加入 整理 更新 发布 解释 补充 补上 打开 核实 导出 发送 研究 看看 见面 说说 使用 帮忙 决定 联系 付款 审核 练习 保存 继续 执行 提交 接收 下载 检查 推导 处理 安排 吃饭 出发 推迟 打印 问问 聊 想 回来 比较 试试 学习 设计'.split())
measure=set('个 行 页 期 次 条 台 项 份 封 篇 把 组 座 张 件 趟 杯 点 个 字 块 遍 分 章 段 本 号 种 颗 处 场 位 步 题 小时 周 天 分钟'.split())
numbers=set('一二三四五六七八九十几两半每这那哪零多')
times=set('今天 明天 昨天 早上 上午 下午 晚上 凌晨 中午 傍晚 明早 周末 周一 周二 周三 周四 周五 周六 周日 今晚 昨晚 星期一 星期二 星期三 星期四 星期五 星期六 星期天'.split())
pronouns=set('你我他请把想咱')
terminal=set('吗吧呢了呀啊哦啦么嘛')
def flags(w):
    return (int(w in technical) | (int(w in verbs)<<1) | (int(w in actions)<<2) |
            (int(w in measure)<<3) | (int(w in numbers)<<4) | (int(w in times)<<5) |
            (int(w in pronouns)<<6) | (int(w in terminal)<<7))
# Supplement common word classes independently of their corpus frequency.
technical.update("数据 模型 结果 信号 公式 证明 定理 积分 导数 向量 方程 计算 质量 量子 粒子 物理 近似 条件 函数 边界 能量 动量 拟合 估计 实验 误差 测量 研究 数值 分析 计算机 公式 推导 审稿 论文 代码 编辑 导出 设置 运行 测试 编译 内存 速度 图像 图片 图表 程序 软件 修改 文件 版本 信息 控制 理论 输出 输入 工作 服务器 系统 讨论 功能 系数 坐标 约束 接口 文献 参数 分布 温度 空间 模式 极限 变化 变换 变量 关系 单位 分子 原子 自旋 仪器 统计 组合 概率 阶数 代入 化简 矩阵 周期 级数 频率 曲线 数据库".split())
for row in """
nihe 拟合 jianbing 简并 lizi 粒子 jifen 积分 gongshi 公式 tuidao 推导 daochu 导出 tongbu 同步 jiaoben 脚本 biaoti 标题 beizhu 备注
jinsi 近似 shuju 数据 xishu 系数 jisuan 计算 wucha 误差 zuhui 组会 nengpu 能谱 wendu 温度 xielv 斜率 weifen 微分
shenhe 审核 shengao 审稿 tuzhu 图注 gaiyao 概要 huizong 汇总 bianhao 编号 chugao 初稿 zhengwen 正文 tushuo 图说 wendang 文档 jielun 结论
jiaozheng 校正 zhengfu 正负 zhenghao 正号 fuhao 负号 shuliang 数量 duiying 对应 liangzi 量子 wuli 物理 jisuanji 计算机
yaoqiu 要求 renwu 任务 dizhi 地址 jianyi 建议 jindu 进度 baogao 报告 jiaoliu 交流 caogao 草稿 shiyan 实验 celiang 测量
""".strip().splitlines():
    words=row.split()
    for k,w in zip(words[::2],words[1::2]):
        technical.add(w)
        insert(k,w,11000)
# Give units and alternative counters consistent weights at all numbers.
for p,a in zip("yi liang san si wu liu qi ba jiu shi ji".split(),"一两三四五六七八九十几"):
    for u,b in zip("dian fen nian ge tian ci zhang ben fen bu zu xiang tiao ye hang wei bei feng zhou cheng jie chu".split(),"点分年个天次张本份步组项条页行位杯封周成阶处"):
        insert(p+u,a+b,4200 if b!="点" else 13000)
# General verb complements and reduplications, never complete sentences.
for p,a in zip("kan ting xie shuo du xue wen guan kai zuo deng fang xi mai zou pa cha shou hua ji gai jiao ti qi che na suan chi chuan ban xuan chuan liao tang dai wan lai zou ting xiu mo nong yong gao da shi qu xiang fa tui jie".split(), "看听写说读学问关开做等放洗买走爬查收画记改交提骑撤拿算吃传办选穿聊躺带玩来走停修摸弄用搞打试取想发推接"):
    insert(p+p,a+a,8000)
    for q,b in zip("hao wan dao cuo qing kan kai guo hui chu xia shang".split(),"好完到错清看开过回出下上"):
        if (p+q,a+b) in terms:insert(p+q,a+b,5200)
# Fixed lexical categories are packed into the high bits of the record.
places=set("在家 在外 在校 在职 在场 在内 在路上 在一起 在这 在那 在这里 在那里 在哪 在哪里 在公司 在学校 在办公室".split())
objects=set("论文 报告 修改 意见 审核 文件 需求 项目 消息 链接 邮件 订单 文档 表格 代码 报价 任务 申请 结果 推荐 稿子 数据 图表 版本 资料 名单 附件 材料 记录 文章 预算 视频 图片 日程 表单 数据库 会议 审批 设备 工作 实验 方案 进度 合同 通知 图纸 账号 地址 ".split())
state=set("完整 好 新 方便 安全 舒服 快 慢 难 冷 热 多 少 贵 忙 近 远 晚 早 清楚 高兴 辛苦 大 小 好看 累 堵 安静 明显 简单 有用 紧张 清晰 干净 难受".split())
modifiers=set("很 有点 有一点 挺 太 比较 特别 十分 相当 越来越 更 更加 那么 这么 真 非常 真的 感觉 好像 不太 都很".split())
before_again=set("今天 今晚 一会 一会儿 上次 以前 等等 马上 以后 下次 下周 然后 之后 等会儿 等会 到时候 还是 还要 记得 麻烦 先 不如 就 需要 想 想要 可以 明天 通过 再次 做完 看完 结束".split())
targets=set("邮件 附件 文档 材料 方案 稿子 申请 任务 作业 论文 图表 地址 预算 数据 文件 源码 报告 照片 链接 稿件 工资 需求 清单 信息 账户 通知 文章 收据 快递 订单 信件 包裹 合同 表格 问题 答案 结果".split())
# Common high-ambiguity readings, including result and direction complements.
# We give the same prior to the members of each class, then score in context.
def group(v, text):
    for term in text.split():
        code,w = term.split('/')
        insert(code,w,v)
group(38000,"""
huilai/回来 guoqu/过去 qilai/起来 shanglai/上来 jinlai/进来 chulai/出来 huilaile/回来了
shangqu/上去 chuqu/出去 naqu/拿去 nalai/拿来 fangxia/放下 faguoqu/发过去 fagei/发给
shui/谁 shei/谁 jidian/几点 jishi/几时 duojiu/多久 weishenme/为什么 nali/哪里 nayige/哪一个
youjian/邮件 tongbu/同步 fujian/附件 daochu/导出 peizhi/配置 tongzhi/通知 guize/规则 yuding/预订
""")
group(13000,"""
zhuyi/注意 zaiyi/在意 jinxing/进行 lianxi/联系 zailiao/再聊 zaiyue/再约 zaikan/再看 zaishuo/再说 zaijian/再见
gaitian/改天 buqi/补齐 bushang/补上 jindu/进度 dengdai/等待 chidao/迟到 laichi/来迟 yijing/已经
tuidao/推导 dudong/读懂 kanqing/看清 shuoqing/说清 tingqing/听清 tingbuqing/听不清 tingbudong/听不懂
maoliang/猫粮 gouliang/狗粮 meidian/没电 tingdian/停电 chongdian/充电 jiedian/节电 kaideng/开灯 guandeng/关灯
youyu/有雨 youxue/有雪 youfeng/有风 xiaoyu/小雨 yusan/雨伞 zuoche/坐车 woyao/我要
youzai/又在 youmei/又没 youyao/又要 youlai/又来 youshi/又是 zaideng/再等 zaishi/再试
gongzuori/工作日 zhezhou/这周 shangzhou/上周 xiazhou/下周 zheci/这次 zheban/这版 wancheng/完成
fankui/反馈 zhanghao/账号 jianli/简历 shenpi/审批 jieguo/结果 dangqian/当前 jiaoji/交集
qujian/区间 tuzhu/图注 shangchuan/上传 zhengli/整理 shuju/数据 jiaogao/交稿 jiancha/检查
""")
for a,b in zip("zou pao xie du kan chi shui shuo jiao zuo chang ting wan jiang kao mai kai hua xue yong xiao xiang ji zhu guo bian".split(),"走跑写读看吃睡说教做唱听玩讲考卖开画学用笑想记住过变"):
    insert(a+'de',b+'得',9400)
def annotation(w):
    return flags(w) | (int(w in places)<<8) | (int(w in objects)<<9) | (int(w in state)<<10) | (int(w in modifiers)<<11) | (int(w in before_again)<<12) | (int(w in targets)<<13)
# A compact evidence map for non-adjacent words. The group labels have
# no special meaning to the decoder. Ambiguous words can have several bits.
fields=collections.defaultdict(int)
domain={}
for i,line in enumerate((folder/'Topics.lex').read_text().splitlines()):
    theme,*words=line.split()
    assert i<30 and theme not in domain
    domain[theme]=1<<i
    for w in words:fields[w] |= 1<<i
for theme,terms_in_domain in {
    '数学':'数学 积分 求和 微分 算法 方差 导数 积分 误差 求解 收敛 递推 近似 截断 假设 步长 函数 曲线 多项式 级数 简并 边界 条件 取值 变换 次序',
    '物理':'物理 质量 区间 动量 位置 演化 守恒 初始 强度 简并 方向 偏差 分布 作用量 能量 碰撞 粒子 真空 激发 能谱',
    '实验':'研究 设备 分析 样品 结果 仿真 数据 初始 仪器 设置 模拟 数值 步长 网格 拟合 参数 误差 变化 极限 计算 收敛 输出 减半 实验 测试 模型 调整',
    '办公':'资料 附件 发票 合同 邮件 讨论 复印 修改 会议 周会 开会 沟通 确认 约定 记录 预算 初稿 档案 负责人 流程 签名 表格 文件 预约 下午 上午 安排 提交',
    '财务':'业务 单位 公司 全称 抬头 支付 名称 开户 地址 银行 账户 报销 发票 审批 收款 总额 报价',
    '物流':'发货 客户 样品 寄出 发出 寄到 收件 发件 运输 配送 收货 验货 前台 快递 收到 签收 运费 取货 包装 验收 备货 货物 订单',
    '旅行':'票价 行程 火车 航班 飞机 车站 车票 改签 退票 时间表 出发 酒店 晚点 机票 预订',
    '通勤':'到家 到站 车站 地铁站 公交站 地铁 公交 等车 出门 开车 堵车 到达 停车 下班',
    '购物':'包裹 商店 超市 商品 价格 价签 标签 包装 库存 价钱 快递 打折 收银 购买 商家 购物 收据',
    '饮食':'咸 甜 淡 辣 酸 汤 菜 面包 烤箱 牛奶 水果 面馆 面条 西瓜 冰箱 一碗 一杯 饮料',
    '编程':'运行 接口 更新 代码 版本 测试 调用 数据 变量 编译 系统 内存 算法 程序 服务 异常 日志 线程',
    '科研':'分析 方法 结果 文献 图表 推导 审稿 答辩 报告 论文 文章 公式 实验 组会 课题 讨论 图注 证明 结论 模型 假设 定义 检验 误差',
    '写作':'修改 语句 初稿 表格 图片 正文 附件 文字 参考 修改 文章 论文 稿件 图表 解释 摘要 说明 图注 结论 文献 资料',
}.items():
    for word in terms_in_domain.split():fields[word]|=domain[theme]
# Broader topic matches can survive an intervening preposition or classifier.
for theme, words in {
    '通勤':'出租车 红灯 绿灯 地铁口 车站 高架 换乘 拐弯 路口 下车 左转 右转',
    '实验':'时间 步长 温度 采样 记录 精度 量纲 拟合 调节 结果 初始 周期 峰 误差 量级 高度 测量 仪器 单位 测试 分析 减半 移动 方向',
    '数学':'证明 数学 极限 数列 积分 计算 模型 误差 初始 偏差 次数 取值 区间 变换 条件 函数 输出 零',
    '物理':'常数 力学 磁场 电场 实验 温度 粒子 能量 初始 速度 位移 电压 质量 信号 单位 波动 改变 零 峰 谱 振动',
    '购物':'礼物 付款 购买 顾客 商家 商品 买单 收银 订单 退款 价签 价格 服务 售后',
    '饮食':'杯 盘 口 碗 瓶 酸奶 食物 这碗 那碗 一碗 一盘 那盘 这盘 水果 饭 汤 米饭 点菜 一杯 外卖 厨房',
    '交往':'提醒 问候 叫 打电话 喊 告诉 说 问 打招呼 一声 说话 知道',
    '科研':'投稿 作者 研究 公式 论文 文章 推导 运算 数学 分析 审稿 组会 结果 讨论 计算 算法 参数 基础 数据 图表 项目 基金 材料 样品 次序 校稿',
    '办公':'会议室 办公室 手续 安排 修改 更新 提交 准备 周会 讨论 材料 资料 开会 附件 确认 会议 合同 文件 复印 打印 盖章 签字 重印 再印 两份 一份',
}.items():
    for word in words.split():fields[word]|=domain[theme]
for i,words in enumerate((
    '次 回 轮 句 重复 重新 试试 重做 重算 复核 一遍 两遍 几遍 再看 再算 再做 再跑 再试 再说 再读 再写 再查 再来 再检查',
    '天气 晚上 夜里 白天 晴 阴天 打雷 下雨 刮风 暴雨 下雪 大雨 大风 气温 预报 一场 这场 那场 半夜 风 雨 雪 雷',
    '设置 输入 输出 移动 方向 屏幕 相对 固定 光标 向左 向右 位置 往上 往下 左移 右移 参数 温度 平移 偏移 改变 初始',
    '动物 猫 狗 小狗 小猫 仓鼠 兔子 猫粮 狗粮 喂养 宠物 沙发 床底 窗台 养猫 散步 遛狗',
),26):
    for word in words.split():fields[word]|=1<<i
# Additional role combinations. Generated from word classes rather than
# storing full inputs, and applied only at matching syllable boundaries.
group(10000,"""
chushi/初始 jiezhi/截止 chufa/出发 yuji/预计 jihua/计划 huiyi/会议 zhouhui/周会
nuodao/挪到 zhuandao/转到 tuichi/推迟 gaiwei/改为 huifu/回复 huixin/回信
jichu/寄出 jilai/寄来 gaiqian/改签 yanhuo/验货 jiaqian/价签 quancheng/全称
yibian/一遍 yisheng/一声 yitang/一趟 yizhen/一阵 yixia/一下 yibu/一步 yiti/一题 yishi/一时
yishu/一束 shanghui/上回 xiahui/下回 zhehui/这回 gangcai/刚才 shenchu/伸出 tichu/提出
qingwen/请问 wenjian/文件 shengji/升级 taolun/讨论 zaipao/再跑
""")
for k,w in zip("ni wo ta nin zan women nimen tamen zanmen dajia mama baba tongshi tamen".split(),"你 我 他 您 咱 我们 你们 他们 咱们 大家 妈妈 爸爸 同事 她们".split()):
    for py,marker in [('ba','把'),('you','又'),('zai','再'),('de','的'),('hui','会'),('hai','还')]:
        insert(k+py,w+marker,10500)
for k,w in [('na','那'),('na','哪'),('zhe','这'),('yi','一'),('mei','每'),('ji','几')]:
    for py,unit in [('chang','场'),('jian','件'),('tiao','条'),('zhang','张'),('ben','本'),('ci','次'),('ju','句'),('ge','个'),('zhong','种'),('fen','份'),('kuai','块'),('zhi','只'),('wan','碗'),('wei','位'),('zu','组'),('duan','段'),('ci','次'),('jia','家'),('pi','批'),('qun','群'),('nian','年')]:
        insert(k+py,w+unit,11500)
for py,w in zip("zou zuo pao gao nong jian zhuan gai xie xuan diao shen ding fan jia yi kan yong pai suan fen cha yin ban da kai she huan".split(),"走做跑搞弄建转改写选调审定翻加移看用排算分查印搬打开设换"):
    if w not in "走跑看用":insert(py+'cheng',w+'成',6900)
    insert('zai'+py,'再'+w,7600)
time_units=set("这场 那场 这件 那件 这个 那个 咱们 有点 那种 这种 哪种 一种 这份 那份 这回 上回 下回 哪个 周一 周二 周三 周四 周五 下午 上午 夜里 今天 明天 下周 哪些 哪件 哪一 谁 时候 怎么 何时".split())
# Compositional direction and aspect, weighted below common dictionary words.
for stem,verb in zip("kan du xiang pao zuo shi wen ji suan jiang xie shuo hua cha shen kai guan diao ting mai mai yin jian she jia lai qu song".split(),"看读想跑做试问记算讲写说画查审开关调听买卖印减设加来去送"):
    insert('zai'+stem,'再'+verb,11000)
    insert(stem+'le',verb+'了',4000)
    insert(stem+'wan',verb+'完',4200)
for k,w in zip("qian hou shang xia zuo you".split(),"前后上下左右"):
    for stem,suffix in [('yi','移'),('jin','进'),('tui','推'),('tiao','调'),('zhuan','转'),('bian','边'),('mian','面'),('fang','方')]:
        if (k+stem,w+suffix) in terms:insert(k+stem,w+suffix,6000)
group(16000,"""
shanghui/上回 ganma/干嘛 jiancha/检查 zhuyi/注意 chongxin/重新 zhijie/直接 baocun/保存 yibian/一遍
shoudao/收到 meikong/没空 xiawu/下午 zaoshang/早上 tiqian/提前 diyici/第一次 zhoubian/周边
zuoyi/左移 youyi/右移 chushi/初始 fenxi/分析 panduan/判断 jilu/记录 tixing/提醒 jiangjie/讲解
tiaocheng/调成 zaitiao/再调 tiaozheng/调整 diaodong/调动 shecheng/设成 shewei/设为 gaiwei/改为 gaicheng/改成 biancheng/变成 fenwei/分为
""")
for word in "语境 语义 词语 词组 字词 跨词 词汇 上下文 整句 断句 分词 跨句 同音词 词序 音节 拼音 句子 翻译 段落 输入法 用词 语言 词典 语法 语音 联想".split():
    fields[word]|=1<<30
for k,w in list(terms):
    if fields.get(w,0) and len(w)>1:
        terms[k,w]=max(terms[k,w],5200)
    if w in time_units:terms[k,w]=max(terms[k,w],22000)
buckets=[[] for _ in range(65536)]
by_key=collections.defaultdict(list)
for (k,w),v in terms.items():
    by_key[k].append((v,w))
num=0
for k in sorted(by_key):
    chars,words=0,0
    record=bytearray()
    for v,w in sorted(by_key[k],key=lambda pair:(-pair[0],pair[1])):
        n=len(w)
        if n==1:
            if chars>=12 or v<25:continue
            chars+=1
        else:
            if words>=4:continue
            words+=1
        # Log frequency in eighths of a nat, optional topic bit, length and flags.
        score=max(1,min(127,round(8*math.log(v)))) | (128 if fields.get(w,0) else 0)
        bits=annotation(w)
        record.extend(struct.pack('<HB',score | (n-1)<<8 | (bits>>8)<<10,bits&255))
        if fields.get(w,0):record.extend(struct.pack('<I',fields[w]))
        record.extend(w.encode('utf-16-le'))
    if not record:continue
    num+=1
    code=k.encode('ascii')
    b=0
    for ch in code[::-1]:b=(b*131+ch)&65535
    buckets[b].append(bytes((len(code),chars+words))+code+record)
offsets=[]
blob=bytearray()
for rows in buckets:
    offsets.append(len(blob))
    for row in rows:blob.extend(bytes([len(row)+1])+row)
offsets.append(len(blob))
with Path(sys.argv[2]).open('wb') as out:
    out.write(struct.pack('<II',0x324c5959,num))
    out.write(struct.pack('<65537I',*offsets))
    out.write(blob)
print(num,'keys',len(terms),'entries before pruning',len(blob),'payload bytes')
