// Offline generator for Resources/Pinyin.tsv. Run from the input-method directory.
// Data sources: handwritten words below and Foundation's character transliteration.
// The app loads the compact result and never runs this generator.
import CoreFoundation
import Foundation

// Put common homophones and alternative readings ahead of the Unicode fallback.
let preferred = """
a 啊阿吖
ai 爱哎唉艾矮挨癌碍埃哀
an 按安案暗岸鞍俺
ang 昂盎
ao 奥熬澳傲凹敖
ba 吧把八爸巴拔罢霸坝
bai 百白拜摆败柏
ban 办半版班般板搬伴
bang 帮棒邦榜绑磅
bao 包报保宝抱暴爆饱薄
bei 被北备背杯倍贝悲碑
ben 本笨奔苯
beng 崩泵蹦
bi 比必笔币闭毕避逼鼻壁彼
bian 边变便编遍辨辩扁
biao 表标彪
bie 别憋
bin 宾滨斌
bing 并病兵冰饼丙
bo 波播博拨伯薄玻泊
bu 不部步布补捕簿堡
ca 擦
cai 才菜猜财材彩采
can 参餐残惨
cang 藏仓苍
cao 草曹操槽
ce 测册策侧
cen 岑
ceng 层曾蹭
cha 差查茶插察叉
chai 拆柴差
chan 产缠禅馋
chang 长常场厂唱尝昌偿畅
chao 超朝吵炒潮抄
che 车撤扯彻
chen 陈晨沉称趁尘
cheng 成程城称乘承呈撑诚
chi 吃持迟尺赤池齿
chong 重冲充虫宠
chou 抽愁丑仇筹
chu 出处除初楚触储厨
chuan 传穿船串川
chuang 窗床创闯
chui 吹锤垂
chun 春纯唇
ci 次此词辞磁刺
cong 从聪丛
cu 粗促醋
cui 崔催脆翠
cun 存村寸
cuo 错措搓
da 大打达答搭
dai 带待代戴袋呆贷
dan 但单蛋担淡丹胆弹
dang 当党档挡
dao 到道导倒刀岛盗
de 的得地德
dei 得
den 扽
deng 等灯登邓
di 地第低底弟帝滴敌递抵的
dian 点电店典垫殿
diao 调掉吊钓雕
die 爹跌叠蝶
ding 定顶订丁盯钉
diu 丢
dong 动东懂冬洞董冻
dou 都斗豆抖
du 度读都独毒堵杜渡赌肚
duan 段短断端
dui 对队堆
dun 顿吨盾蹲
duo 多朵夺躲
e 额饿恶俄鹅呃
en 嗯恩
er 而二儿耳尔
fa 发法罚乏
fan 反饭翻范凡烦返犯番
fang 方放房防访仿
fei 非费飞废肥
fen 分份粉纷奋
feng 风封峰丰锋疯凤
fo 佛
fou 否
fu 复服付负附父符副福富夫府幅赴傅浮
ga 嘎尬
gai 该改概盖
gan 感干敢赶甘
gang 刚港岗钢
gao 高搞告稿
ge 个各格歌哥隔革
gei 给
gen 跟根
geng 更耕庚
gong 工公功共供宫攻弓
gou 够购狗构沟勾
gu 故古股顾估谷骨鼓固姑
gua 挂瓜刮
guai 怪乖拐
guan 关管观官惯馆冠
guang 光广逛
gui 规贵归轨鬼柜桂
gun 滚棍
guo 国过果郭锅
ha 哈
hai 还海害孩
han 汉含韩喊寒汗函
hang 行航杭
hao 好号浩耗豪毫
he 和合何喝河核盒呵荷贺
hei 黑嘿
hen 很恨狠
heng 横恒衡
hong 红宏洪轰
hou 后候厚侯
hu 户胡湖护互呼忽虎乎
hua 话花化画华划滑
huai 坏怀
huan 换还欢环缓患
huang 黄皇慌荒
hui 会回汇灰挥辉惠恢
hun 混婚魂
huo 或活火货获伙
ji 及级几机记计集即极系基际急己技积绩击吉鸡
jia 家加价假架佳甲夹
jian 见件间建减简键检尖健坚荐剪
jiang 将讲江奖降姜
jiao 交叫教较角脚觉校焦缴
jie 接节结解界借街阶姐届介截
jin 进今金近紧仅尽禁
jing 经京景静精境竞警竟净镜
jiu 就九久旧究酒救
ju 据局具举居句聚距剧巨
jue 觉决绝角
juan 卷捐圈
jun 均军君俊
ka 卡咖
kai 开凯
kan 看刊砍
kao 考靠烤
ke 可克科客课刻颗壳
ken 肯
kong 空控孔恐
kou 口扣
ku 库苦酷哭
kuai 快块
kuang 况框矿
kun 困昆
la 啦拉辣落
lai 来赖
lan 蓝兰栏懒烂览
lang 浪朗郎
lao 老劳牢
le 了乐勒
lei 类累雷泪
li 里理力利例李离立历礼丽粒
lia 俩
lian 连联练脸恋链
liang 两量良亮辆凉
liao 了料聊疗辽
lie 列烈裂
lin 林临邻
ling 另零领令灵龄
liu 刘六流留
long 龙隆笼
lou 楼漏露
lu 路录陆露鲁
lv 绿率旅吕律滤
lve 略掠
ma 吗嘛妈马码麻骂
mai 买卖麦
man 满慢蛮
mang 忙盲
mao 毛猫冒贸
me 么
mei 没每美妹梅枚
men 们门闷
meng 梦蒙猛
mi 米密迷秘
mian 面免棉
miao 秒描妙
min 民敏
ming 名明命鸣
mo 模末莫默摸磨墨
mou 某谋
mu 目木母幕模
na 那拿哪纳
nai 奶耐乃
nan 南难男
nao 脑闹
ne 呢
nei 内那
neng 能
ni 你尼拟泥逆
nian 年念
ning 宁凝
niu 牛扭
nong 弄农浓
nu 努怒
nv 女
nve 虐
o 哦噢
ou 欧偶
pai 排派拍牌
pan 盘判盼
pao 跑泡炮
pei 配陪培赔
peng 朋碰彭
pi 批皮匹
pian 片篇偏便
pin 拼品频贫
ping 平评屏瓶
po 破坡
pu 普谱铺
qi 起其期器气七奇企齐汽骑
qian 前钱千签迁浅欠
qiang 强枪墙抢
qiao 桥巧敲乔
qie 切且
qin 亲勤秦琴
qing 请情清轻青庆
qiu 求球秋
qu 去区取曲趣趋
quan 全权圈泉
que 确却缺雀
ran 然染
rang 让
re 热
ren 人任认仁
ri 日
rong 容融荣
ru 如入
san 三散
sao 扫
se 色
shang 上商尚伤
she 设社舍射
shei 谁
shen 什身深申神审甚
sheng 生省声升胜剩圣
shi 是时事十使式试实视市师识石世室始失释
shou 收手受首售守
shu 数书输属术树熟述署
shui 水谁睡
shuo 说硕
si 四思斯死司似丝
song 送松宋
su 速素苏诉
suan 算酸
sui 随岁虽
suo 所索锁
ta 他她它塔
tai 太台态泰
tan 谈探弹坦
tang 堂唐糖汤
te 特
ti 题体提替
tian 天填田添
tiao 条调跳挑
tie 贴铁
ting 听停挺庭厅
tong 同通统痛
tou 头投透
tu 图土突途
tui 推退腿
tuo 拖托脱
wan 完万晚玩弯
wang 网往王望忘
wei 为位未微维喂伟围委味
wen 问文闻温稳
wo 我握窝
wu 无五物务午武误屋吴
xi 系西习息细喜希洗析吸席
xia 下夏吓
xian 先现线显县限险鲜
xiang 想向相像项响香象
xiao 小校笑消效销晓
xie 写些谢协解斜鞋
xin 新心信欣
xing 行性形型星姓兴醒
xiu 修休秀
xu 需许续须序徐
xuan 选宣旋
xue 学雪血
xun 询讯寻训
ya 呀压亚牙
yan 研言眼验严演颜
yang 样养阳杨扬
yao 要药摇邀
ye 也业页夜叶爷
yi 一以已意亿易依衣议义医移译疑
yin 因音引银印隐
ying 应英影营硬赢
yong 用永拥
you 有又由友优右游油邮
yu 于与语域预余雨玉遇育鱼
yuan 元原员源远院圆愿
yue 月约越阅乐
yun 运云允
zai 在再载
zao 早造遭糟
ze 则责
zen 怎
zeng 增曾赠
zhang 张章长账涨掌
zhao 找照招赵着朝
zhe 这着者折
zhen 真阵针震镇
zheng 正整证政争征郑
zhi 之只知值至直指质制置志支纸职治
zhong 中重种众终钟
zhou 周州轴洲
zhu 主住注助著朱祝逐
zhuan 转专传赚
zi 子自字资紫
zong 总宗综
zu 组足族租
zui 最嘴罪
zuo 做作坐左昨座
"""

// The ordered list supplements the general-purpose word list with conversational
// and scientific chunks. Explicit readings handle polyphonic forms in context.
let phrases = """
你好 你们好 大家好 您好 你好世界 你在做什么 你在说什么 你好你好 老师好 你好啊 你好呀 你好吗 你是谁 你在哪 你在哪里 你在干嘛 在吗 早上好 晚上好 下午好 早安 晚安 好久不见 认识你很高兴 谢谢 非常感谢 太谢谢了 谢谢你 感谢 不好意思 对不起 没关系 不客气 辛苦了 打扰了 再见 回头见 明天见 一会儿见
好的 好啊 好呀 好吧 好的好的 好的谢谢 行吗 行吧 可以 可以的 可以啊 可以吗 可不可以 能不能 是否可以 这个可以 这样可以 你看一下 看一看 我看看 我知道了 明白了 知道了 收到了 没问题 没事 没有问题 没关系 我觉得 我认为 我想 我想要 我需要 我不知道 我也是 我喜欢 我喜欢你 我爱你 我爱中国 我们 我们的 你的 我的 他的 她的 它的 你们 他们 她们 大家 自己
我今天 我明天 我要 我会 我是 你是 今天的 因此 于是 又是 我来 我去 我有 我没有 我可以 我们可以 我们一起 我们要 你可以 我在 你在 他在 是的 是不是 就是 不是 不要 不用 为什么呢 请问 请你 请帮我 帮我一下 帮我 帮忙 麻烦 麻烦你 请检查 请确认 请稍等 稍等一下 等一下 等一会儿 过一会儿 一下 一起 一会儿 一点儿 有点儿 有点 一部分 一个人 一个 一些 一次 这个 那个 这些 那些 这里 那里 怎么 怎么样 怎么办 为什么 什么 什么意思 什么时候 哪里 哪个 多少 多少次 几点 几号 今天 今天下午 今天晚上 今天上午 明天 明天上午 明天下午 明天晚上 昨天 后天 下周 上周 周末 星期一 星期二 星期三 星期四 星期五 星期六 星期天 现在 刚才 之前 之后 以前 最近 目前 马上 已经 一直 正在 先把 再把 还有 没有 有没有 可能 应该 需要 必须 希望 感觉 确实 真的 这样 那样 所以 因为 如果 然后 但是 不过 而且 已有 继续 开始 开会 会议 讨论 方便 有空 发给我 发给你 发一下 发过来 收一下 记一下 整理一下 核对一下 检查一下 帮我看看
天气 天气预报 今天天气 天气很好 出发 开始工作 审阅 文档 数据 数据分析 数据结构 处理数据 复核 帮忙检查 运行一下 代码检查 电脑上 请把 邮件地址 出现 问题 提交代码 常用 对不起 打开文件 稍后 联系 安排 时间 电话 开会 参加会议 下午三点 上午十点 什么时候开始 北京 北京大学 北京时间 清华大学 中国 中国人 中华人民共和国 中国科学院 中国科学技术大学 北京市 上海 深圳 广州 成都 南京 西安 香港 台湾 重庆 银行 行业 行为 行走 音乐 快乐 长度 长大 重新 重复 重要 觉得 了解 处理 学校 校对 计算 计算机 电脑 工作 工作站 系统设置 网络 服务器 登录 输入 输入法 中文 中文输入法 拼音 拼音输入 拼音输入法 全拼 简拼 简体中文 英文 中英文 中英混输 混合输入 混合语音 语音输入 语音输入法 语音识别 语音转文字 语音转写 麦克风 自动标点 语音 录音 识别 转写 候选 候选词 选词 同音字 错别字 快捷键 按住 松开 光标 文本 撤销 粘贴 剪贴板 轻量 轻量级 免费 免费额度 每个月 额度 账户 账单 金额 付费 调用 接口 本地 离线 使用 测试 测试一下 我们一起 这是 这是一个 这是一个测试 你好世界 世界 人工智能 大语言模型 模型 语言模型 数据库 搜索引擎 机器学习 深度学习 神经网络
科研 研究 研究生 科学 物理 物理学 高能物理 粒子物理 粒子物理学 理论物理 量子 量子力学 量子场论 量子电动力学 量子色动力学 统计物理 凝聚态 凝聚态物理 广义相对论 狭义相对论 标准模型 核物理 正电子 电子 光子 胶子 夸克 中微子 强子 费米子 玻色子 轻子 希格斯 希格斯玻色子 希格斯机制 对撞机 大型强子对撞机 费曼 费曼图 费曼规则 费曼积分 费曼参数 路径积分 作用量 拉格朗日量 哈密顿量 散射 散射振幅 散射截面 微分截面 振幅 矩阵元 相空间 传播子 产生湮灭算符 洛伦兹 洛伦兹变换 杨米尔斯 规范场 规范不变性 洛伦兹不变性 重整化 正则化 维数正规化 维数正则化 强相互作用 微扰论 微扰 非微扰 耦合常数 跑动耦合常数 分布函数 部分子 部分子分布函数 对称性 对称性破缺 自发对称性破缺 电弱 电弱相互作用 有效理论 有效场论 圈图 树图 一圈 两圈 高阶修正 末态 初态 质心系 衰变 分支比 衰变宽度 螺旋度 自旋 质子 中子 电子伏特 反常维数 重整化群 运动学 动力学 截面 快度 横动量 四动量 四维动量 动量守恒 能量守恒 共振态 极化 涨落 红外发散 紫外发散 分裂函数 求和规则 渐近自由 软胶子 微分方程 偏微分方程 薛定谔方程 狄拉克方程 本征值 本征态 量子态 湮灭算符 产生算符 散度 梯度 积分 定积分 积分变量 被积函数 积分上限 积分下限 边界条件 初始条件 归一化 约定 符号 矩阵 矢量 张量 傅里叶 傅里叶变换 拉普拉斯变换 李群 李代数 希尔伯特空间 群论 复变函数 场论 级数 收敛 收敛性 展开 泰勒展开 近似 近似值 幂次 因子 常数 因子化 公式 方程 系数 等式 不等式 等号 左边 右边 第一项 第二项 第三项 分子 分母 分析 证明 推导 计算结果 验证 验算 复算 独立推导 手稿 手写 论文 文献 原文 参考文献 引用 预印本 勘误 最新版本 附录 审稿 审稿人 修改 修改一下 复现 重现 物理量 单位 变量 参数 参数空间 数值 数值计算 科学计算 解析解 数值解 数值积分 数值模拟 蒙特卡洛 置信区间 误差 误差分析 统计误差 系统误差 统计显著性 截止 量纲 极限 反例 假设 结论 对应关系
代码 脚本 目录 文件 文件夹 日志 运行 运行时间 内存 资源 性能 耗时 占用 内存占用 延迟 网络延迟 模型选择 隐私 本地运行 测试用例 检查 代码审查 终端 命令行 环境变量 命令 权限 苹果 苹果电脑 浏览器 谷歌 微软 微信 抖音 邮件 邮箱 开发 开发者 下载 安装 配置 编译 构建 修复 调试 版本 更新 升级 提交 推送 分支 合并 源码 开源 词库 词频 纠错 缓存 自动补全 服务器地址 文件路径 云端 同步 复制 链接 连接 断开 删除 清理 备份 保存 恢复 打开 关闭 设置 默认 自定义 结果 返回 输出 键盘 菜单栏 应用 程序 应用程序 应用场景 用户体验 需求 实用 体验
"""
let special: [String: String] = [
    "银行":"yin'hang", "行业":"hang'ye", "音乐":"yin'yue", "快乐":"kuai'le",
    "长度":"chang'du", "长大":"zhang'da", "重庆":"chong'qing",
    "重新":"chong'xin", "重复":"chong'fu", "觉得":"jue'de", "我觉得":"wo'jue'de",
    "了解":"liao'jie", "校对":"jiao'dui", "重整化":"chong'zheng'hua",
    "重整化群":"chong'zheng'hua'qun", "还原":"huan'yuan",
    "量子色动力学":"liang'zi'se'dong'li'xue", "重现":"chong'xian",
    "没关系":"mei'guan'xi", "说服":"shuo'fu", "输入法":"shu'ru'fa",
    "本地":"ben'di", "本地运行":"ben'di'yun'xing", "调试":"tiao'shi",
    "命令行":"ming'ling'hang", "服务器地址":"fu'wu'qi'di'zhi"
]
func spelling(_ word: String) -> String? {
    if let value = special[word] { return value }
    guard let py = word.applyingTransform(.mandarinToLatin, reverse: false) else { return nil }
    let mapped = String(py.decomposedStringWithCanonicalMapping.unicodeScalars.compactMap { scalar -> Character? in
        if scalar.value == 0x308 { return Character("~") }
        guard scalar.value < 128 else { return nil }
        return Character(scalar)
    }).replacingOccurrences(of: "u~", with: "v")
    let syllables = mapped.split(separator: " ")
    guard syllables.count == word.count, mapped.utf8.allSatisfy({ $0 == 32 || (97...122).contains($0) }) else { return nil }
    return syllables.joined(separator: "'")
}

struct Row {
    let key: String
    let reading: String
    let text: String
    let priority: Int
}

var rows: [Row] = []
var unique = Set<String>()
func insert(_ word: String, _ pinyin: String, _ priority: Int) {
    let key = pinyin.replacingOccurrences(of: "'", with: "")
    guard unique.insert(key + word).inserted else { return }
    rows.append(Row(key: key, reading: pinyin, text: word, priority: priority))
}

for line in preferred.split(separator: "\n") {
    let parts = line.split(separator: " ")
    for (i, ch) in parts[1].enumerated() {
        insert(String(ch), String(parts[0]), max(1, 120000 / ((i+1)*(i+1))))
    }
}
for (idx, p) in phrases.split(whereSeparator: { $0.isWhitespace }).enumerated() {
    let word = String(p)
    guard let py = spelling(word) else { fatalError("Missing reading for \(word)") }
    insert(word, py, max(3000, 20000 - idx * 19))
}

// Short compositional units also make useful manual prefix choices.
for (word,key) in [("跨词","kua'ci"),("整句","zheng'ju"),("分词","fen'ci"),
                   ("上下文","shang'xia'wen"),("词序","ci'xu"),("语义","yu'yi"),
                   ("音节","yin'jie"),("字词","zi'ci"),("词组","ci'zu"),
                   ("同音词","tong'yin'ci"),("跨句","kua'ju"),("断句","duan'ju")] {
    insert(word,key,4800)
}
// GB 2312 level 1 and level 2 precede less common basic CJK characters.
let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
for v in 0x4E00...0x9FFF {
    let s = String(Unicode.Scalar(v)!)
    guard let py = spelling(s), !py.isEmpty else { continue }
    var frequency = 1
    if let d = s.data(using: gb), d.count == 2 && d[1] >= 0xA1 {
        if (0xB0...0xD7).contains(d[0]) { frequency = 25 }
        if (0xD8...0xF7).contains(d[0]) { frequency = 5 }
    }
    insert(s, py, frequency)
}
rows.sort {
    if $0.key != $1.key { return $0.key < $1.key }
    if $0.priority != $1.priority { return $0.priority > $1.priority }
    return $0.text < $1.text
}
let src = rows.map { "\($0.reading)\t\($0.text)\t\($0.priority)\n" }.joined()
try src.write(toFile: "Resources/Pinyin.tsv", atomically: true, encoding: .utf8)
print("Pinyin.tsv: \(rows.count) readings")
