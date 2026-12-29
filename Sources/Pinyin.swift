import Foundation

struct PinyinCandidate: Equatable {
    let text: String
    /// Number of ASCII characters to remove from the original composition, including separators.
    let consumed: Int
}

final class PinyinEngine {
    private static let primary = PinyinTable("Pinyin")
    private static let tables = [primary, PinyinTable("Words")].compactMap { $0 }
    private static let initials = PinyinTable("Initials")
    private static let custom = PinyinTable("Shortcuts")
    private static let commonStarts: [String:String] = [
        "b":"不吧把比本", "p":"平跑怕配拼", "m":"没吗们明每", "f":"发分放非方",
        "d":"的对都大到", "t":"他她天太同", "n":"你那能年内", "l":"了来里两老",
        "g":"个给过跟该", "k":"可开看快空", "h":"好和还会后", "j":"就将家及见",
        "q":"去请前起全", "x":"想下新小先", "z":"在这最做再", "c":"才从次出此",
        "s":"是上所说三", "r":"人日让如然", "y":"有要一也用", "w":"我为问无完",
        "zh":"这中只真知", "ch":"出成常长吃", "sh":"是上说时什"
    ]
    private static let abbreviations: [String: [String]] = [
        "nh":["你好"], "nhm":["你好吗"], "nhsj":["你好世界"],
        "zgr":["中国人"], "zg":["中国"], "bj":["北京"], "sh":["上海"],
        "srf":["输入法"], "pysrf":["拼音输入法"], "yysrf":["语音输入法"],
        "yysb":["语音识别"], "py":["拼音"], "yw":["英文"], "zw":["中文"],
        "zyw":["中英文"], "yy":["语音"], "xx":["谢谢"],
        "gj":["感觉"], "wsm":["为什么"], "zmy":["怎么样"], "zmb":["怎么办"],
        "jtw":["今天我"], "qbw":["请帮我"], "ky":["可以"], "my":["没有"],
        "wl":["物理","网络"], "gnwl":["高能物理"], "lzlx":["量子力学"],
        "lzcl":["量子场论"],  "jsj":["计算机"], "rgzn":["人工智能"]
    ]

    // Intentional phrase shortcuts carry stronger evidence than a general
    // first-letter dictionary match in the vicinity of code.
    static func conversational(_ key:String,_ word:String)->Bool {
        abbreviations[key]?.first==word || custom?.top(key,limit:2).contains(word)==true
    }
    static func pinned(_ key:String) -> Bool {abbreviations[key] != nil}

    init() {
        _ = Self.tables
        _ = Self.initials
        _ = Self.custom
    }

    private struct Path {
        let text: String
        let cost: Double
        // A spelling has at most 96 letters. Fit role and boundary in one word.
        var lastStart: Int16 = -1
        var role: LocalLanguage.Role = .other
    }

    private func bestMatches(_ key: ArraySlice<UInt8>, _ cuts: Set<Int>,
                             _ limit: Int, total: Int) -> (Bool, [Lexeme]) {
        var matches: [Lexeme] = []
        var prefix = false
        for table in Self.tables {
            if table.lookup(key, cuts:cuts,limit:limit,into:&matches) { prefix = true }
        }
        // Only reweight standalone particles within a multi-token composition.
        // A single typed syllable and dictionary words retain their original order.
        // The only applicable syllables end in a, e, i or o. All other
        // matches can skip the per-character pass (including long lists).
        if key.count <= 3 && key.count < total, let last = key.last,
           last == 97 || last == 101 || last == 105 || last == 111 {
            for i in matches.indices {
                let word = matches[i]
                switch word.text {
                case "吧", "嘛", "吗", "呢", "呀", "啦", "啊", "呗", "哇":
                    if key.endIndex < total {
                        matches[i] = Lexeme(text: word.text, weight: max(1, word.weight / 8))
                    }
                case "过":
                    if key.startIndex > 0 {
                        matches[i] = Lexeme(text: word.text, weight: word.weight * 2)
                    }
                default: break
                }
            }
        }
        if matches.count>1 {matches.sort { $0.weight > $1.weight }}
        return (prefix, matches)
    }

    // This lookahead is only for an ambiguous high-frequency word. It is
    // intentionally not cached with prefixes: the right context can change.
    private func hasObject(in letters:[UInt8], at start:Int, cuts:Set<Int>) -> Bool {
        for end in (start+1)...min(letters.count,start+12) {
            let (more, words) = bestMatches(letters[start..<end],cuts,3,total:letters.count)
            if !more { break }
            if words.contains(where:{ $0.text.utf8.count > 3 && LocalLanguage.role($0.text) == .entity }) {
                return true
            }
        }
        return false
    }

    // For a spoken reduplication AAB, the dictionary may contain both
    // AA and AB, but not AAB. Reuse the shared syllable instead of joining
    // an unrelated high-frequency homophone to AB. Require both dictionary
    // readings and a result complement, so ordinary repetitions are untouched.
    private func reduplication(_ word:Lexeme, in letters:[UInt8], start:Int, end:Int,
                               cuts:Set<Int>) -> (Int,Lexeme)? {
        guard start>0, end-start>=2, word.text.utf8.count==6, let last=word.text.utf16.last else{return nil}
        // Both syllables here are guaranteed BMP Hanzi by the word packer.
        switch last {
        case 0x597d,0x5b8c,0x5b9a,0x6e05,0x9f50,0x5f00,0x76f4,0x5e73,0x7a33,0x51c6,0x7d27,0x5bf9,0x6b63:break
        default:return nil
        }
        guard let root=word.text.first,let suffix=word.text.last else{return nil}
        for length in 1...min(6,start,end-start-1) {
            let begin = start - length, split = start + length
            guard letters[begin..<start].elementsEqual(letters[start..<split]) else { continue }
            let twice = String(repeating:String(root),count:2)
            var pair:[Lexeme] = []
            for table in Self.tables {
                table.lookup(letters[begin..<split],cuts:cuts.union([start]),limit:6,into:&pair)
            }
            guard let repeated = pair.first(where: { $0.text == twice }) else { continue }
            // The repeated spelling could be a prefix of a longer syllable.
            // The second edge must also be valid at this exact boundary.
            var joined:[Lexeme] = []
            for table in Self.tables {
                table.lookup(letters[start..<end],cuts:cuts.union([split]),limit:6,into:&joined)
            }
            guard joined.contains(where: { $0.text == word.text }) else { continue }
            // Do not let a constructed reading compete at the full strength
            // of a word actually recorded in the dictionary.
            let weight = max(1,min(word.weight,repeated.weight) / 4)
            return (begin,Lexeme(text:twice + String(suffix),weight:weight))
        }
        return nil
    }

    // Only try one edit of a short, unrecognised spelling. Never modify the raw buffer.
    private func corrections(_ key: [UInt8]) -> [Lexeme] {
        guard (4...18).contains(key.count) else { return [] }
        var results: [String: Int] = [:]
        for table in Self.tables {
            if table.collectEdits(key,&results) {continue}
            var edit = key
            edit.reserveCapacity(key.count + 1)
            var rows = 0..<0
            for i in 0...key.count {
                if i >= 2 {
                    rows = table.editPrefix(key,length:i,previous:rows)
                    if rows.isEmpty { break }
                }
                // Every operation below leaves [0, i) untouched. Even the
                // transposition is indexed by its leftmost changed position.
                @inline(__always) func attempt(_ edited:[UInt8], _ bonus:Int) {
                    guard let hit = table.firstMatch(edited,unchanged:i,rows:rows),
                          hit.weight >= 20, hit.text.count >= 2 else { return }
                    results[hit.text] = max(results[hit.text] ?? 0, bonus * hit.weight)
                }
                if i < key.count {
                    if i+1 < key.count && key[i] != key[i+1] {
                        edit.swapAt(i,i+1)
                        attempt(edit,12)
                        edit.swapAt(i,i+1)
                    }
                    edit.remove(at:i)
                    attempt(edit,3)
                    edit.insert(key[i],at:i)
                    for c in (Self.neighbors[key[i]] ?? "").utf8 {
                        edit[i] = c
                        attempt(edit,2)
                    }
                    edit[i] = key[i]
                }
                edit.insert(0,at:i)
                for c in "aouienghrlv".utf8 {
                    edit[i] = c
                    attempt(edit,3)
                }
                edit.remove(at:i)
            }
        }
        return results.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(3).map { Lexeme(text: $0.key, weight: $0.value) }
    }

    // Match one misspelled word inside a longer sentence. Reuse exact paths to
    // either side, and cap the search so a long invalid buffer stays responsive.
    private func correctedSentences(_ letters: [UInt8], _ paths: [Path?]) -> [String] {
        let n = letters.count
        guard (4...48).contains(n) else { return [] }
        guard letters.contains(where:{$0==97 || $0==101 || $0==105 || $0==111 || $0==117 || $0==118}) else {return []}
        if paths[n] != nil { return corrections(letters).map(\.text) }
        var suffix = [Path?](repeating: nil, count: n + 1)
        suffix[n] = Path(text: "", cost: 0)
        // A correction consumes at least four letters. The suffix left
        // of position four cannot participate in any candidate. Iterate
        // the reachable endpoints in exactly the order of the old sweep.
        var ends=UInt64(1) << n
        // Only these finals occur in both packaged spelling tables.
        // A dangling initial can only belong to the edited span, so
        // no literal suffix can follow it.
        let c=letters[n-1]
        let left=(c==97 || c==101 || c==105 || c==111 || c==117 || c==118 ||
                  c==110 || c==103 || c==114 || c==109) ? 4:n
        for start in (left..<n).reversed() {
            var live=ends
            while live != 0 {
                let end=live.trailingZeroBitCount
                live &= live-1
                if end>start+40 {break}
                guard let rest=suffix[end] else{continue}
                let (prefix, words) = bestMatches(letters[start..<end], [], 1, total: n)
                if !prefix { break }
                if let word = words.first {
                    let cost = rest.cost + log(60_000_000 / Double(max(1, word.weight)))
                    if cost < (suffix[start]?.cost ?? .infinity) {
                        suffix[start] = Path(text: word.text + rest.text, cost: cost)
                        ends |= UInt64(1)<<start
                    }
                }
            }
        }
        var alternatives: [Path] = []
        // Enumerate matching start/end pairs directly by increasing
        // width and then by start. Keep the whole spelling first.
        var starts:UInt64=0
        for i in 0...n-4 where paths[i] != nil {starts |= UInt64(1)<<i}
        var remaining=10
        var width=n<=18 ? n:4
        while remaining>0 {
            var spans=starts & (ends>>width)
            while spans != 0 && remaining>0 {
                let start=spans.trailingZeroBitCount,end=start+width
                spans &= spans-1
                remaining-=1
                guard let left = paths[start], let right = suffix[end] else { continue }
                for corrected in corrections(Array(letters[start..<end])) {
                    let cost = left.cost + right.cost + log(60_000_000 / Double(max(1, corrected.weight)))
                    alternatives.append(Path(text: left.text + corrected.text + right.text, cost: cost))
                }
            }
            width = width==n ? 4 : width+1
            if width>=n || width>18 {break}
        }
        return alternatives.sorted { $0.cost < $1.cost }.prefix(3).map(\.text)
    }

    private func shortForms(_ key: String, using supplied: [String]? = nil) -> [String] {
        if let priority = Self.commonStarts[key] { return priority.map { String($0) } }
        guard key.utf8.count >= 2 else { return [] }
        var forms = Self.abbreviations[key] ?? []
        forms.append(contentsOf: supplied ?? Self.custom?.top(key,limit:5) ?? [])
        // The initials table stores at most eight letters. Longer
        // mixed abbreviations are still provided by the shortcuts table.
        guard key.utf8.count <= 8 else{return forms}
        var words: [Lexeme] = []
        Self.initials?.lookup(Array(key.utf8)[...], limit: 15, into: &words)
        forms.append(contentsOf: words.map(\.text))
        return forms
    }

    private static let neighbors: [UInt8: String] = {
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map { Array($0.utf8) }
        var result: [UInt8:String] = [:]
        for (r, row) in rows.enumerated() {
            for (i, key) in row.enumerated() {
                var near: [UInt8] = []
                for y in (r-1)...(r+1) where rows.indices.contains(y) {
                    for x in (i-1)...(i+1) where rows[y].indices.contains(x) && rows[y][x] != key {
                        near.append(rows[y][x])
                    }
                }
                result[key] = String(decoding: near, as: UTF8.self)
            }
        }
        result[110, default: ""] += "l"
        result[108, default: ""] += "n"
        return result
    }()

    static func isSingleSlip(_ typed:[UInt8],_ intended:[UInt8])->Bool {
        let n=typed.count,m=intended.count
        guard abs(n-m)<=1 else{return false}
        var i=0
        while i<min(n,m) && typed[i]==intended[i] {i+=1}
        if n<m {return typed[i...].elementsEqual(intended[(i+1)...])}
        if m<n {return typed[(i+1)...].elementsEqual(intended[i...])}
        guard i<n else{return false}
        if i+1<n && typed[i]==intended[i+1] && typed[i+1]==intended[i] {
            return typed[(i+2)...].elementsEqual(intended[(i+2)...])
        }
        return neighbors[typed[i]]?.utf8.contains(intended[i])==true &&
           typed[(i+1)...].elementsEqual(intended[(i+1)...])
    }

    // English dictionary matches such as "women" (wo men) must not
    // override a complete pinyin reading. No typo repair or initials here.
    func isFullPinyin(_ letters:[UInt8]) -> Bool {
        let n=letters.count
        guard n>0 else{return false}
        if n>=64 {return pinyinBoundaries(letters)[n]}
        // Use the same syllable trie as pinyinBoundaries. A set bit marks
        // a reachable boundary. No Boolean array is needed for short input.
        let links=Self.spellings
        guard !links.isEmpty else{return false}
        var queue:UInt64=1
        while queue != 0 {
            let start=queue.trailingZeroBitCount
            queue &= queue-1
            var state=0
            for pos in start..<min(n,start+6) {
                let x=Int(letters[pos])-97
                if UInt(bitPattern:x)>=26 {break}
                let step=links[state*26+x]
                if step==0 {break}
                if step & 0x8000 != 0 {
                    if pos+1==n {return true}
                    queue |= UInt64(1) &<< (pos+1)
                }
                state=Int(step&0x7fff)
            }
        }
        return false
    }

    private static let spellings = primary?.shortSpellingIndex() ?? []
    func pinyinBoundaries(_ letters:[UInt8]) -> [Bool] {
        var reachable = [Bool](repeating:false,count:letters.count+1)
        let links=Self.spellings
        guard !links.isEmpty else{return reachable}
        reachable[0] = true
        for start in letters.indices where reachable[start] {
            var state=0
            for pos in start..<min(start+6,letters.count) {
                let x=Int(letters[pos])-97
                if UInt(bitPattern:x)>=26 {break}
                let step=links[state*26+x]
                if step==0 {break}
                if step&0x8000 != 0 {reachable[pos+1]=true}
                state=Int(step&0x7fff)
            }
        }
        return reachable
    }

    private static let exactTables=tables + [initials,custom].compactMap{$0}
    /// Same per-table 384-entry ceiling as lookup. Never collect every
    /// homophone only to ask whether a single committed term is present.
    func isWord(_ text:String, for keys:String)->Bool {
        let code=keys.utf8.contains(39) ? keys.utf8.filter{$0 != 39} : Array(keys.utf8)
        guard !code.isEmpty && code.count<=41 else{return false}
        for table in Self.exactTables where table.hasTerm(code[...],text) {return true}
        return false
    }

    // A client may reuse matches while appending letters. Each entry describes
    // an interior substring of this composition, never a sentence-final token.
    final class PrefixCache {
        fileprivate var last = [UInt8]()
        let decoder=SentenceDecoder()
        // Expose the exact-path decision already made by the forward pass.
        fileprivate(set) var completeReading=false
        // Each start has one contiguous run of increasing end offsets.
        // The first non-prefix terminates that run. Grow only touched rows.
        fileprivate var matches: [[(Bool,[Lexeme])]] = []
        func reset() {
            completeReading=false
            decoder.reset()
            last = []
            matches.removeAll(keepingCapacity:false)
        }
        fileprivate func prepare(_ letters:[UInt8]) {
            if !letters.starts(with:last) {
                // Reuse only spans fully inside the unchanged interior.
                // The new last syllable must be ranked as sentence-final.
                var keep=0
                let bound=min(last.count,max(0,letters.count-1))
                while keep<bound && last[keep]==letters[keep] {keep+=1}
                if matches.count>keep {matches.removeLast(matches.count-keep)}
                for i in 0..<keep {
                    let excess=matches[i].count-(keep-i)
                    if excess>0 {matches[i].removeLast(excess)}
                }
            }
            while matches.count < letters.count { matches.append([]) }
            last = letters
        }
    }

    // Run the deeper dictionary lookup only on an explicit request.
    // Prefer complete words, then homophones at the longest usable first
    // syllable. A single-character choice always leaves the rest editable.
    func wordChoices(for raw:String) -> [PinyinCandidate] {
        let code=Array(raw.utf8.prefix(96))
        var letters=[UInt8](),offsets=[0],cuts=Set<Int>()
        for (i,ch) in code.enumerated() {
            if ch==39 {
                if !letters.isEmpty {cuts.insert(letters.count)}
                offsets[letters.count]=i+1
            } else if (97...122).contains(ch) {letters.append(ch);offsets.append(i+1)}
            else {break}
        }
        guard !letters.isEmpty else{return []}
        var groups=[(Int,[Lexeme])]()
        for end in 1...min(40,letters.count) {
            let (valid,items)=bestMatches(letters[0..<end],cuts,384,total:letters.count)
            if !valid {break}
            if !items.isEmpty {groups.append((end,items))}
        }
        var out=[PinyinCandidate](),seen=Set<String>()
        func add(_ w:Lexeme, at end:Int) {
            if out.count<256 && seen.insert(w.text).inserted {
                out.append(PinyinCandidate(text:w.text,consumed:offsets[end]))
            }
        }
        let last=groups.last(where:{$0.1.contains(where:{$0.text.utf8.count==3})})?.0 ?? 0
        // Keep the word and first syllable accessible on the same page.
        for (end,words) in groups.reversed() {
            if let word=words.first(where:{$0.text.utf8.count>3}) {add(word,at:end)}
            if out.count==2 {break}
        }
        if let first=groups.first(where:{$0.0==last}) {
            for w in first.1.prefix(8) where w.text.utf8.count==3 {add(w,at:last)}
        }
        for (end,words) in groups.reversed() {
            for word in words where word.text.utf8.count>3 {add(word,at:end)}
        }
        for (end,words) in groups.reversed() {
            for word in words where word.text.utf8.count==3 {add(word,at:end)}
        }
        return out
    }

    // Verified by the table generation checks. Without a vowel the only
    // literal spans are m, hm, ng. No multi-character correction can have
    // fewer than two vowels after the one edit. Keep genuine partial syllables.
    private func directInitials(_ raw:String) -> [PinyinCandidate]? {
        let n=raw.utf8.count
        guard (2...96).contains(n) else{return nil}
        for c in raw.utf8 {
            switch c {
            case 97,101,105,111,117,118:return nil
            case 97...122:break
            default:return nil
            }
        }
        if raw.utf8.first==109 || raw.hasPrefix("hm") || raw.hasPrefix("ng") {return nil}
        if n == 2 && (raw=="zh" || raw=="sh" || raw=="ch") {return nil}
        let letters=Array(raw.utf8)
        var first=[Lexeme]()
        Self.custom?.lookup(letters[...],limit:5,into:&first)
        var hits=[Lexeme]()
        if n<=8 {Self.initials?.lookup(letters[...],limit:15,into:&hits)}
        let preferred=Self.abbreviations[raw] ?? []
        if preferred.isEmpty && first.isEmpty {
            // The packaged Initials table has unique (key,text) rows.
            // Hand-ordered commonStarts above two letters do not exist.
            return hits.map{PinyinCandidate(text:$0.text,consumed:n)}
        }
        var result=[PinyinCandidate]()
        result.reserveCapacity(preferred.count+first.count+hits.count)
        func add(_ word:String) {
            if !result.contains(where:{$0.text==word}) {
                result.append(PinyinCandidate(text:word,consumed:n))
            }
        }
        for word in preferred.prefix(2) {add(word)}
        for word in first.prefix(2) {add(word.text)}
        for word in preferred.dropFirst(2) {add(word)}
        for word in first.dropFirst(2) {add(word.text)}
        for word in hits {add(word.text)}
        return result
    }

    // The same 26 single-letter pages occur in every editor. Generate the
    // immutable dictionary-only pages once. No user strings or choices enter
    // this table; personalization and context remain in Composition.
    private static let starts:[[PinyinCandidate]] = {
        let builder=PinyinEngine()
        return (97...122).map {builder.decode(String(UnicodeScalar($0)!),50,nil,0,0,false)}
    }()

    func candidates(for raw: String, limit: Int = 9, cache:PrefixCache? = nil, previous:UInt64=0, topics:UInt32=0, hasRepairs:Bool=false, validated:[UInt8]?=nil) -> [PinyinCandidate] {
        if limit==50, raw.utf8.count<=2, let c=raw.utf8.first, (97...122).contains(c) {
            if raw.utf8.count==1 {
                cache?.completeReading=Self.single[Int(c-97)]
                return Self.starts[Int(c-97)]
            }
            if let b=raw.utf8.last,(97...122).contains(b) {
                let page=self.page(c,b)
                if !page.0.isEmpty {
                    cache?.completeReading=page.1
                    return page.0
                }
            }
        }
        return decode(raw,limit,cache,previous,topics,hasRepairs,validated)
    }
    private struct Row {
        let key:Int
        let result:([PinyinCandidate],Bool)
    }
    // The cache indexes public dictionary pages only. A miss is resolved with
    // exactly the former two-letter parameters, not an editor's changing state.
    private final class LetterPages {
        let lock=NSLock()
        var rows=[Row?](repeating:nil,count:128)
    }
    private static let pairStorage=LetterPages()
    private func page(_ a:UInt8,_ b:UInt8)->([PinyinCandidate],Bool) {
        let both=(UInt32(1) << (a-97)) | (UInt32(1) << (b-97))
        guard both & 0x304111 != 0 else{return ([],false)}
        let key=Int(a-97)*26+Int(b-97)
        // The five common vowels should not evict one another on a shared
        // initial. Cache keys are determined solely by the public alphabet.
        let slot=(Int(a-97)*5 + (0x104111 & ((1 << Int(b-97))-1)).nonzeroBitCount) & 127
        let store=Self.pairStorage
        store.lock.lock()
        if let item=store.rows[slot], item.key==key {
            store.lock.unlock()
            return item.result
        }
        store.lock.unlock()
        let memo=PrefixCache()
        let p=decode(String(decoding:[a,b],as:UTF8.self),50,memo,0,0,false)
        let row=Row(key:key,result:(p.map{$0},memo.completeReading))
        store.lock.lock();store.rows[slot]=row;store.lock.unlock()
        return row.result
    }

    private static let single:[Bool]=(97...122).map{c in
        let b=[UInt8(c)]
        return tables.contains{$0.spelling(b[...]).exact}
    }
    private func decode(_ raw:String,_ limit:Int,_ cache:PrefixCache?,_ previous:UInt64,_ topics:UInt32,_ hasRepairs:Bool,_ validated:[UInt8]?=nil)->[PinyinCandidate] {
        guard limit > 0, !raw.isEmpty else { return [] }
        cache?.completeReading=false
        if limit==50,let initial=directInitials(raw) {return initial}
        var letters: [UInt8], endOffsets = [Int](), cuts = Set<Int>()
        let key:String
        if let validated {
            letters=validated;key=raw
        } else if raw.utf8.count<=96 && raw.utf8.allSatisfy({(97...122).contains($0)}) {
            // The byte index and the source index coincide on this hot path.
            letters=Array(raw.utf8)
            key=raw
        } else {
            letters=[]
            endOffsets=[0]
            let capacity=min(raw.utf8.count,96)
            letters.reserveCapacity(capacity)
            endOffsets.reserveCapacity(capacity+1)
            for (i,c) in raw.utf8.prefix(96).enumerated() {
                if c==39 {
                    if !letters.isEmpty {cuts.insert(letters.count)}
                    endOffsets[letters.count]=i+1
                } else if (97...122).contains(c) || (65...90).contains(c) {
                    letters.append(c|32)
                    endOffsets.append(i+1)
                } else {return []}
            }
            key=String(decoding:letters,as:UTF8.self)
        }
        let n=letters.count
        guard n>0 else{return []}
        let memo = cuts.isEmpty && limit == 50 ? cache : nil
        memo?.prepare(letters)
        var paths = [Path?](repeating: nil, count: n + 1)
        paths[0] = Path(text: "", cost: 0)
        var preserveResultVerb=false
        var prefixes: [(length: Int, choices: [Lexeme])] = []
        prefixes.reserveCapacity(5)
        // Reuse the forward pass's matches if we need alternate complete phrases.
        var edges = [(start: Int, end: Int, choices: [Lexeme])]()
        if limit > 1 { edges.reserveCapacity(n) }
        for start in 0..<n {
            guard let previous = paths[start] else { continue }
            for end in (start+1)...min(n, start+40) {
                let slot = end-start-1
                let (hasPrefix,choices):(Bool,[Lexeme])
                if let memo, slot < memo.matches[start].count {
                    (hasPrefix,choices) = memo.matches[start][slot]
                } else {
                    (hasPrefix,choices) = bestMatches(letters[start..<end], cuts, start == 0 ? limit : 3, total:n)
                    // The final spelling normally gives exactly the same result on the
                    // next keystroke. Never cache the few endings with particle reweighting.
                    let b=letters[end-1]
                    if end < n || slot>=3 || !(b==97 || b==101 || b==105 || b==111) {
                        memo?.matches[start].append((hasPrefix,choices))
                    }
                }
                if !hasPrefix { break }
                guard let original = choices.first else { continue }
                var first = start == 0 ? original : LocalLanguage.rank(original,in:choices,after:previous.role)
                // If a strong competing verb has an object already, require
                // right-side evidence too (e.g. 收到礼物 versus 受到影响).
                if end < n, original.weight >= 4_000, original.text != first.text,
                   LocalLanguage.role(first.text) == .action,
                   !hasObject(in:letters,at:end,cuts:cuts) { first = original }
                if start == 0 { prefixes.append((end, choices)) }
                let score = previous.cost + log(60_000_000 / Double(max(1, first.weight)))
                let priorCost = paths[end]?.cost ?? .infinity
                if score < priorCost {
                    // The hand-ordered syllable table assigns a 120000 prior to
                    // every first character. Only temper this when two isolated
                    // characters would displace a two-character dictionary word
                    // over the exact same span. Keep all alternatives unchanged.
                    // All mapped Hanzi are one three-byte UTF-8 scalar.
                    var comparison = score
                    if first.weight == 120_000, first.text.utf8.count == 3,
                       let competing = paths[end], previous.lastStart >= 0,
                       competing.lastStart == previous.lastStart,
                       let base = paths[Int(previous.lastStart)],
                       previous.text.utf8.count == base.text.utf8.count + 3,
                       competing.text.utf8.count == base.text.utf8.count + 6,
                       let observed = choices.dropFirst().first(where:{ $0.text == first.text }),
                       observed.weight < first.weight {
                        // Compare with the geometric mean of prior and corpus frequency.
                        comparison += 0.5 * log(Double(first.weight) / Double(max(1,observed.weight)))
                    }
                    if comparison < priorCost {
                        paths[end] = Path(text:previous.text + first.text,cost:score,lastStart:Int16(start),
                                          role:end < n ? LocalLanguage.role(first.text) : .other)
                    }
                }
                if limit > 1 { edges.append((start, end, choices)) }
                if let (begin,repeated) = reduplication(original,in:letters,start:start,end:end,cuts:cuts),
                   let left = paths[begin] {
                    let cost = left.cost + log(60_000_000 / Double(repeated.weight))
                    if cost < (paths[end]?.cost ?? .infinity) {
                        if end==n { preserveResultVerb=true }
                        paths[end] = Path(text:left.text + repeated.text,cost:cost)
                    }
                    if limit > 1 { edges.append((begin,end,[repeated])) }
                }
            }
        }

        var results = [PinyinCandidate](), seen = Set<String>()
        let reserve = min(n<=4 ? 32 : 18,limit)
        results.reserveCapacity(reserve)
        seen.reserveCapacity(reserve)
        func add(_ text: String, _ length: Int) {
            guard results.count < limit, length > 0, !text.isEmpty, seen.insert(text).inserted else { return }
            results.append(PinyinCandidate(text: text, consumed: endOffsets.isEmpty ? length : endOffsets[length]))
        }

        let direct = prefixes.last?.length == n ? prefixes.last!.choices : []
        if let priority = Self.commonStarts[key], cuts.isEmpty {
            for word in priority { add(String(word), n) }
        }
        var context=[String]()
        if n>=9, cuts.isEmpty, let best=paths[n], best.text.utf8.count>=12,
           direct.first?.text != best.text,
           !preserveResultVerb {
            context=(memo?.decoder ?? SentenceDecoder()).choices(letters,previous:previous,topics:topics)
            if let head=context.first {add(head,n)}
        }
        memo?.completeReading = paths[n] != nil || !direct.isEmpty
        if let best = paths[n] { add(best.text, n) }
        for word in direct.prefix(4) { add(word.text, n) }
        var short: [String] = []
        if cuts.isEmpty && n >= 2 && direct.isEmpty {
            let priority = Self.custom?.top(key,limit:5) ?? []
            short = shortForms(key,using:priority)
            for word in (Self.abbreviations[key] ?? []).prefix(2) { add(word, n) }
            for word in priority.prefix(2) { add(word, n) }
            if !key.utf8.contains(where: { "aeiouv".utf8.contains($0) }) {
                for word in short.prefix(3) { add(word, n) }
            }
        }
        // Long malformed input is already covered by the incremental joint
        // search. Avoid a second reverse segmentation and ten edit sweeps.
        if direct.isEmpty && cuts.isEmpty && results.count < limit &&
           !(hasRepairs && n>=9 && paths[n]==nil) {
            for correction in correctedSentences(letters, paths) { add(correction, n) }
        }
        for word in context.dropFirst() {add(word,n)}
        if paths[n] == nil && n >= 2 {
            var completions: [Lexeme] = []
            for table in Self.tables {
                table.lookup(letters[...], cuts: cuts, limit: 96, into: &completions, completion: true)
            }
            for word in completions { add(word.text, n) }
            for word in short.prefix(4) { add(word, n) }
            if n >= 3 {
                // Full pinyin followed by an abbreviated word or an unfinished syllable.
                for pos in (max(1,n-8)..<n).reversed() {
                    guard let partial = paths[pos] else { continue }
                    let suffix = String(decoding: letters[pos...], as: UTF8.self)
                    let forms = shortForms(suffix)
                    guard !forms.isEmpty else { continue }
                    for word in forms.prefix(2) { add(partial.text + word, n) }
                    break
                }
            }
        }
        if direct.isEmpty, paths[n] != nil, context.count<3, results.count < limit {
            // Find the best distinct suffixes. Work backwards, skipping edges
            // that cannot reach the end. Both dictionaries can return the same word.
            let width = min(5, limit)
            var tails = [[Path]](repeating: [], count: n + 1)
            tails[n] = [Path(text: "", cost: 0)]
            for (start, end, words) in edges.reversed() where !tails[end].isEmpty {
                for (i, word) in words.prefix(6).enumerated() {
                    if i > 0 && words[..<i].contains(where: { $0.text == word.text }) { continue }
                    let price = log(60_000_000 / Double(max(1, word.weight)))
                    for rest in tails[end] {
                        let cost = price + rest.cost
                        if tails[start].count == width && cost >= tails[start][width - 1].cost { break }
                        let text = word.text + rest.text
                        if let j = tails[start].firstIndex(where: { $0.text == text }) {
                            if tails[start][j].cost <= cost { continue }
                            tails[start].remove(at: j)
                        }
                        let j = tails[start].firstIndex { $0.cost > cost } ?? tails[start].count
                        tails[start].insert(Path(text: text, cost: cost), at: j)
                        if tails[start].count > width { tails[start].removeLast() }
                    }
                }
            }
            for choice in tails[0] { add(choice.text, n) }
        }
        // Preserve short prefix choices for incremental conversion, including the first Hanzi.
        let partial = prefixes.reversed().drop(while: { $0.length == n })
        for p in partial.prefix(3) {
            if let word = p.choices.first { add(word.text, p.length) }
        }
        if let p = partial.first(where: { $0.choices.first?.text.utf8.count == 3 }),
           let word = p.choices.first { add(word.text, p.length) }
        for word in direct where results.count < limit { add(word.text, n) }
        for word in short { add(word, n) }
        for p in partial {
            for word in p.choices { add(word.text, p.length) }
        }
        return results
    }
}
