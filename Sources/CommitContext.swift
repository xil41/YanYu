import Foundation

/// Short-lived, editor-local context. Only the host's own successful commits
/// enter this buffer. Neither text nor derived preferences are persisted.
struct CommitContext {
    private(set) var tail = ""
    var isEmpty: Bool { tail.isEmpty }
    private(set) var fields:UInt64=0
    private(set) var topics:UInt32=0
    private(set) var transmitted=""
    private var blocked=false
    private var words=[(spelling:[UInt8],text:String)]()
    private static let vocabulary=PinyinEngine()

    // The recent-term list supplies alternatives, independently of the beam.
    private mutating func indexTerms(_ text:String,truncated:Bool) {
        // Otherwise the entire preceding tail is still present. A sentence
        // break clears the index before this call.
        if truncated { words.removeAll { !tail.contains($0.text) } }
        guard !tail.isEmpty else{return}
        // The tail contains one BMP Han character or one delimiter
        // per position. Avoid counting every suffix as a grapheme array.
        let width=min(tail.utf8.count/3,text.count+3)
        var fragment=tail.suffix(width)
        var remaining=width
        while remaining>=2 {
            for n in stride(from:min(4,remaining),through:2,by:-1) {
                let word=fragment.prefix(n)
                guard let py=PinyinForecast.spelling(word),(5...18).contains(py.utf8.count),
                      Self.vocabulary.isWord(String(word),for:py) else{continue}
                words.removeAll{$0.text==word}
                if words.count>=16{words.removeFirst()}
                words.append((Array(py.utf8),String(word)))
                break
            }
            fragment=fragment.dropFirst();remaining-=1
        }
    }
    // Reuse the existing bounded term index after Space. No editor read,
    // persisted token or additional network field is needed.
    func recentInitials(_ raw:String)->String? {
        guard let first=raw.utf8.first else{return nil}
        for entry in words.reversed() where entry.spelling.first==first && entry.text.utf16.count==raw.utf8.count {
            if PinyinForecast.matchesAbbreviation(raw,entry.text) {return entry.text}
        }
        return nil
    }
    func relatedTerm(_ raw:String)->String? {
        guard !words.isEmpty,(4...19).contains(raw.utf8.count),
              raw.utf8.allSatisfy({(97...122).contains($0)}) else{return nil}
        let keys=Array(raw.utf8)
        for item in words.reversed() where PinyinEngine.isSingleSlip(keys,item.spelling) {
            return item.text
        }
        return nil
    }
    mutating func reset() { self=CommitContext() }

    // A space accepted as text is visible to the reader. In the local Hanzi
    // model its two neighbours can still be part of one word.
    mutating func space() {
        guard !tail.isEmpty else{return}
        transmitted=String((transmitted+" ").suffix(40))
    }
    static func exportable(_ text:String)->String {
        guard !text.isEmpty,text.utf8.count<=120,text.count<=40,
              text.unicodeScalars.allSatisfy({ (0x3400...0x4dbf).contains($0.value) ||
                (0x4e00...0x9fff).contains($0.value) || "，、： ".unicodeScalars.contains($0) }),
              text.unicodeScalars.contains(where:{$0.value>=0x3400}) else{return ""}
        guard !sensitive(text) else{return ""}
        return text
    }

    mutating func record(_ text: String) {
        guard !text.isEmpty else { return }
        // Ignore mixed identifiers, numbers, and unusually large inputs.
        guard text.utf8.count <= 384 else { reset(); return }
        var next = tail
        var display=transmitted
        for u in text.unicodeScalars {
            switch u.value {
            case 0x3400...0x4dbf, 0x4e00...0x9fff:
                if !blocked {
                    next.unicodeScalars.append(u)
                    display.unicodeScalars.append(u)
                }
            case 0x3002, 0xff01, 0xff1f, 0xff1b, 46, 33, 63, 59, 10, 13:
                words.removeAll()
                next = ""
                display=""
                blocked=false
            case 32,0x3000:
                if !blocked && !display.isEmpty {display.append(" ")}
            case 0xff0c, 0x3001, 0xff1a, 44, 58:
                if !next.isEmpty && next.last != "，" { next.append("，") }
                if !display.isEmpty { display.append(u.value==0x3001 ? "、" : u.value==58 || u.value==0xff1a ? "：" : "，") }
            default:
                reset()
                return
            }
        }
        if Self.sensitive(next) { reset();blocked=true;return }
        let truncated=next.utf8.count>120
        tail=truncated ? String(next.suffix(40)):next
        transmitted=display.utf8.count<=40 ? display:String(display.suffix(40))
        topics=SentenceDecoder.topicMask(tail)
        fields=SemanticFields.context(tail)
        indexTerms(text,truncated:truncated)
    }

    // Calls come after the Han/space/punctuation whitelist in record or
    // exportable. Discard the same separators while matching every suffix.
    // Do not normalize arbitrary user text through this fast path.
    private static func sensitive(_ text:String) -> Bool {
        var a:Unicode.Scalar="\0",b=a,c=a
        for d in text.unicodeScalars {
            switch d {
            case "，","、","："," ":continue
            case "码":if c=="密" || b=="验" && c=="证" || a=="电" && b=="话" && c=="号" || b=="安" && c=="全" || b=="支" && c=="付" || b=="登" && c=="录" || b=="动" && c=="态" {return true}
            case "令":if c=="口" {return true}
            case "号":if c=="账" || b=="手" && c=="机" || c=="卡" {return true}
            case "卡":if b=="银" && c=="行" || b=="信" && c=="用" {return true}
            case "证":if b=="身" && c=="份" {return true}
            case "钥":if c=="密" || c=="私" || c=="秘" {return true}
            case "牌":if c=="令" {return true}
            case "词":if b=="助" && c=="记" {return true}
            case "址":if c=="住" {return true}
            case "件":if a=="身" && b=="份" && c=="证" {return true}
            case "照":if c=="护" {return true}
            case "户":if c=="账" {return true}
            default:break
            }
            a=b;b=c;c=d
        }
        return false
    }
    private struct Reading {
        let value: String
        let endings: [String]
        let topics: [String]
        init(_ value: String, _ endings: String, _ topics: String = "") {
            self.value = value
            self.endings = endings.split(separator: " ").map(String.init)
            self.topics = topics.split(separator: " ").map(String.init)
        }
    }

    // Keys below are exact spellings. A directly adjoining cue outranks a
    // subject mentioned earlier, and the most recent topic wins a conflict.
    private static let readings: [String:[Reading]] = [
        "yujing": [
            Reading("语境","跨词 跨句 上下文 具体 不同 根据 结合 语言 结合当前 当前的","跨词 跨句 分词 语言学 用词 同音词 语义 选词 拼音 输入法 句子 翻译"),
            Reading("预警","天气 暴雨 高温 风险 灾害 发布 安全 橙色 红色","台风 暴雨 洪水 气象 天气 山洪 干旱 地震 风险 监测"),
            Reading("狱警","监狱的","监狱 服刑")
        ],
        "ci": [
            Reading("词","跨 选 用 拼音 单 动 形容 名 同义 反义 输入法 搜索 关键 候选 专有","输入法 拼音 分词 语义 词典 语境 词库"),
            Reading("次","下 上 这 那 几 一 两 三 四 五 六 七 八 九 十 每 再一 多"),
            Reading("此","因 至 从 自 为 由 如"),
            Reading("磁","电 退 消 永 核 磁生","磁场 电磁学 磁性")
        ],
        "shoudao": [
            Reading("收到","已经 刚 刚刚 还没 有没有 是否 尚未 终于 能否 可以 未能","邮件 短信 消息 订单 文件 包裹 附件 快递 资料 邀请"),
            Reading("受到","容易 经常 可能会 很难 深深 深刻 也会 免于 不会","影响 打击 约束 批评 干扰 限制 处罚")
        ],
        "fuhao": [
            Reading("负号","带个 忘了加 少了个 漏了个 负数前面的 少一个 漏掉了","正负 负数 减号 相反数 负值 取反"),
            Reading("符号","数学 物理 标点 单位 公式 特殊 运算 量子","公式 变量 字母 记号 标点 运算符"),
            Reading("富豪","亿万","财富榜 富豪榜")
        ],
        "zai": [
            Reading("再","等会 等会儿 到时候 待会儿 稍后 晚点 一会儿 下次 之后 完了 然后 改天 还要 请 不妨"),
            Reading("在","正 现 刚才 就 待 住 放 留 站 还 仍然 一直 所 处 发生"),
            Reading("载","下 上 装 记 承 连 刊 转 负")
        ],
        "lai": [
            Reading("来","过 回 出 进 起 让他 快 将 未 后 再 重"),
            Reading("赖","依 信 耍 仰 抵 无")
        ],
        "yijian": [
            Reading("意见","提出 征求 采纳 有什么 您的 你的 审稿","评审 审稿 建议 反馈"),
            Reading("一件","买了 想买 还有 寄了 再来 带了","衣服 外套 快递 行李")
        ],
        "jiudian": [
            Reading("九点","早上 上午 下午 晚上 今晚 明早 从 到 刚好","开会 会议 出发 时间"),
            Reading("酒店","预订 预定 入住 住在 订了 一家 五星级","前台 客房 住宿 预订 退房")
        ],
        "gongshi": [
            Reading("公式","代入 这个 推导 计算 数学","方程 微分 积分 物理 推导 证明"),
            Reading("共识","达成 形成 取得 基本 广泛","协商 谈判"),
            Reading("公示","进行 网上 名单","公告 招标 中标")
        ],
        "tuidao": [
            Reading("推导","重新 数学 公式 理论 这段 下面的","方程 公式 积分 计算 证明 论文"),
            Reading("推倒","把墙 把他 一把")
        ],
        "nihe": [Reading("拟合","重新 曲线 线性 非线性 用来","数据 实验 曲线 参数 误差 样本 回归 模型")],
        "lizi": [
            Reading("粒子","基本 带电 微观 一个带电","物理 量子 散射 动量 对撞 衰变 粒子"),
            Reading("例子","举个 举一个 举些 举几个 这个 一些","举例 举个")
        ],
        "daochu": [
            Reading("导出","批量 直接 重新 如何 点击","文件 表格 文档 数据库 格式 图像"),
            Reading("到处","满街 满地 遍地")
        ]
    ]

    /// Return a move-to-front index, never a new string or a prefix choice.
    func preferred(raw: String, choices: [PinyinCandidate],includeFirst:Bool=false) -> Int? {
        guard !tail.isEmpty, choices.count > 1, raw.utf8.count <= 10,
              let options = Self.readings[raw] else { return nil }
        var best = 0, word: String?
        for option in options {
            var score = 0
            for cue in option.endings where tail.hasSuffix(cue) {
                score = max(score,100+cue.utf8.count)
            }
            if score == 0 && best < 100 {
                for cue in option.topics {
                    if let span = tail.range(of:cue,options:.backwards) {
                        score = max(score,1+tail.distance(from:tail.startIndex,to:span.upperBound))
                    }
                }
            }
            if score > best { best = score; word = option.value }
            else if score == best { word = nil }
        }
        guard let word, let index=choices.prefix(30).firstIndex(where:{
            $0.consumed == raw.utf8.count && $0.text == word
        }), includeFirst || index != 0 else { return nil }
        return index
    }
}
