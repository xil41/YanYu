import Foundation

// Speculation can only produce a candidate for the letters already typed.
// The model supplies Hanzi; the pronunciation used to match them is local.
struct PinyinForecast {
    private struct Readings {
        let index:[UInt16]
        let syllables:[String]
        init?() {
            let url:URL
            if let file = Bundle.main.url(forResource:"Readings",withExtension:"yyp") { url = file }
            else if Bundle.main.bundleURL.pathExtension != "app" {
                url = URL(fileURLWithPath:".build/tables/Readings.yyp")
            } else { return nil }
            let size = (0xA000 - 0x4E00) * 2
            guard let data = try? Data(contentsOf:url,options:.mappedIfSafe),
                  data.count > size, data.count < size + 65536,
                  let list = String(data:data.dropFirst(size),encoding:.utf8) else { return nil }
            index = data.prefix(size).withUnsafeBytes { Array($0.bindMemory(to:UInt16.self)) }
            syllables = [""] + list.split(separator:" ").map(String.init)
        }
        func sound(_ c:UInt16) -> String? {
            let offset = Int(c) - 0x4E00
            guard index.indices.contains(offset) else { return nil }
            let n = Int(index[offset])
            guard n > 0, syllables.indices.contains(n) else { return nil }
            return syllables[n]
        }
    }

    private static let readings = Readings()
    private static let vocabulary=PinyinTable("Pinyin")
    static func spelling(_ chars:Substring) -> String? {
        guard let table=readings else {return nil}
        var result=""
        for u in chars.utf16 {
            guard let s=table.sound(u) else{return nil}
            result+=s
        }
        return result
    }

    // A syllable may be entered in full, with a single initial, or as zh/ch/sh.
    // Backtrack through possible cuts instead of greedily consuming an ambiguous
    // digraph. Bit j means exactly j typed letters match the Hanzi seen so far.
    static func matchesAbbreviation(_ raw:String, _ text:String)->Bool {
        let n=raw.utf8.count
        guard (1...32).contains(n), !text.isEmpty, text.utf8.count<=3*n,
              raw.utf8.allSatisfy({(97...122).contains($0)}),let table=readings else{return false}
        let bytes=Array(raw.utf8)
        let units=Array(text.utf16)
        guard units.count<=n else{return false}
        func walk(_ alternatives:Bool)->Bool {
            var live:UInt64=1
            for (i,u) in units.enumerated() {
                guard let syllable=table.sound(u) else{return false}
                var next:UInt64=0
                let last=n-(units.count-i-1)
                while live != 0 {
                    let j=live.trailingZeroBitCount
                    live &= live-1
                    guard j<last else{continue}
                    func accept(_ s:String) {
                        guard bytes[j]==s.utf8.first else{return}
                        next |= 1 &<< (j+1)
                        if j+2<=last && bytes[j+1]==104 && (s.hasPrefix("zh") || s.hasPrefix("ch") || s.hasPrefix("sh")) {
                            next |= 1 &<< (j+2)
                        }
                        if j+s.utf8.count<=last && bytes[j...].starts(with:s.utf8) {
                            next |= 1 &<< (j+s.utf8.count)
                        }
                    }
                    accept(syllable)
                    if alternatives, let other=secondary[u] {
                        for s in other {accept(s)}
                    }
                }
                if next==0 {return false}
                live=next
            }
            return live & (1 &<< n) != 0
        }
        return walk(false) || walk(true)
    }
    // Use only attested alternate readings. This list is loaded on demand.
    private static let secondary:[UInt16:[String]] = {
        var result=[UInt16:[String]]()
        // The base single-character bank only lists sha. Xiamen uses
        // the other standard reading. Admit it for alignment only.
        result["厦".utf16.first!] = ["xia","sha"]
        guard let vocabulary else{return result}
        for word in ["重:chong:zhong","行:hang:xing","长:chang:zhang","还:hai:huan","得:de:dei",
                     "会:hui:kuai","乐:le:yue","数:shu:shuo","为:wei","觉:jue:jiao","差:cha:chai",
                     "着:zhe:zhao:zhuo","了:le:liao","便:bian:pian","转:zhuan","地:di:de","的:de:di",
                     "没:mei:mo","只:zhi","都:du:dou","传:chuan:zhuan","弹:tan:dan","调:diao:tiao",
                     "单:dan:shan","藏:cang:zang","给:gei:ji","区:qu:ou","解:jie:xie","曾:ceng:zeng"] {
            let parts=word.split(separator:":")
            let text=String(parts[0])
            for raw in parts.dropFirst() where vocabulary.top(String(raw),limit:384).contains(text) {
                result[text.utf16.first!,default:[]].append(String(raw))
            }
        }
        return result
    }()


    // Prefer an attested local reading to a substitution that requires
    // different keys. Inside a sentence, protect a dictionary compound if the
    // proposed homophone is just a sequence of unrelated characters.
    static func protectsTerm(raw:String, local:String, alternative:String) -> Bool {
        guard local != alternative, raw.utf8.allSatisfy({(97...122).contains($0)}),
              spelling(local[...])==raw, let other=spelling(alternative[...]) else{return false}
        guard let vocabulary,let table=readings else{return false}
        if other != raw {
            // The compact index stores one sound per Hanzi. Check less
            // frequent readings in the original syllable table on a mismatch.
            guard local.utf16.count==alternative.utf16.count else{return true}
            for (typed, proposed) in zip(local.utf16,alternative.utf16) where typed != proposed {
                guard let key=table.sound(typed),let scalar=Unicode.Scalar(proposed) else{return true}
                if table.sound(proposed) != key && !vocabulary.top(key,limit:384).contains(String(scalar)) {return true}
            }
        }
        guard local.utf16.count==alternative.utf16.count else{return false}
        let a=Array(local),b=Array(alternative)
        var start=0
        while start<a.count && a[start]==b[start]{start+=1}
        var end=a.count
        while end>start && a[end-1]==b[end-1]{end-=1}
        guard (2...5).contains(end-start) else{return false}
        let original=String(a[start..<end]),replacement=String(b[start..<end])
        guard let keys=spelling(original[...]) else{return false}
        let matches=vocabulary.top(keys,limit:24)
        return matches.contains(original) && !matches.contains(replacement)
    }

    private var matched = [String:[String]]()
    // Keep confidence local to the active spelling. A conversion of a
    // longer prefix supersedes a guess made before those keys existed.
    private var proven = [String:String]()
    mutating func add(_ completions:[String], for prefix:String, converted:Bool=false) {
        guard let table = Self.readings, !prefix.isEmpty else { return }
        for completion in completions.prefix(3) {
            let text = completion.trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
            guard text.utf16.count <= 24 else { continue }
            let confirmed = converted && completion==completions.first && Self.spelling(text[...])==prefix
            var letters = "", value = ""
            for unit in text.utf16 {
                guard let sound=table.sound(unit),let scalar=Unicode.Scalar(unit) else { break }
                letters += sound
                value.unicodeScalars.append(scalar)
                if letters.utf8.count < prefix.utf8.count { continue }
                guard letters.hasPrefix(prefix),letters.utf8.count <= 96 else { break }
                if confirmed && letters==prefix {
                    proven[letters]=value
                    matched[letters,default:[]].removeAll{$0==value}
                    matched[letters,default:[]].insert(value,at:0)
                } else if !matched[letters,default:[]].contains(value) { matched[letters,default:[]].append(value) }
            }
        }
    }
    func matches(_ raw:String) -> [String]? { matched[raw] }

    // A partial forecast is never a full model answer. Only splice a verified
    // prefix at an exact syllable cut in the local reading. The suffix stays
    // byte-for-byte local. Require local corroboration or two matching Hanzi
    // after the last change to avoid replacing an ambiguous boundary.
    func blend(_ raw:String, local:[String]) -> String? {
        guard !matched.isEmpty, let first=local.first, let table=Self.readings,
              first.utf16.count<=32 else {return nil}
        var letters="", cut=0
        var result:String?
        for ch in first.utf16 {
            guard let sound=table.sound(ch) else{return nil}
            letters += sound
            cut += 1
            if letters.utf8.count >= raw.utf8.count {break}
            guard cut>=3,let guess=matched[letters]?.first,guess.utf16.count==cut else{continue}
            let typed=first.prefix(cut)
            guard typed != guess else {result=nil;continue}
            let joint=guess+first.dropFirst(cut)
            // A confirmed conversion may end at the very last corrected
            // syllable. Keep it eligible without two following characters.
            // The ranking step checks the actual changed words against both
            // neighbours, including local context outside this prefix.
            if local.contains(joint) || typed.suffix(2)==guess.suffix(2) ||
                (cut>=4 && proven[letters]==guess && PinyinRanking.preservesMeaning(first,joint)
                 && (SentenceDecoder.bridgesGap(first,joint,left:0) ||
                     SentenceDecoder.supportsForecast(first,joint,left:0,extending:true))) {
                result=joint
            }
        }
        return letters==raw && cut==first.utf16.count ? result:nil
    }
}

// The short-lived cache holds only accepted, previously verified conversions.
// Its lifetime is bounded by the active editor, cancellation and settings changes.
struct RecentPinyin {
    private struct Entry { let keys:String, text:String, until:TimeInterval, context:Int }
    private var entries=[Entry]()
    mutating func remember(_ keys:String, as text:String,context:String="") {
        guard keys.utf8.count<=96,text.utf8.count<=384 else {return}
        entries.removeAll{$0.keys==keys}
        if entries.count>=12{entries.removeFirst()}
        entries.append(Entry(keys:keys,text:text,until:ProcessInfo.processInfo.systemUptime+90,context:context.hashValue))
    }
    func lookup(_ keys:String,context:String="") -> String? {
        guard !entries.isEmpty else{return nil}
        let now=ProcessInfo.processInfo.systemUptime
        return entries.first{$0.keys==keys && $0.context==context.hashValue && $0.until>now}?.text
    }
    // A context change can make a cached answer stale. Keep its original
    // request suppression window even when that answer is no longer usable.
    func covers(_ keys:String,prefix:Bool=false)->Bool {
        guard !entries.isEmpty else{return false}
        let now=ProcessInfo.processInfo.systemUptime
        return entries.contains{$0.until>now && (prefix ? $0.keys.hasPrefix(keys) : $0.keys==keys)}
    }

}
