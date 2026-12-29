import Foundation

/// Only the uncommitted utterances of the current editor. No document access.
struct DictationDraft {
    struct Revision {
        let verbatim: String
        let text: String
        var polished: String?
        var review = false
        var label: String?
        var manualOnly = false
        // When a second utterance follows an uncommitted draft, delimit them
        // explicitly. Never parse the draft as a fresh instruction.
        var continuation: VoiceIntent.Writing?
        var requiresConfirmation:Bool { manualOnly || review || label != nil }
        var active: String { review ? text : (polished ?? text) }
    }

    private(set) var current: Revision?
    private var back: [Revision?] = []
    private var forward: [Revision?] = []
    var hasHistory:Bool { current != nil || !back.isEmpty || !forward.isEmpty }
    private let limit = 8
    private mutating func push(_ value:Revision?) {
        back.append(current)
        if back.count > limit { back.removeFirst() }
        current = value
        forward.removeAll()
    }
    mutating func undo() -> String {
        guard !back.isEmpty else { return "没有可撤销的语音修改" }
        forward.append(current)
        current = back.removeLast()
        return "已撤销，可说“恢复”"
    }
    mutating func redo() -> String {
        guard !forward.isEmpty else { return "没有可恢复的语音修改" }
        back.append(current)
        current = forward.removeLast()
        return "已恢复"
    }
    mutating func requireConfirmation() { current?.manualOnly = true }

    mutating func apply(_ speech:String, selected:String) -> (note:String, polish:Bool) {
        let inherited = current?.requiresConfirmation == true
        let previous = selected.isEmpty ? (current?.active ?? "") : selected
        if let prior = current, !previous.isEmpty, previous != prior.active {
            current = Revision(verbatim:prior.verbatim,text:previous,manualOnly:inherited)
        }
        let outcome = SpokenEdits.parse(speech,previous:previous)
        switch outcome {
        case .undo: return (undo(),false)
        case .redo: return (redo(),false)
        case .discard:
            if current == nil {
                let prefix = speech.replacingOccurrences(of:
                    #"[，。！？,.;；\s]*(?:啊[，,]?\s*不对|撤销上一句|刚才那句不要了|删除上一句)[，。！？,.;；\s]*$"#,
                    with:"",options:.regularExpression)
                guard !prefix.isEmpty, prefix != speech else { return ("草稿为空",false) }
                push(Revision(verbatim:speech,text:prefix))
            }
            push(nil)
            return ("已清空草稿，可说“撤销”",false)
        default: break
        }
        let separator = previous.isEmpty || previous.last?.isWhitespace == true ? "" : " "
        let verbatim = previous + separator + speech
        guard verbatim.count <= 8192 else { return ("草稿过长，已保留上一版。请先确认。",false) }
        if case .draft(let text) = outcome, !text.isEmpty {
            if current == nil && text != speech {
                // One utterance may contain its own edit. Undo can still restore
                // the original speech instead of losing the entire first turn.
                push(Revision(verbatim:verbatim,text:verbatim))
            }
            let continuation = !previous.isEmpty && text.hasPrefix(previous) && text.hasSuffix(speech)
                ? VoiceIntent.Writing(request:speech,source:previous) : nil
            push(Revision(verbatim:verbatim,text:text,manualOnly:inherited,continuation:continuation))
            let deletionOnly = text.count < previous.count && previous.hasPrefix(text)
            return (deletionOnly ? "已撤回，可说“撤销”" : "",!deletionOnly)
        }
        // Keep unclear self-corrections intact. Semantic rewrites need confirmation.
        let continuation = previous.isEmpty ? nil : VoiceIntent.Writing(request:speech,source:previous)
        push(Revision(verbatim:verbatim,text:verbatim,review:true,continuation:continuation))
        return ("改口有歧义，保留原稿",true)
    }
    mutating func transform(_ text:String, source:String, label:String) {
        push(Revision(verbatim:source, text:text, label:label))
    }

    mutating func write(_ result:String, label:String) {
        guard let item = current else { return }
        let original = item.continuation?.source ?? item.verbatim
        let revision = Revision(verbatim:original, text:result, label:label)
        // With a prior draft, replace only the latest instruction. Otherwise
        // retain the user's utterance on the undo stack, including prior edits.
        if item.continuation != nil {
            current = revision
            forward.removeAll()
        } else {
            push(revision)
        }
    }

    mutating func polish(_ revision:String) {
        guard var item = current, !revision.isEmpty else { return }
        // An exact, independent agreement can promote a repaired utterance
        // without granting permission to auto-insert an altered time or number.
        if item.review, item.continuation == nil, item.text == item.verbatim,
           SpokenEdits.confirmsRepair(item.verbatim,proposal:revision) {
            write(revision,label:"改写")
            return
        }
        item.polished = revision
        item.review = item.review || Self.needsReview(item.text,revision)
        current = item
    }

    // Flag changes to quoted numbers, science terms, units and negation rather
    // than silently preferring a more fluent but potentially incorrect edit.
    // Retain the unit and scale, including half-hours, so a changed unit
    // cannot disappear when the digits on both sides stay the same.
    private static let tokens = try! NSRegularExpression(pattern:
        #"(?i)[+−-]?(?:\d+(?:[.,]\d+)*(?:[eE][+−-]?\d+)?(?:十|百|千|万|亿|兆)*|[零〇一二两三四五六七八九十百千万亿兆壹贰叁肆伍陆柒捌玖拾佰仟萬億]+(?:点[零一二三四五六七八九]+)?|半)(?:点半|点一刻|点三刻|点钟|点|时半|时|小时|分钟|毫秒|秒钟|秒|分|刻|元|块钱|块|美元|美金|港元|人民币|欧元|日元|英镑|年|月|日|号|天|周|次|个|件|份|页|度|公里|公分|公斤|千克|千米|毫米|厘米|米|克|斤|吨|升|毫升|[%％])?|[a-zA-Zα-ωΑ-Ωμ]+(?:[-_/+.][a-zA-Z0-9]+)*|(?:星期|周|礼拜)[一二三四五六日天]|公斤|千克|千米|毫米|分钟|小时|毫秒|摄氏度|开尔文|不要|不|没有|没|并非|无|别|未|禁止|负"#)
    static func needsReview(_ a:String,_ b:String) -> Bool {
        func scan(_ t:String)->[String] {
            let raw = t as NSString
            return tokens.matches(in:t,range:NSRange(location:0,length:raw.length)).map { raw.substring(with:$0.range) }
        }
        if a.count > 24 && (b.count*3 < a.count || b.count > a.count*2) { return true }
        return scan(a) != scan(b)
    }
}
