import Foundation

/// Recognize a whole spoken editing instruction, never a substring of ordinary dictation.
/// The caller is responsible for choosing an authorized source and confirming the request.
struct SummaryCommand {
    enum Language: String, Decodable {
        case chinese = "zh-Hans"
        case english = "en"
        case bilingual = "zh-Hans+en"
    }
    let language: Language
    let length: Int
    let strict: Bool
    let request: String
    let lowerBound: Int
    let upperBound: Int

    static func count(_ text: String) -> Int {
        text.reduce(0) { $0 + ($1.isWhitespace ? 0 : 1) }
    }

    func inRange(_ output: String) -> Bool {
        length > 0 && (lowerBound...upperBound).contains(Self.count(output))
    }

    func payload(source: String, retry: Bool = false) -> String {
        let fields: [String: Any] = [
            "language": language.rawValue,
            "source": source, "length": length, "strict": strict, "request": request,
            "lowerBound": lowerBound, "upperBound": upperBound, "retry": retry,
        ]
        let data = try! JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    // Spaces are removed before matching. Keep the s of “75-character summary” with summary.
    private static let size = try! NSRegularExpression(
        pattern:
            #"([+-]?[0-9零〇一二两三四五六七八九十百千万亿]+)(?:个)?(?:汉字|字符|中文字|字|-?char(?:acter)?(?:s(?!ummar))?)"#)
    private static let sourceWords = """
        刚刚 刚才 上一段 上一句 上次 上面 上述 以上 之前 前面 这段 这句 这一段 这一句 这次 这场 本次 本轮 上文 这次的 本段
        选中的 已选中 选择的 选取的 选中 所选 选区 当前 我们 咱们 我们俩 我和你 你和我 我刚才说过 我刚刚说过 我刚才说 我刚刚说 我说过 我说 我讲的 说过 说的 这 的 那段 那句 所有 全部 整个
        内容 对话 谈话 讨论 聊天记录 聊天 文字 文字稿 文本 发言 语音 口述 草稿 记录 会议 交流 报告 信息 讲的 输入 话 句子
        this theselected theprevious our last above previous selected selection conversation dialogue discussion
        chat meeting transcript text content notes justnow whatijustsaid whatisaid the
        """
    private static let politeWords = "帮我 给我 请你 请 麻烦你 麻烦 劳驾 替我 为我 please helpme"
    private static let summaryWords = """
        根据 基于 针对 围绕 把 将 对 用 以 按 从 一段 一个 一份 一篇 简短 简要 简洁 精简 中文 英文 汉语 英语 中英文 双语
        写出 写成 写个 写份 写一写 写 做个 做成 做 进行 生成 给出 来个 来 整理成 整理为 整理 压缩成 浓缩成 提炼成 概括成 总结为
        总结成 归纳成 总结 概括 归纳 摘要 小结 要点 一下 一遍 个 份 段 成 为 就行 吧 谢谢 字数 在 控制在 限制在 限定在 约为 大约
        大概 约 左右 上下 以内 之内 不超过 最多 至多 精确到 精确 准确 严格控制在 严格 恰好 刚好 正好 限定为 正好是 等于 写到 不多不少
        basedon summarize summarise summary recap write give make generate brief short chinese english exactly about
        around within atmost nomorethan characters into of for in an a me it bilingual
        """
    private static let parts = tokens([sourceWords, politeWords, summaryWords])
    private static let translationParts = tokens([
        sourceWords, politeWords, "把 将 翻译成 翻译为 译成 译为 翻成 翻译一下 翻译 一下 英文 英语 english translate into to 吧 谢谢",
    ])

    // Longest first so e.g. 对话 is not split into 对 and 话.
    private static func tokens(_ lists: [String]) -> NSRegularExpression {
        let words = lists.joined(separator: " ").split(whereSeparator: { $0.isWhitespace })
        return try! NSRegularExpression(pattern: words.sorted { $0.count > $1.count }.joined(separator: "|"))
    }

    enum Scope { case selection, sentence, latest, history }

    // Choose the source from the same normalized words that authorized the
    // command. An ASR space inside “选中” must not redirect it to history.
    static func scope(_ speech:String) -> Scope {
        let text = speech.precomposedStringWithCompatibilityMapping.lowercased()
            .filter { !$0.isWhitespace && !",，、".contains($0) }
        if text.range(of:"选中|所选|选区|选择的|选取的|selected|selection",options:.regularExpression) != nil { return .selection }
        if text.range(of:"上一句|这句|这一句|那句|前一句|lastsentence|previoussentence|precedingsentence",options:.regularExpression) != nil { return .sentence }
        if text.range(of:"对话|谈话|聊天|讨论|会议|全部|所有|整个|以上|上文|上述|conversation|dialogue|chat|meeting|transcript|above",options:.regularExpression) != nil { return .history }
        return .latest
    }

    static func wantsSelection(_ speech: String) -> Bool { scope(speech) == .selection }

    private static func prepared(_ speech: String) -> String? {
        guard !speech.isEmpty, speech.utf8.count <= 600 else { return nil }
        let normalized = speech.precomposedStringWithCompatibilityMapping.lowercased().filter { !$0.isWhitespace }
        guard
            normalized.range(
                of: #"[?？“”「」『』‘’\"'《》`]|(?:能不能|能否|可以吗|是不是|是否|怎么|如何|为什么|不用|不要|不必|不想|不能|别|无需|并非|没有|如果|他说|她说|比如|例如|命令|功能|吗[。.!！]?$)"#,
                options: .regularExpression) == nil
        else { return nil }
        let text = normalized.trimmingCharacters(in: CharacterSet(charactersIn: "。.!！,，"))
        guard
            text.range(
                of: #"[。.!！;；]|^(?:刚才|刚刚|之前)?(?:我说|我刚才说|我刚刚说|我们讨论|我们说)(?:过|的)?[,，]?(?:请|帮我|给我|写|把|将|总结|翻译|概括|归纳)"#,
                options: .regularExpression) == nil
        else { return nil }
        return text.filter { !",，、".contains($0) }
    }

    static func translatesToEnglish(_ speech: String) -> Bool {
        guard let text = prepared(speech),
            wantsSelection(text)
                || text.range(
                    of: "刚才|刚刚|上面|以上|上述|之前|上文|前面|上一句|上一段|这段|这句|这一段|这一句|previous|above|last|whatijustsaid|whatisaid|this",
                    options: .regularExpression) != nil,
            text.range(
                of: #"(?:翻译成|翻译为|译成|译为|翻成)(?:英语|英文|english)(?:吧|谢谢)?$|^(?:please|helpme)*translate.+(?:into|to)(?:english|英文|英语)$"#,
                options: .regularExpression) != nil
        else { return false }
        return translationParts.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "").isEmpty
    }

    static func parse(_ speech: String) -> SummaryCommand? {
        let raw = speech.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var text = prepared(raw) else { return nil }
        guard text.range(of: #"总结|概括|摘要|归纳|小结|summari[sz]e|summary|recap"#, options: .regularExpression) != nil else { return nil }
        let sizes = size.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard sizes.count <= 1 else { return nil }
        var n = 100
        if let hit = sizes.first, let digits = Range(hit.range(at: 1), in: text),
            let section = Range(hit.range, in: text)
        {
            n = number(String(text[digits]))
            text.removeSubrange(section)
        }
        let maximum = text.range(of: "以内|之内|不超过|最多|至多|within|atmost|nomorethan", options: .regularExpression) != nil
        let exact = text.range(of: "精确|恰好|正好|刚好|不多不少|exactly", options: .regularExpression) != nil || (text.contains("严格") && !maximum)
        guard !(exact && maximum) else { return nil }
        guard text.range(of: #"[。.!！;；]|(?:总结|摘要|概括|小结|归纳)(?:的|是|要|需要)(?:内容|字数|什么|怎么|为|写)"#, options: .regularExpression) == nil else {
            return nil
        }
        // Require a request or a command verb.
        let direct = #"^(?:请|麻烦|劳驾|帮我|给我|为我|替我|写|做|生成|给出|来|整理|压缩|提炼|浓缩|总结|概括|归纳|please|helpme|write|summari[sz]e|recap|give|make|generate)"#
        let contextual = #"(?:帮我|给我|请|麻烦|为我|替我|总结一下|概括一下|归纳一下|总结成|总结为|进行总结|summari[sz]e)"#
        let scoped = #"^(?:根据|基于|针对|围绕|把|将|对|用|以|按|从|basedon).*(?:写|生成|整理成|做个|给出|总结|概括|归纳|write|generate)"#
        guard [direct, contextual, scoped].contains(where: { text.range(of: $0, options: .regularExpression) != nil }) else { return nil }
        let rest = parts.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        guard rest.isEmpty else { return nil }
        // Only a fixed language code crosses into the request instructions.
        let language:Language
        if text.contains("中英文") || text.contains("双语") || text.contains("bilingual") {
            language = .bilingual
        } else if text.range(of:"(?:用|写成|总结成|总结为)(?:中文|汉语|chinese)|inchinese",options:.regularExpression) != nil {
            language = .chinese
        } else if text.contains("英文") || text.contains("英语") || text.contains("english") {
            language = .english
        } else {
            language = .chinese
        }
        if !(1...1000).contains(n) { n = 0 }
        // Approximate requests allow ±10% (at least one character), clipped to 1...1000.
        let tolerance = max(1, n / 10)
        let lower = n == 0 ? 0 : exact ? n : maximum ? 1 : max(1, n - tolerance)
        let upper = exact || maximum || n == 0 ? n : min(1000, n + tolerance)
        return Self(language: language, length: n, strict: exact, request: raw, lowerBound: lower, upperBound: upper)
    }

    // Positional digits and descending Chinese units, including spoken 一百二 = 120.
    private static func number(_ text: String) -> Int {
        let digit: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        let unit: [Character: Int] = ["十": 10, "百": 100, "千": 1000]
        var subtotal = 0
        var value = 0
        var place = 10000
        var count = 0
        for c in text {
            if let v = digit[c] ?? (c.isASCII ? c.wholeNumberValue : nil) {
                value = value * 10 + v
                count += 1
                guard value <= 1000 else { return 0 }
            } else if let u = unit[c], u < place {
                guard count > 0 || (u == 10 && subtotal == 0) else { return 0 }
                subtotal += (count > 0 ? value : 1) * u
                value = 0
                place = u
                count = 0
            } else {
                return 0
            }
        }
        if count == 1 && place >= 100 && place < 10000 { value *= place / 10 }
        return subtotal + value
    }
}
