import Foundation

// Called only on a verified, current pinyin response. No vocabulary loading,
// transliteration, network access or state retained between compositions.
enum PinyinRanking {
    // This path receives only whole Chinese readings after an explicit opt-in.
    // An addition, removal, or move of negation or a quantity is never automatic.
    static func abbreviations(raw:String, local:String, suggestions:[String], protected:Bool)->[String] {
        guard !protected, (3...24).contains(local.utf16.count),
              CorrectionModel.safe(local),PinyinForecast.matchesAbbreviation(raw,local) else{return []}
        let prior=anchors(local)
        var accepted=[String]()
        for item in suggestions.prefix(3) {
            guard (3...24).contains(item.utf16.count),CorrectionModel.safe(item),
                  anchors(item)==prior,!accepted.contains(item),
                  PinyinForecast.matchesAbbreviation(raw,item) else{continue}
            accepted.append(item)
        }
        return accepted
    }


    static func rank(raw:String, local:[String], suggestions:[String], keywords:[String],
                     protected:Bool, automatic:Bool, corroborated:String?=nil) -> [String] {
        guard !raw.isEmpty, raw.utf8.count <= 512, !suggestions.isEmpty else { return [] }
        let first = local.first ?? ""
        let anchors = Anchors(raw:raw, first:first, keywords:keywords)
        var choices = [String]()
        for item in suggestions.prefix(3) {
            guard let value = anchors.formatted(item), !choices.contains(value) else { continue }
            choices.append(value)
        }
        guard let proposed=choices.first,!first.isEmpty,proposed != first else{return choices}
        // A cloud answer may resolve a mistaken Latin boundary only when
        // its character readings account for every lower-case key. Keep
        // user casing, custom literals and deliberately typed spaces.
        if !automatic {return choices}
        if choices.count>1, !protected, raw.utf8.count<=32, proposed.allSatisfy(isHan),
           first.allSatisfy(isHan), !local.contains(proposed),
           let sound=PinyinForecast.spelling(proposed[...]), sound != raw,
           !PinyinForecast.matchesAbbreviation(raw,proposed),
           let i=choices.indices.dropFirst().first(where:{
               let x=choices[$0]
               return local.contains(x) && preservesMeaning(first,x) && PinyinForecast.spelling(x[...])==raw
           }) {
            // Back off only on conflicting phonetics. A verified typo
            // correction explicitly backed by the decoder keeps priority.
            if corroborated != proposed && TypoHistory.slip(typed:raw,intended:sound)==nil {
                choices.insert(choices.remove(at:i),at:0)
            }
        }
        let best=choices[0]
        if best==first {return choices}

        // An explicit conversion can override a short dictionary reading.
        // While typing, leave personal choices, short words and initials stable.
        let short = raw.utf8.count < 8 || first.count <= 2
        let initials = first.allSatisfy(isHan) && raw.utf8.count * 2 <= first.count * 3
        let oldCount = first.filter(isHan).count, newCount = best.filter(isHan).count
        let lengthChange = oldCount > 0 && abs(newCount-oldCount) > max(1,oldCount/4)
        // Preserve any existing negation sequence in full pinyin.
        // Explicitly typed numeric tokens were checked in Anchors.formatted.
        let previous = ordinaryNegatives(first)
        let changesMeaning = !previous.isEmpty && previous != ordinaryNegatives(best)
        // If the only change is inserting or dropping part of an otherwise
        // complete reading, keep it as an alternative to the literal text.
        let edits = oldCount > 0 && (best.count > first.count ? includes(best, first)
            : (best.count < first.count && includes(first, best)))
        if initials || lengthChange || changesMeaning || edits ||
            (best != corroborated && (protected || short ||
                PinyinForecast.protectsTerm(raw:raw,local:first,alternative:best))) {
            choices.removeAll { $0 == first }
            choices.insert(first,at:0)
        }
        return choices
    }

    // Prefix completions only. Full answers, user actions, repairs and
    // learned conversions follow their existing policies. Retain the
    // rejected proposal as an explicit alternative, with its GPT marker.
    static func forecastOrder(_ ranked:[String], raw:String, local:[String],
                              context:String, blended:Bool) -> [String] {
        guard let head=local.first,let incoming=ranked.first,head != incoming else{return ranked}
        guard blended || PinyinForecast.spelling(head[...])==raw else {return ranked}
        if SentenceDecoder.supportsForecast(head,incoming,left:SentenceDecoder.boundary(context)) {
            return ranked
        }
        return [head]+ranked.filter{$0 != head}
    }

    private static func includes(_ text:String, _ subsequence:String) -> Bool {
        var tail = subsequence[...]
        for c in text where tail.first == c { tail = tail.dropFirst() }
        return tail.isEmpty
    }

    // Keep the position and identity of negations and numerals. A final 别
    // in 辨别 or 特别 is lexical, unlike the standalone imperative 别. Guard
    // common noun boundaries too (小区 / 别停车, 知识 / 别忘了).
    private static func lexicalBie(_ previous:Character,_ earlier:Character)->Bool {
        if "辨特鉴甄判区识差类级性个分离告辞派组国职".contains(previous) {
            let boundary=(previous=="区" && "地小市园社景校新街郊城禁".contains(earlier)) ||
                (previous=="识" && "知常意认见".contains(earlier)) ||
                (previous=="分" && "部充百十几得区成".contains(earlier))
            return !boundary
        }
        return false
    }

    static func ordinaryNegatives(_ text:String)->String {
        let protected="不没无勿别未非否"
        if !text.contains("别") {return text.filter(protected.contains)}
        var result="",previous:Character=" ",earlier:Character=" "
        for c in text {
            if protected.contains(c) && !(c=="别" && lexicalBie(previous,earlier)) {
                result.append(c)
            }
            earlier=previous
            previous=c
        }
        return result
    }

    private static func anchors(_ text:String)->[Int] {
        var result=[Int]()
        var previous:Character=" ", earlier:Character=" "
        for (i,c) in text.enumerated() {
            defer {earlier=previous;previous=c}
            if c=="别" {
                if lexicalBie(previous,earlier) {continue}
            } else if !"不没无勿未非否莫甭零〇一二两三四五六七八九十百千万亿".contains(c) && !c.unicodeScalars.allSatisfy({$0.properties.numericType == .decimal}) {
                continue
            }
            result.append(i*65536+Int(c.utf16.first!))
        }
        return result
    }

    static func preservesMeaning(_ original:String,_ proposed:String)->Bool {
        original == proposed || anchors(original)==anchors(proposed)
    }


    private static func isHan(_ c:Character) -> Bool {
        guard let u = c.unicodeScalars.first?.value else { return false }
        return (0x3400...0x9fff).contains(u) || (0x20000...0x323af).contains(u)
    }
    private static func letter(_ c:Character) -> Bool { c.isASCII && c.isLetter }
    private static func digit(_ c:Character) -> Bool { c.isASCII && c.isNumber }
    private static func literal(_ c:Character) -> Bool {
        letter(c) || digit(c) || "_-.+#/".contains(c)
    }

    // A leading sign, decimal point, exponent and grouped digits belong to a
    // numeric value. Comparing just the concatenated digits would conflate
    // "0.12" and "01.2", or "3.1" and "31".
    private static func numbers(_ text:String) -> [String] {
        let chars = Array(text)
        var values = [String]()
        var i = 0
        while i < chars.count {
            guard digit(chars[i]) else { i += 1; continue }
            var start = i
            if i > 0 && "+-−±.".contains(chars[i-1]) { start -= 1 }
            repeat { i += 1 } while i < chars.count && digit(chars[i])
            while i+1 < chars.count && ".,:/".contains(chars[i]) && digit(chars[i+1]) {
                i += 1
                repeat { i += 1 } while i < chars.count && digit(chars[i])
            }
            if i < chars.count && "eE".contains(chars[i]) {
                var j = i+1
                if j < chars.count && "+-−".contains(chars[j]) { j += 1 }
                if j < chars.count && digit(chars[j]) {
                    i = j
                    repeat { i += 1 } while i < chars.count && digit(chars[i])
                }
            }
            if i < chars.count && "%‰".contains(chars[i]) { i += 1 }
            values.append(String(chars[start..<i]))
        }
        return values
    }

    private struct Anchors {
        let raw:String
        let compact:String
        let quantities:[String]
        let words:[String]
        let mayResolveLatin:Bool
        let keywords:[String]

        init(raw:String, first:String, keywords:[String]) {
            self.raw = raw
            compact = raw.filter { $0 != " " }
            quantities = raw.contains(where:digit) ? numbers(raw) : []
            self.keywords = keywords
            // The local segmenter already knows where "computeruse" splits.
            // Do not interpret an all-Latin *fallback* for unknown pinyin as
            // a mandatory identifier.
            let literal = first.contains(where:isHan) || first.contains(" ") || first.contains(where: { $0.isUppercase })
            let runs = literal ? Self.latinRuns(in:first).map(String.init) : []
            words = runs
            mayResolveLatin = runs.count==1 && raw.utf8.count>=10 &&
                first.first.map(isHan)==true && first.last.map(isHan)==true &&
                raw.utf8.allSatisfy({(97...122).contains($0)}) &&
                !runs[0].contains(" ") && !keywords.contains(where:{$0.caseInsensitiveCompare(runs[0]) == .orderedSame})
        }

        // Adjacent English words are one literal. The local segmenter's
        // word boundaries survive a model that joins or splits that literal.
        private static func latinRuns(in text:String) -> [Substring] {
            var ranges = [Substring]()
            for part in text.split(whereSeparator:{ !literal($0) }) where part.contains(where:letter) {
                if let previous = ranges.last,
                   text[previous.endIndex..<part.startIndex].allSatisfy({ $0 == " " }) {
                    ranges[ranges.count-1] = text[previous.startIndex..<part.endIndex]
                } else { ranges.append(part) }
            }
            return ranges
        }

        func formatted(_ suggestion:String) -> String? {
            guard !suggestion.isEmpty, suggestion.utf8.count <= 4096,
                  !suggestion.unicodeScalars.contains(where:{
                    switch $0.properties.generalCategory {
                    case .control, .format, .lineSeparator, .paragraphSeparator: return true
                    default: return false
                    }
                  }) else { return nil }
            var body = suggestion.trimmingCharacters(in:.whitespaces)
            let punctuation = "。！？!?，,；;：:…."
            while let c = body.last, c.isWhitespace || (punctuation.contains(c) && raw.last != c) {
                body.removeLast()
            }
            guard !body.isEmpty else { return nil }
            if !quantities.isEmpty || body.contains(where:digit) {
                guard numbers(body) == quantities else { return nil }
            }
            let mixed = body.contains(where:letter)
            if !mixed {
                guard !raw.contains(where:{ $0.isUppercase }) else{return nil}
                if !words.isEmpty {
                    // This is an embedded Latin fragment guessed by the
                    // segmenter. An isolated literal or keyword stays literal.
                    guard mayResolveLatin,body.utf8.count>=12,
                          PinyinForecast.spelling(body[...])==raw else{return nil}
                }
                return body
            }
            let spans = Self.latinRuns(in:body)
            guard words.isEmpty || spans.count == words.count else { return nil }

            // Match the actual Latin runs in order, restoring explicit casing.
            // This also rejects newly invented text and dropped acronyms.
            var tail = compact[...]
            var restored = [String]()
            for (index,part) in spans.enumerated() {
                let token = part.filter { $0 != " " }
                let hint = words.isEmpty ? nil : words[index]
                if let hint, hint.filter({ $0 != " " }).lowercased() != token.lowercased() { return nil }
                let exact = tail.range(of:hint?.filter { $0 != " " } ?? token)
                guard let match = exact ?? tail.range(of:token,options:.caseInsensitive),
                      !tail[..<match.lowerBound].contains(where:{ $0.isUppercase }) else { return nil }
                let typed = String(tail[match])
                let preferred = hint ?? keywords.first { $0.caseInsensitiveCompare(token) == .orderedSame }
                if typed.contains(where:{ $0.isUppercase }) {
                    // Never change typed casing to match the vocabulary.
                    if let hint, hint.filter({ $0 != " " }) == typed { restored.append(hint) }
                    else { restored.append(typed) }
                } else { restored.append(preferred ?? String(part)) }
                tail = tail[match.upperBound...]
            }
            guard !tail.contains(where:{ $0.isUppercase }) else { return nil }

            var output = ""
            var cursor = body.startIndex
            for (span,value) in zip(spans,restored) {
                output += body[cursor..<span.startIndex]
                if let last = output.last, isHan(last) { output.append(" ") }
                output += value
                cursor = span.endIndex
                if cursor < body.endIndex, isHan(body[cursor]) { output.append(" ") }
            }
            output += body[cursor...]
            return output
        }
    }
}
