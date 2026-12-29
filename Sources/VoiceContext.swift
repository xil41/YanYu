import Foundation

// Bounded to one continuous session in the same editor. There is no document
// observer, pasteboard polling, persistence or permission to read other apps.
struct VoiceContext {
    private var tail = ""
    private var fragment = ""
    private(set) var last = ""
    private let limit = 7500

    private var blocked = false
    private static func sensitive(_ text:String) -> Bool {
        text.range(of:#"(?i)(sk-|password|密\s*[码碼钥鑰]|验\s*证\s*码|私\s*[钥鑰]|口\s*令|[a-z0-9_+/]{32,})"#,
                   options:.regularExpression) != nil
    }

    mutating func commit(_ text:String, spoken:Bool) {
        guard !text.isEmpty else { return }
        // A label and the value it protects can arrive as separate commits.
        // Inspect the boundary before truncating and suppress the rest of
        // the sentence even after forgetting the label itself.
        if blocked || Self.sensitive(String(tail.suffix(40)) + text) {
            self = VoiceContext()
            blocked = text.last(where:{ !$0.isWhitespace }).map { !"。！？.!?\n".contains($0) } ?? true
            return
        }
        if spoken {
            fragment = ""
            last = String(text.suffix(limit))
            tail = String((tail + (tail.isEmpty ? "" : " ") + text).suffix(limit))
        } else {
            fragment = String((fragment + text).suffix(limit))
            last = fragment
            if let c = text.last, "。！？.!?".contains(c) { fragment = "" }
            tail = String((tail + text).suffix(limit))
        }
    }

    func combined(with draft:String) -> String {
        guard !blocked, !Self.sensitive(String(tail.suffix(40)) + draft) else {return ""}
        if tail.isEmpty { return draft }
        return draft.isEmpty ? tail : tail + " " + draft
    }

    // One spoken commit can contain several sentences. Do not split a
    // decimal when narrowing the requested text to its final sentence.
    private static func lastSentence(_ text:String) -> String {
        let line=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let end=line.lastIndex(where:{ !"。！？.!?".contains($0) }) else{return ""}
        var start=line.startIndex
        for i in line[..<end].indices where "。！？.!?\n".contains(line[i]) {
            let next=line.index(after:i)
            if line[i]==".",i>line.startIndex,line[line.index(before:i)].isNumber,line[next].isNumber {continue}
            start=next
        }
        return String(line[start...]).trimmingCharacters(in:.whitespacesAndNewlines)
    }

    func source(for instruction:String, draft:String, summary:Bool) -> String {
        let scope=SummaryCommand.scope(instruction)
        guard scope != .selection, !blocked, !Self.sensitive(String(tail.suffix(40)) + draft) else{return ""}
        if summary && scope == .history {return combined(with:draft)}
        let latest=draft.isEmpty ? last : draft
        return scope == .sentence ? Self.lastSentence(latest) : latest
    }

    // The model classifies the task. It is not an authority to disclose
    // another turn. Limit new writing requests to the last committed utterance
    // and only when the *verified* speech explicitly refers back to it.
    func lastForWriting(_ verified:String) -> String? {
        guard !last.isEmpty, verified.utf8.count <= 2048,
              !SummaryCommand.wantsSelection(verified),
              verified.range(of:#"(?i)[“”「」『』‘’\"《》`]|他说|她说|曾说|例如|比如|如果|假如|不要|不用|不想|不必|无需|别把|(?:he|she|they) said|do not|don't|for example"#,
                             options:.regularExpression) == nil,
              verified.range(of:#"(?i)(?:刚才|刚刚|上一|前面|之前|方才|上面|上边|前一|以上|上述)(?:我)?(?:说的|说过的|讲的|写的|输入的|发的|的|那|这|一|个){0,5}(?:句|段|条|稿|内容|话|文字|消息|邮件|草稿)|上文|前文|\b(?:last|previous|preceding) (?:sentence|message|paragraph|draft)\b|what I just (?:said|wrote)"#,
                             options:.regularExpression) != nil else { return nil }
        let source=Self.lastSentence(last)
        return SummaryCommand.scope(verified) == .sentence ? (source.isEmpty ? nil : source) : last
    }

    // A comma, filler, unit, number or negation change invalidates a quick pass.
    // Only ignore terminal full stops and spaces at Han word boundaries.
    static func equivalent(_ a:String, _ b:String) -> Bool {
        if a == b { return true }
        func normalized(_ text:String) -> String {
            var value = text.trimmingCharacters(in:.whitespaces)
            if value.last == "。" || value.last == "." { value.removeLast() }
            return value.replacingOccurrences(of:#"(?<=\p{Han})\s+|\s+(?=\p{Han})"#,with:"",options:.regularExpression)
        }
        return normalized(a) == normalized(b)
    }

    // Live-only commands may be offered for explicit confirmation if the file
    // transcript still describes the same task. Never infer a selection from
    // the stream or override a negation, question, quotation or other command.
    static func disagreement(live:String, verified:String) -> (instruction:String,title:String)? {
        guard verified.utf8.count <= 600 else { return nil }
        let early = SummaryCommand.parse(live), late = SummaryCommand.parse(verified)
        let en = SummaryCommand.translatesToEnglish(live)
        let finalEN = SummaryCommand.translatesToEnglish(verified)
        let selection = SummaryCommand.wantsSelection(verified)
        if late != nil || finalEN {
            if early?.lowerBound == late?.lowerBound && early?.upperBound == late?.upperBound &&
               en == finalEN && SummaryCommand.scope(verified) == SummaryCommand.scope(live) { return nil }
        } else {
            guard early != nil || en, !selection, !SummaryCommand.wantsSelection(live),
                  verified.range(of:#"[?？“”「」『』‘’\"'《》]|不要|不用|不想|不能|无需|不必|别|怎么|如何|能否|能不能|是不是|是否|他说|她说|我说过|如果|比如|例如|命令|功能|吗|don't|never|not |can you"#,
                                 options:[.regularExpression,.caseInsensitive]) == nil else { return nil }
            let signal = en ? "翻译|译成|翻成|translate" : "总结|摘要|概括|小结|归纳|summari[sz]e|summary"
            guard verified.range(of:signal,options:[.regularExpression,.caseInsensitive]) != nil else { return nil }
        }
        let instruction = late != nil || finalEN ? verified : live
        let prefix = selection ? "选区" : ""
        if let spec = late ?? (finalEN ? nil : early) {
            guard spec.length > 0 else { return nil }
            let qualifier = spec.strict ? "恰好" : spec.lowerBound == 1 ? "≤" : "约"
            return (instruction,prefix + "总结" + qualifier + String(spec.length) + "字")
        }
        return (instruction,prefix + "译成英文")
    }
}
