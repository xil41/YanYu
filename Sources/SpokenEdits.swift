import Foundation

/// Apply only unambiguous edits to an uncommitted draft. No editor actions.
enum SpokenEdits {
    enum Outcome: Equatable { case draft(String), undo, redo, discard, uncertain }

    private static let endings = CharacterSet(charactersIn: "。！？!?.，,；;").union(.whitespacesAndNewlines)
    private static let quotes = CharacterSet(charactersIn: "“”‘’「」『』\"《》\u{60}")
    private static func trim(_ s: String) -> String { s.trimmingCharacters(in:.whitespacesAndNewlines) }
    private static func stem(_ s: String) -> String { s.trimmingCharacters(in:endings) }

    private static func join(_ a: String, _ b: String) -> String {
        guard let left = a.last, let right = b.first else { return a + b }
        let space = left.isASCII && right.isASCII && (right.isLetter || right.isNumber) &&
            (left.isLetter || left.isNumber || ".!?,;:".contains(left))
        return a + (space ? " " : "") + b
    }

    private static func matches(_ pattern: String, in text: String) -> [Range<String.Index>] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in:text, range:NSRange(text.startIndex..., in:text))
            .compactMap { Range($0.range, in:text) }
    }

    // A full stop inside a decimal, an initialism or a name is not a boundary.
    private static func lastStart(_ s: String) -> String.Index? {
        let body = stem(s)
        guard !body.isEmpty, s.rangeOfCharacter(from:quotes) == nil else { return nil }
        let stops = matches(#"[。！？!?\n]+|(?<!\.)\.(?=\s+|[\u3400-\u9fff])"#, in:s)
        for stop in stops.reversed() where !stem(String(s[stop.upperBound...])).isEmpty {
            if s[stop] == "." {
                let left = s[..<stop.lowerBound].lowercased()
                if left.range(of:#"(?:\b(?:dr|prof|mr|mrs|ms|vs|fig|no|etc)|\b[a-z]|(?:[a-z]\.)+[a-z])$"#,
                              options:.regularExpression) != nil { continue }
            }
            return stop.upperBound
        }
        return s.startIndex
    }

    private static func dropLast(_ draft: String) -> Outcome {
        guard !draft.isEmpty, let cut = lastStart(draft) else { return .uncertain }
        let first = trim(String(draft[..<cut]))
        return first.isEmpty ? .discard : .draft(first)
    }

    private static func explicit(_ command: String, base: String) -> Outcome {
        let parts = matches(#"(?:改成|换成|改为|替换为)"#, in:command)
        guard command.first == "把", parts.count == 1, let sep = parts.first else { return .uncertain }
        let old = trim(String(command[..<sep.lowerBound].dropFirst()))
        let new = trim(String(command[sep.upperBound...]))
        guard !old.isEmpty, !new.isEmpty, !base.isEmpty,
              new.rangeOfCharacter(from:.init(charactersIn:"，；。！？\n")) == nil,
              base.rangeOfCharacter(from:quotes) == nil else { return .uncertain }
        let hits = matches(NSRegularExpression.escapedPattern(for:old), in:base)
        guard hits.count == 1, let hit = hits.first else { return .uncertain }
        let before = base[..<hit.lowerBound], after = base[hit.upperBound...]
        // Avoid partial matches such as 5 in 0.05, or NLO inside NNLO.
        func word(_ c: Character?) -> Bool { c.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") } ?? false }
        if (word(old.first) && word(before.last)) || (word(old.last) && word(after.first)) ||
           (old.first?.isNumber == true && before.last == ".") ||
           (old.last?.isNumber == true && after.first == "." && after.dropFirst().first?.isNumber == true) {
            return .uncertain
        }
        return .draft(base.replacingCharacters(in:hit, with:new))
    }

    // A repair is allowed only for a unique slot of a compatible type in the
    // last sentence. Keep the surrounding subject, predicate and punctuation.
    private static func repair(_ base: String, with correction: String) -> Outcome {
        guard let start = lastStart(base) else { return .uncertain }
        let sentence = String(base[start...])
        let amount = #"(?:[0-9]+(?:\.[0-9]+)?|[零〇一二两三四五六七八九十百千]+)"#
        let patterns = [
            #"(?:周|星期|礼拜)[一二三四五六日天]"#,
            #"(?:大后天|后天|明天|今天|昨天|前天)"#,
            #"(?:上午|下午|早上|晚上|中午|傍晚)"#,
            amount + #"点[半整]?(?![零〇一二两三四五六七八九十百千])"#,
            #"[0-9]{1,2}:[0-9]{2}"#,
            #"(?<![A-Za-z0-9_])[A-Z][A-Z0-9]{1,15}(?![A-Za-z0-9_])"#
        ]
        for pattern in patterns {
            guard let token = matches(pattern,in:correction).first, token.lowerBound == correction.startIndex else { continue }
            let candidates = matches(pattern,in:sentence)
            guard candidates.count == 1, let old = candidates.first else { return .uncertain }
            let head = String(sentence[..<old.lowerBound])
            let tail = String(sentence[old.upperBound...])
            let other = String(correction[token.upperBound...])
            if !trim(other).isEmpty && !stem(tail).isEmpty && !stem(tail).hasPrefix(trim(other)) { return .uncertain }
            let candidate = stem(tail).isEmpty ? correction : String(correction[token])
            let updated = String(base[..<start]) + head + candidate + tail
            return .draft(updated.last.map({ "。！？.!?".contains($0) }) == true ? updated : updated+"。")
        }
        return .uncertain
    }

    // A following clause can make the local slot replacement ambiguous.
    // Promote the reviewed edit only if we can reproduce the exact result
    // locally, keeping every character of the rest of the sentence.
    static func confirmsRepair(_ original:String, proposal:String) -> Bool {
        guard original.utf8.count <= 1024, original != proposal,
              original.rangeOfCharacter(from:quotes) == nil,
              let marker=original.range(of:"不对"), !original.hasSuffix("？"),
              !original.hasSuffix("?") else { return false }
        let rest=original[marker.upperBound...]
        guard !rest.contains("不对") else { return false }
        for boundary in rest.indices.filter({ "，,；;".contains(rest[$0]) }).prefix(4) {
            let suffix=original[boundary...]
            guard proposal.hasSuffix(suffix),suffix.count>1 else { continue }
            let prefix=String(original[..<boundary])
            guard case .draft(let fixed)=parse(prefix,previous:""),
                  fixed != prefix, fixed.last=="。", fixed.dropLast() != prefix[...],
                  String(fixed.dropLast())+suffix == proposal else {continue}
            return true
        }
        return false
    }

    static func parse(_ speech:String, previous:String) -> Outcome {
        let raw = trim(speech)
        let command = stem(raw)
        let original = join(previous,raw)
        guard !command.isEmpty, raw.rangeOfCharacter(from:quotes) == nil,
              !raw.hasSuffix("?"), !raw.hasSuffix("？"), !command.hasSuffix("吗"),
              !command.hasSuffix("么") else { return .draft(original) }
        switch command.lowercased() {
        case "撤销", "撤销上次修改", "undo": return .undo
        case "恢复", "重做", "redo": return .redo
        case "清空草稿", "全部不要了": return .discard
        case "撤销上一句", "刚才那句不要了", "删除上一句": return dropLast(previous)
        case "啊不对", "啊，不对", "啊,不对":
            return previous.isEmpty ? .draft(original) : dropLast(previous)
        default: break
        }
        // ASR often omits commas. Only an interjection or an explicit boundary
        // permits a trailing deletion. A predicate ending in 不对 is untouched.
        func reported(_ prior: String) -> Bool {
            ["说", "说了", "写", "例如", "不要", "别", "讨论", "输入", "命令", "叫做"].contains(where:prior.hasSuffix)
        }
        if let marker = matches(#"(?:[，,。；;！!\n]\s*|\s+)(?:撤销上一句|刚才那句不要了|删除上一句|啊[，,]?\s*不对)$|啊[，,]?\s*不对$"#, in:command).last {
            let prior = trim(String(command[..<marker.lowerBound]))
            guard !reported(prior) else { return .draft(original) }
            return dropLast(join(previous,prior))
        }
        let markers = matches(#"(?:^|[，,。；;！!\n]\s*|\s+)(?:啊[，,]?\s*)?不对(?:[，,。；;]\s*|\s+|(?=改成|换成|应该是|是))|啊[，,]?\s*不对[，,。；;]?\s*"#,in:raw)
        if !markers.isEmpty {
            guard markers.count == 1, let mark = markers.first else { return .uncertain }
            let prior = trim(String(raw[..<mark.lowerBound]))
            if reported(prior) { return .draft(original) }
            let base = join(previous,prior)
            let tail = stem(String(raw[mark.upperBound...]))
            if tail.isEmpty { return .uncertain }
            if tail.hasPrefix("把") { return explicit(tail,base:base) }
            let corrected = tail.replacingOccurrences(of:#"^(?:应该是|改成|换成|改为|我是说|是)\s*"#,
                with:"", options:.regularExpression)
            return repair(base,with:corrected)
        }
        if let inline = matches(#"[，,。；;]\s*(?=把.+?(?:改成|换成|改为|替换为))"#,in:command).first {
            let prior = trim(String(command[..<inline.lowerBound]))
            guard !reported(prior) else { return .draft(original) }
            let base = join(previous,prior)
            let action = String(command[inline.upperBound...])
            if case .draft(let result) = explicit(action,base:base) {
                return .draft(result + (raw.last.map { "。！.!".contains($0) ? String($0) : "" } ?? ""))
            }
            return .uncertain
        }
        if command.hasPrefix("把"), command.range(of:"改成|换成|改为|替换为",options:.regularExpression) != nil {
            return explicit(command,base:previous)
        }
        return .draft(original)
    }
}
