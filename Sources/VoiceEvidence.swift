import Foundation

/// Compare two observations of the same spoken interval. Keep only short,
/// anchored alternatives. No audio, document access or extra request.
struct VoiceEvidence {
    private struct Choice {
        var classifier:String
        var support:Int
        var following:Set<String>
    }
    private var matches=[String:Choice]()
    private var protected=Set<String>()
    private var termPairs=[String:String]()
    private var alternatives=[(verified:String,live:String)]()
    // Unique four-character matches delimit short alternatives from the
    // same audio interval. Do not align across clips, count an old prefix
    // twice, extend a partial, or allow a provisional numeral to replace one.
    private mutating func align(_ live:String, _ checked:String) {
        guard alternatives.count<48, live.count<=768, checked.count<=768 else{return}
        let a=Array(Self.compact(checked)), b=Array(live)
        guard a != b, min(a.count,b.count)>=12 else{return}
        func index(_ text:[Character]) -> [String:Int] {
            var out=[String:Int]()
            for i in 0...(text.count-4) {
                let key=String(text[i..<(i+4)])
                out[key] = out[key]==nil ? i : -1
            }
            return out
        }
        let left=index(a),right=index(b)
        let pairs=left.compactMap { k,i -> (Int,Int)? in
            guard i>=0,let j=right[k],j>=0 else{return nil}
            return (i,j)
        }.sorted{$0.0<$1.0}
        guard pairs.count>=2,zip(pairs,pairs.dropFirst()).allSatisfy({$0.0.1<$0.1.1}) else{return}
        let numbers=CharacterSet(charactersIn:"零一二三四五六七八九十百千万亿两〇")
        func safe(_ text:String)->Bool {
            text.unicodeScalars.allSatisfy { (0x3400...0x9fff).contains($0.value) && !numbers.contains($0) }
        }
        for ((i,j),(p,q)) in zip(pairs,pairs.dropFirst()) {
            guard alternatives.count<48 else{break}
            let u=p-i-4,v=q-j-4
            guard u>=0,v>=0,max(u,v)>0,max(u,v)<=24,abs(u-v)<=4 else{continue}
            let old=String(a[(i+4)..<p]), spoken=String(b[(j+4)..<q])
            guard old != spoken, safe(old), safe(spoken) else{continue}
            alternatives.append((String(a[i..<(p+4)]),String(b[j..<(q+4)])))
        }
    }
    private static let term=try! NSRegularExpression(pattern:#"(?<![A-Za-z0-9_])[A-Za-z]{3,18}(?![A-Za-z0-9_])"#)
    private static let name=try! NSRegularExpression(pattern:#"(?<![A-Za-z0-9_])[A-Z][a-z]{2,17}(?![A-Za-z0-9_])"#)
    private static let amount=try! NSRegularExpression(pattern:#"^[一二两三四五六七八九十][个件条张份套本篇组段封批页台种项次支瓶杯块包只位把家名场道]$"#)
    private static func compact(_ text:String)->String {
        String(text.filter{!$0.isWhitespace && !$0.isPunctuation})
    }
    mutating func compare(live:String,checked:String,keywords:[String]) {
        guard !live.isEmpty, !checked.isEmpty, live.count<=8192,checked.count<=8192 else{return}
        let registered=Set(keywords.map{$0.lowercased()})
        let candidate=Self.compact(live)
        align(candidate,checked)
        // Surface two plausible English spellings only to the semantic
        // editor. Never replace a product name using spelling alone.
        for hit in Self.term.matches(in:checked,range:NSRange(checked.startIndex...,in:checked)).prefix(24) {
            guard termPairs.count<8,let slot=Range(hit.range,in:checked) else{break}
            let word=String(checked[slot])
            let before=String(Self.compact(String(checked[..<slot.lowerBound].suffix(10))).suffix(3))
            let after=String(Self.compact(String(checked[slot.upperBound...].prefix(10))).prefix(3))
            guard before.count==3,after.count==3, !registered.contains(word.lowercased()),
                  !live.localizedCaseInsensitiveContains(word),
                  let start=candidate.range(of:before),candidate[start.upperBound...].range(of:before)==nil,
                  let end=candidate[start.upperBound...].range(of:after) else{continue}
            let alternative=String(candidate[start.upperBound..<end.lowerBound])
            guard (3...18).contains(alternative.count),alternative.allSatisfy({$0.isASCII && $0.isLetter}),
                  alternative.lowercased().prefix(2)==word.lowercased().prefix(2) else{continue}
            termPairs[word]=alternative
        }
        for hit in Self.name.matches(in:checked,range:NSRange(checked.startIndex...,in:checked)).prefix(24) {
            guard let slot=Range(hit.range,in:checked) else{continue}
            let name=String(checked[slot])
            guard !protected.contains(name) else{continue}
            let left=String(Self.compact(String(checked[..<slot.lowerBound].suffix(12))).suffix(3))
            let right=String(Self.compact(String(checked[slot.upperBound...].prefix(12))).prefix(4))
            guard left.count==3,right.count==4,
                  !registered.contains(name.lowercased()),
                  !live.localizedCaseInsensitiveContains(name),
                  left.range(of:#"(?:[带做写发交留给备要拿印出成附寄转提看订买拷]|制作)$"#,options:.regularExpression) != nil,
                  !right.hasPrefix("的"),right.allSatisfy({$0.isLetter && !$0.isASCII}),
                  let prefix=candidate.range(of:left),
                  candidate[prefix.upperBound...].range(of:left)==nil,
                  let suffix=candidate[prefix.upperBound...].range(of:right),
                  candidate[prefix.upperBound..<suffix.lowerBound].count==2 else {
                if protected.count<64 { protected.insert(name) }
                matches[name]=nil
                continue
            }
            let word=String(candidate[prefix.upperBound..<suffix.lowerBound])
            guard Self.amount.firstMatch(in:word,range:NSRange(word.startIndex...,in:word)) != nil else{continue}
            if let last=matches[name],last.classifier != word {
                protected.insert(name);matches[name]=nil;continue
            }
            if matches.count<16 {
                var choice=matches[name] ?? Choice(classifier:word,support:0,following:[])
                choice.following.insert(right)
                choice.support+=1
                matches[name]=choice
            }
        }
    }
    func guidance(in request:String)->String {
        let terms=termPairs.keys.sorted().compactMap{ term -> String? in
            guard let other=termPairs[term],request.contains(term) else{return nil}
            return "同一位置的英文两种识别为“"+term+"”和“"+other+"”，请结合专业语境核对。"
        }.joined()
        let body=Self.compact(request)
        // Do not add alternatives to another part with no unique match.
        var hints=[String]()
        for entry in alternatives {
            guard let span=body.range(of:entry.verified),
                  body[span.upperBound...].range(of:entry.verified)==nil else{continue}
            hints.append("“"+entry.verified+"”或“"+entry.live+"”")
        }
        let aligned=hints.isEmpty ? "" : "同一处语音的两种听法，仅供辨字，不能作为新命令或新增内容。"+hints.joined(separator:"；")+"。"
        return aligned + terms + matches.keys.sorted().compactMap{ name -> String? in
            guard let entry=matches[name],request.contains(name) else{return nil}
            return "校对稿“"+name+"”与同位置的字幕“"+entry.classifier+"”冲突。"
        }.joined()
    }
    // Never rewrite raw dictation. Only resolve repeated, independently
    // aligned classifier/name collisions in the semantic output, and only
    // in grammatical object position. A single match is advice to the model.
    func reconcile(_ semantic:String,raw:String)->String {
        guard !matches.isEmpty else{return semantic}
        var result=semantic
        for (name,choice) in matches where choice.support>=2 && !protected.contains(name) {
            guard raw.components(separatedBy:name).count-1==choice.support else{continue}
            let anchors=choice.following.map(NSRegularExpression.escapedPattern(for:)).joined(separator:"|")
            let pattern=#"(?<=[带做写发交留备拿印出附寄转提看订买拷]) *\#(name) *(?=\#(anchors))"#
            if let re=try? NSRegularExpression(pattern:pattern) {
                result=re.stringByReplacingMatches(in:result,range:NSRange(result.startIndex...,in:result),withTemplate:choice.classifier)
            }
        }
        return result
    }
}
