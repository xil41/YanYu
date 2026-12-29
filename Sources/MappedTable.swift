import Foundation

struct Lexeme {
    let text: String
    let weight: Int
}

// Tools/PackTables.swift builds the base tables, PackShared.py the shared mappings.
// Binary search within a one- or two-letter prefix, then decode just the hits.
final class PinyinTable {
    private static let slots = 26 * 27
    private static let indexStart = 2 + slots + 1
    private let owner: NSData
    private let bytes: UnsafeBufferPointer<UInt8>
    private let index: UnsafeBufferPointer<UInt32>
    private let compact: Bool
    private let shared: Bool
    private let inventory:UnsafeRawPointer
    private static let wordFile:NSData? = {
        guard let url=Bundle.main.url(forResource:"Words",withExtension:"yyp") ??
            (Bundle.main.bundleURL.pathExtension=="app" ? nil:URL(fileURLWithPath:".build/tables/Words.yyp")) else{return nil}
        guard let data=try? NSData(contentsOf:url,options:.alwaysMapped),data.length==1169244,
              data.bytes.load(as:UInt32.self)==0x35575959 else{return nil}
        return data
    }()
    // Generated tables have a fixed layout and a zero read-ahead guard.
    private static func checked(_ data:NSData,initials:Bool)->Bool {
        let fields:[UInt32]=initials
          ? [0x35495959,27766,64,2880,58416,91392,91392,277377,0,277393]
          : [0x35575959,110434,64,2880,223752,357920,408248,1169228,11661,1169244]
        guard data.length==Int(fields[9]) else{return false}
        let p=data.bytes.assumingMemoryBound(to:UInt32.self)
        guard fields.indices.allSatisfy({ fields[$0]==p[$0] }) else {return false}
        if !initials {
            let b=(data.bytes+Int(fields[5])).assumingMemoryBound(to:UInt8.self)
            for i in stride(from:0,to:2048,by:8) {
                let n=Int(b[i]), bits=Int(b[i+1]), len=Int(b[i+2]), used=Int(b[i+3])
                guard (1...8).contains(n), (8...14).contains(bits), used<=31,
                      (len-1)*8 == bits*n+used, used+(bits*n&7)<=32 else{return false}
            }
        }
        return true
    }
    private let offsets16: UnsafeBufferPointer<UInt16>
    private let count: Int
    private let base: Int
    let name: String
    // For the two correction dictionaries, narrow the third byte with
    // offsets relative to the already packed two-letter bucket.
    private static let thirdData: NSData? = {
        guard let url = Bundle.main.url(forResource:"Bound",withExtension:"bin"),
              let owner = try? NSData(contentsOf:url,options:.alwaysMapped),
              owner.length == 2*PinyinTable.slots*27*MemoryLayout<UInt16>.stride else {return nil}
        return owner
    }()
    // Cheap negative lookup before binary search. A set bit still
    // requires the original exact lookup. Absence of the file is neutral.
    private static let editData:NSData? = {
        guard let url=Bundle.main.url(forResource:"EditFilter",withExtension:"bin"),
              let d=try? NSData(contentsOf:url,options:.alwaysMapped), d.length==131072 else{return nil}
        return d
    }()
    private var edits:UnsafePointer<UInt8>?
    private var third = UnsafeBufferPointer<UInt16>(start:nil,count:0)

    init?(_ name: String) {
        let url: URL
        if let resource = Bundle.main.url(forResource:name,withExtension:"yyp") {
            url = resource
        } else if Bundle.main.bundleURL.pathExtension != "app" {
            url = URL(fileURLWithPath:".build/tables/\(name).yyp")
        } else { return nil }
        guard let data = name=="Words" ? Self.wordFile : (try? NSData(contentsOf:url,options:.alwaysMapped)),
              data.length >= (Self.indexStart+1)*4 else { return nil }
        let words = UnsafeBufferPointer(start:data.bytes.assumingMemoryBound(to:UInt32.self),count:data.length/4)
        let n = Int(words[1])
        shared = name=="Words" || name=="Initials"
        compact = words[0] == 0x32505959
        let first = Self.indexStart + (n >> 8) + 1
        let payload = compact ? first*4+(n+1)*2 : (Self.indexStart+n+1)*4
        if shared {
            guard let full=Self.wordFile,Self.checked(full,initials:false),
                  Self.checked(data,initials:name=="Initials") else{return nil}
            offsets16=UnsafeBufferPointer(start:nil,count:0)
        } else if compact {
            guard payload<=data.length,words[2]==0,words[Self.indexStart-1]==n else{return nil}
            let rel = (data.bytes + first*4).assumingMemoryBound(to: UInt16.self)
            offsets16 = UnsafeBufferPointer(start: rel,count:n+1)
            guard Int(words[first-1])+Int(rel[n]) == data.length-payload else{return nil}
        } else {
            offsets16=UnsafeBufferPointer(start:nil,count:0)
            guard words[0]==0x31505959,payload<=data.length,words[2]==0,words[Self.indexStart-1]==n,Int(words[Self.indexStart+n]) == data.length-payload else{return nil}
        }
        self.name = name
        owner = data
        inventory = shared ? Self.wordFile!.bytes:data.bytes
        bytes = UnsafeBufferPointer(start:data.bytes.assumingMemoryBound(to:UInt8.self),count:data.length)
        index = words
        count = n
        base = payload
        if (name == "Pinyin" || name == "Words"), let bounds=Self.thirdData {
            if let data=Self.editData {
                edits=data.bytes.assumingMemoryBound(to:UInt8.self)+(name=="Words" ? 65536:0)
            }
            let width=Self.slots*27
            let ptr=bounds.bytes.assumingMemoryBound(to:UInt16.self)
            third=UnsafeBufferPointer(start:ptr+(name=="Pinyin" ? 0:width),count:width)
        }
    }
    @inline(__always) private func thirdRange(_ key:ArraySlice<UInt8>) -> Range<Int> {
        let i=key.startIndex
        let slot=Int(key[i]-97)*27+Int(key[i+1]-96)
        let base=Int(index[2+slot])
        let pos=27*slot+Int(key[i+2]-97)
        let lo=base+Int(third[pos]), hi=base+Int(third[pos+1])
        guard lo<=hi,hi<=Int(index[3+slot]),hi<=count else{return 0..<0}
        return lo..<hi
    }

    @inline(__always) private func offset(_ row:Int)->Int {
        if compact {return base + Int(index[Self.indexStart+(row >> 8)]) + Int(offsets16[row])}
        return base + Int(index[Self.indexStart+row])
    }
    @inline(__always) private func width(_ p:Int)->Int { Int(bytes[p]) & (compact ? 63 : 255) }
    @inline(__always) private func payloadStart(_ p:Int,_ n:Int)->Int {
        return p + 1 + (compact ? max(0,n-2) : n)
    }
    private func spelledByte(_ p:Int,_ row:Int,_ j:Int)->UInt8 {
        if !compact { return bytes[p+j] }
        if j>2 {return bytes[p+j-2]}
        var a=0, b=Self.slots
        while a<b {
            let m=(a+b)/2
            if index[3+m] <= row {a=m+1} else {b=m}
        }
        guard a<Self.slots else{return 0}
        if j==1 {return UInt8(97+a/27) | ((bytes[p]&64)<<1)}
        return UInt8(96+a%27) | (bytes[p]&128)
    }
    // Compact rows store the first two cut flags in the high bits of the length.
    @inline(__always) private func compare(_ row:Int,_ key:ArraySlice<UInt8>,prefix:Bool)->Int {
        let p = offset(row)
        guard p < bytes.count else { return 1 }
        let n = width(p)
        let stop = min(n,key.count)
        // The first two letters are already matched by the bucket for keys of length >=2.
        if stop > 2 {
            let letters = compact ? p-1 : p+1
            guard letters+n <= bytes.count else {return 1}
            for j in 2..<stop {
                let d = Int(bytes[letters+j] & 127) - Int(key[key.startIndex+j])
                if d != 0 { return d }
            }
        }
        return prefix && n >= key.count ? 0 : n-key.count
    }

    @inline(__always) private func decode(_ p:inout Int, _ end:Int, above:Int = -1)->Lexeme? {
        var v = 0, shift = 0
        while true {
            guard p < end && shift <= 28 else { return nil }
            let b = bytes[p]
            p += 1
            v |= Int(b & 127) << shift
            if b < 128 { break }
            shift += 7
        }
        let length = (v & 7)+1
        guard p+2*length <= end else { return nil }
        if v>>3 <= above {
            p += 2*length
            return Lexeme(text:"",weight:-1)
        }
        // The packer guarantees one three-byte UTF-8 sequence per CJK code unit.
        // Write directly into the resulting string, without a UTF-16 scratch array.
        let text = String(unsafeUninitializedCapacity:3*length) { output in
            var j = 0
            for _ in 0..<length {
                let lo = bytes[p], hi = bytes[p+1]
                output[j] = 0xe0 | (hi >> 4)
                output[j+1] = 0x80 | ((hi & 15) << 2) | (lo >> 6)
                output[j+2] = 0x80 | (lo & 63)
                j += 3
                p += 2
            }
            return j
        }
        return Lexeme(text:text,weight:v >> 3)
    }

    // The first two letters already have a range in the packed table.
    // As the edit position advances, the unchanged prefix can only narrow it.
    // Search just the next letter within the previous exact prefix range.
    // The caller supplies normalized ASCII a...z, 2 <= length <= letters.count.
    func editPrefix(_ letters:[UInt8], length:Int, previous:Range<Int>) -> Range<Int> {
        if shared {
            let row=probe(letters.prefix(length),3)
            return row<0 ? 0..<0 : row..<probe(letters.prefix(length),4)
        }
        if length == 3 && !third.isEmpty {return thirdRange(letters[...])}
        if length == 2 {
            let slot = Int(letters[0]-97)*27 + Int(letters[1]-96)
            let lo = Int(index[2+slot]), hi = Int(index[3+slot])
            return lo < hi && hi <= count ? lo..<hi : 0..<0
        }
        let target = letters[length-1]
        @inline(__always) func letter(_ row:Int) -> UInt8 {
            let p = offset(row)
            let pos = p+length-(compact ? 2 : 0)
            guard p < bytes.count, pos < bytes.count, width(p) >= length else { return 0 }
            return bytes[pos] & 127
        }
        var lo = previous.lowerBound, hi = previous.upperBound
        while lo < hi {
            let mid = (lo+hi)/2
            if letter(mid) < target { lo = mid+1 } else { hi = mid }
        }
        let start = lo
        hi = previous.upperBound
        while lo < hi {
            let mid = (lo+hi)/2
            if letter(mid) <= target { lo = mid+1 } else { hi = mid }
        }
        return start..<lo
    }

    // The correction pass consumes only the first exact hit, with no cuts.
    // Keep dictionary order and the original spelling. Misses allocate nothing.
    // Input keys have at least 3 lowercase ASCII letters after any single edit.
    func firstMatch(_ key:[UInt8], unchanged:Int, rows:Range<Int>) -> Lexeme? {
        if shared {
            var hits=[Lexeme]()
            _=joint(key[...],[],1,&hits,false)
            return hits.first
        }
        if let edits,key.count>=3 {
            let n=key.count
            let a=UInt64(n)<<40 | UInt64(key[0])<<32 | UInt64(key[1])<<24
            let b=UInt64(key[2])<<16 | UInt64(key[n-2])<<8 | UInt64(key[n-1])
            let i=Int(((a|b) &* 0x9e3779b97f4a7c15)>>45)
            if edits[i>>3] & (UInt8(1) &<< i)==0 {return nil}
        }
        let indexed = !third.isEmpty && key.count>=3
        let skip = max(indexed ? 3:2,unchanged)
        let slice = indexed && unchanged < 3 ? thirdRange(key[...]) :
            (unchanged >= 2 ? rows : editPrefix(key,length:2,previous:0..<0))
        var lo = slice.lowerBound, hi = slice.upperBound
        @inline(__always) func difference(_ row:Int) -> Int {
            let p = offset(row)
            guard p < bytes.count else { return 1 }
            let n = width(p)
            let letters = compact ? p-1 : p+1
            guard letters+n <= bytes.count else { return 1 }
            if skip < n {
                for j in skip..<min(key.count,n) {
                    let d = Int(bytes[letters+j] & 127) - Int(key[j])
                    if d != 0 { return d }
                }
            }
            return n-key.count
        }
        // Invariant: hi is either the exclusive sentinel (not a hit),
        // or the last observed non-lower row. Reuse that comparison.
        var matched=false
        while lo < hi {
            let mid = (lo+hi)/2
            let d=difference(mid)
            if d<0 {lo=mid+1} else {hi=mid; matched=(d==0)}
        }
        guard matched else{return nil}
        var p = payloadStart(offset(lo),key.count)
        let end = offset(lo+1)
        guard p < end && end <= bytes.count else { return nil }
        return decode(&p,end)
    }

    // Only spellings, no text or weights. Reachability previously performed
    // a fresh binary search for every start/end pair on every keystroke.
    // Bit 15 marks a terminal; all remaining bits address one 26-way row.
    func shortSpellingIndex() -> [UInt16] {
        var links=[UInt16](repeating:0,count:26)
        for row in 0..<count {
            let p=offset(row)
            guard p<bytes.count else{return []}
            let n=width(p)
            if n==0 || n>6 {continue}
            guard payloadStart(p,n)<=bytes.count else{return []}
            var state=0
            for j in 1...n {
                let x=Int(spelledByte(p,row,j)&127)-97
                guard (0..<26).contains(x) else{return []}
                let k=state*26+x
                if links[k]==0 {
                    let next=links.count/26
                    guard next<32768 else{return []}
                    links[k]=UInt16(next)
                    links.append(contentsOf:repeatElement(0,count:26))
                }
                if j==n {links[k] |= 0x8000}
                state=Int(links[k]&0x7fff)
            }
        }
        return links
    }

    // For the uncut pinyin reachability pass only. The row order already
    // places an exact spelling ahead of any longer spelling of the same prefix.
    @inline(__always) func spelling(_ key:ArraySlice<UInt8>) -> (prefix:Bool, exact:Bool) {
        if shared {
            let r=probe(key,2)
            return (r>=0,r==1)
        }
        guard let range = matchingPrefix(key) else { return (false,false) }
        return (true, compare(range.lowerBound,key,prefix:false) == 0)
    }

    @inline(__always) private func matchingPrefix(_ key:ArraySlice<UInt8>) -> Range<Int>? {
        guard let first = key.first, (97...122).contains(first) else { return nil }
        let single = key.count == 1
        var slot = Int(first-97)*27
        if !single {
            let second = key[key.startIndex+1]
            guard (97...122).contains(second) else { return nil }
            slot += Int(second-96)
        }
        var row = Int(index[2+slot])
        var stop = Int(index[2+slot+(single ? 27 : 1)])
        if key.count>=3 && !third.isEmpty && (97...122).contains(key[key.startIndex+2]) {
            let range=thirdRange(key)
            row=range.lowerBound; stop=range.upperBound
            if key.count==3 {return row < stop ? row..<stop : nil}
        }
        guard row < stop && stop <= count else { return nil }
        if key.count > 2 {
            var hi = stop
            while row < hi {
                let mid = (row+hi)/2
                if compare(mid,key,prefix:true) < 0 { row = mid+1 } else { hi = mid }
            }
            guard row < stop, compare(row,key,prefix:true) == 0 else { return nil }
        }
        return row..<stop
    }

    func hasTerm(_ key:ArraySlice<UInt8>,_ text:String)->Bool {
        if shared {
            guard !key.isEmpty,key.count<=32,(3...24).contains(text.utf8.count) else{return false}
            var term=text
            return key.withUnsafeBufferPointer { k in
                term.withUTF8 { u in
                    yyLexContains(bytes.baseAddress!,inventory,third.baseAddress,k.baseAddress!,
                                  Int32(k.count),u.baseAddress!,Int32(u.count)) != 0
                }
            }
        }
        guard let range=matchingPrefix(key) else{return false}
        let bytesNeeded=text.utf8.count
        guard bytesNeeded>=3 && bytesNeeded<=24 && bytesNeeded%3==0 else{return false}
        var remaining=384
        for row in range {
            guard remaining>0,compare(row,key,prefix:false)==0 else{break}
            let a=offset(row),end=offset(row+1)
            guard a<end,end<=bytes.count else{return false}
            var p=payloadStart(a,width(a))
            guard p<end else{return false}
            while p<end && remaining>0 {
                let n=Int(bytes[p]&7)+1
                while p<end && bytes[p]>=128 {p+=1}
                p+=1
                guard p+n*2<=end else{return false}
                if bytesNeeded==n*3 && text.utf16.count==n {
                    var matched=true
                    var j=p
                    for ch in text.utf16 {
                        if bytes[j] != UInt8(truncatingIfNeeded:ch) || bytes[j+1] != UInt8(ch>>8) {
                            matched=false;break
                        }
                        j+=2
                    }
                    if matched{return true}
                }
                p+=n*2
                remaining-=1
            }
        }
        return false
    }

    @discardableResult
    func lookup(_ key:ArraySlice<UInt8>, cuts:Set<Int> = [], limit:Int,
                into hits:inout [Lexeme], completion:Bool = false) -> Bool {
        if shared {return joint(key,cuts,limit,&hits,completion)}
        guard let range = matchingPrefix(key) else { return false }
        var row = range.lowerBound
        let stop = range.upperBound
        var left = limit
        while left > 0 && row < stop && compare(row,key,prefix:completion) == 0 {
            let start = offset(row), end = offset(row+1)
            guard start < end, end <= bytes.count else { return false }
            let n = width(start)
            var p = payloadStart(start,n)
            row += 1
            guard p < end else { return false }
            if !cuts.isEmpty && cuts.contains(where:{ cut in
                let pos = cut-key.startIndex
                if pos <= 0 || pos >= n {return false}
                if !compact {return bytes[start+pos] & 128 == 0}
                if pos<=2 {return bytes[start] & (pos==1 ? 64 : 128) == 0}
                return bytes[start+pos-2] & 128 == 0
            }) { continue }
            if completion {
                // Completion needs only the first three in stable descending order.
                // Keep equal weights in source order. Count even discarded rows
                // towards this table's scan budget, just like the original sort.
                while p < end && left > 0 {
                    left -= 1
                    let floor = hits.count == 3 ? hits[2].weight : -1
                    guard let item = decode(&p,end,above:floor) else {return false}
                    if item.weight<0 {continue}
                    var pos=hits.count
                    if pos<3 { hits.append(item) } else {pos=2}
                    while pos>0 && hits[pos-1].weight<item.weight {
                        hits[pos]=hits[pos-1]
                        pos-=1
                    }
                    hits[pos]=item
                }
            } else {
                while p < end && left > 0 {
                    guard let item = decode(&p,end) else { return false }
                    hits.append(item)
                    left -= 1
                }
            }
        }
        return true
    }

    func top(_ key:String, limit:Int)->[String] {
        var hits: [Lexeme] = []
        lookup(Array(key.utf8)[...],limit:limit,into:&hits)
        return hits.map(\.text)
    }

    #if OFFLINE_CHECKS
    // Test-only full roundtrip. Never read TSV or walk the mapping in the app.
    func checkSource() {
        let original = try! String(contentsOfFile:"Resources/\(name).tsv",encoding:.utf8)
        if shared {
            let records=original.split(separator:"\n")
            var i=0
            while i<records.count {
                let row=records[i].split(separator:"\t")
                let key=Array(row[0].utf8.filter{$0 != 39})
                var matches=[Lexeme]()
                precondition(lookup(key[...],limit:384,into:&matches))
                precondition(!matches.isEmpty && matches.count<384)
                for m in matches {
                    let next=records[i].split(separator:"\t")
                    precondition(key==Array(next[0].utf8.filter{$0 != 39}) && m.text==next[1] && m.weight==Int(next[2]))
                    i+=1
                }
            }
            // Check the previous lookup contract, including constrained syllable
            // boundaries, first-hit correction, and interior prefix searches.
            var checked=Set<String>()
            for j in stride(from:0,to:records.count,by:31) {
                let fields=records[j].split(separator:"\t")
                let raw=String(fields[0])
                if !checked.insert(raw).inserted {continue}
                let key=Array(raw.utf8.filter{$0 != 39})
                var cuts=Set<Int>(),length=0
                for x in raw.utf8 { if x==39 {cuts.insert(length)} else {length+=1} }
                var valid=[Lexeme]()
                precondition(lookup(key[...],cuts:cuts,limit:384,into:&valid) &&
                    valid.contains{$0.text==fields[1] && $0.weight==Int(fields[2])})
                precondition(hasTerm(key[...],String(fields[1])))
                if name=="Words" {
                    var matches=[Lexeme]()
                    precondition(lookup(key[...],limit:1,into:&matches))
                    for k in 1...key.count {
                        var expected=[Lexeme]()
                        let present=lookup(key.prefix(k),limit:1,into:&expected)
                        let test=spelling(key.prefix(k))
                        precondition(present && test.prefix && test.exact == !expected.isEmpty)
                        if k>=2 {precondition(!editPrefix(key,length:k,previous:0..<0).isEmpty)}
                    }
                    precondition(firstMatch(key,unchanged:0,rows:0..<0)?.text==matches.first?.text)
                }
            }
            print("Roundtrip \(name): \(i)")
            return
        }
        var lines = original.split(separator:"\n").makeIterator()
        var items = 0
        for row in 0..<count {
            let a = offset(row), end = offset(row+1)
            let length = width(a)
            var spelling = ""
            for i in 1...length {
                let b = spelledByte(a,row,i)
                spelling.append(Character(Unicode.Scalar(b & 127)))
                if b & 128 != 0 { spelling += "'" }
            }
            // Cross-check the pruned lookup against a fresh full search.
            // Different syllable cuts can have the same spelling, so use
            // the first hit returned by the table, not necessarily this row.
            if row.isMultiple(of:31), length >= 3, name == "Pinyin" || name == "Words" {
                let key = Array(spelling.utf8.filter { $0 != 39 })
                var range = 0..<0
                var matches = [Lexeme]()
                lookup(key[...],limit:1,into:&matches)
                for i in 1...key.count {
                    let prefix = key.prefix(i)
                    var expected = [Lexeme]()
                    let present = lookup(prefix,limit:1,into:&expected)
                    let test = self.spelling(prefix)
                    precondition(test.prefix == present && test.exact == !expected.isEmpty)
                    if i >= 2 {
                        range = editPrefix(key,length:i,previous:range)
                        precondition(range.contains(row))
                    }
                    let hit = firstMatch(key,unchanged:i,rows:range)
                    precondition(hit?.text == matches.first?.text && hit?.weight == matches.first?.weight)
                }
            }
            var p = payloadStart(a,length)
            while p < end {
                let item = decode(&p,end)!
                let expected = "\(spelling)\t\(item.text)\t\(item.weight)"
                precondition(lines.next() == Substring(expected), "Table mismatch in \(name) at row \(items)")
                items += 1
            }
        }
        precondition(lines.next() == nil)
        print("Roundtrip \(name): \(items)")
    }
    #endif
}

@_silgen_name("yyEditLookup")
private func yyEditLookup(_ input:UnsafePointer<UInt8>,_ n:Int32,_ map:UnsafePointer<UInt8>,
                          _ bytes:UInt32,_ bounds:UnsafePointer<UInt16>,_ mask:UnsafePointer<UInt8>,
                          _ output:UnsafeMutablePointer<UInt32>)->Int32

extension PinyinTable {
    func collectEdits(_ key:[UInt8],_ scores:inout [String:Int])->Bool {
        guard let filter=edits,let bounds=third.baseAddress,compact || shared,
              !key.isEmpty,bytes.count<Int(UInt32.max) else{return false}
        return withUnsafeTemporaryAllocation(of:UInt32.self,capacity:448){ found in
            let n=key.withUnsafeBufferPointer {
                yyEditLookup($0.baseAddress!,Int32($0.count),bytes.baseAddress!,UInt32(bytes.count),
                             bounds,filter,found.baseAddress!)
            }
            guard n>=0 && n<=found.count else{return false}
            for i in 0..<Int(n) {
                let item=found[i], row=Int(item>>4)
                guard row<count else{return false}
                if shared {
                    var one=SharedHit()
                    if yyLexFirst(bytes.baseAddress!,bounds,Int32(row),&one)>0 {
                        let hit=one.word()
                        scores[hit.text]=max(scores[hit.text] ?? 0,Int(item&15)*hit.weight)
                    }
                    continue
                }
                let start=offset(row),end=offset(row+1)
                guard start<end,end<=bytes.count else{return false}
                var p=payloadStart(start,width(start))
                if let hit=decode(&p,end,above:19),hit.weight>=20,hit.text.utf8.count>=6 {
                    scores[hit.text]=max(scores[hit.text] ?? 0,Int(item&15)*hit.weight)
                }
            }
            return true
        }
    }
}

// 32 bytes, identical to SharedWords::Hit. No pointers outlive the mapping.
private struct SharedHit {
    var weight:UInt32=0, size:UInt32=0
    var content:(UInt64,UInt64,UInt64)=(0,0,0)
    @inline(__always) func word()->Lexeme {
        let s=String(unsafeUninitializedCapacity:Int(size)) { buf in
            withUnsafeBytes(of:content) { src in
                UnsafeMutableRawPointer(buf.baseAddress!).copyMemory(from:src.baseAddress!,byteCount:Int(size))
            }
            return Int(size)
        }
        return Lexeme(text:s,weight:Int(weight))
    }
}
@_silgen_name("yyLexContains") private func yyLexContains(_ map:UnsafePointer<UInt8>,_ full:UnsafeRawPointer,_ bounds:UnsafePointer<UInt16>?,_ key:UnsafePointer<UInt8>,_ len:Int32,_ text:UnsafePointer<UInt8>,_ count:Int32)->Int32
@_silgen_name("yyLexFirst") private func yyLexFirst(_ map:UnsafePointer<UInt8>,_ bounds:UnsafePointer<UInt16>,_ id:Int32,_ hit:UnsafeMutablePointer<SharedHit>)->Int32
@_silgen_name("yyLexSearch") private func yyLexSearch(_ map:UnsafePointer<UInt8>,_ full:UnsafeRawPointer,_ third:UnsafePointer<UInt16>?,_ key:UnsafePointer<UInt8>?,_ len:Int32,_ cuts:UInt64,_ budget:Int32,_ mode:Int32,_ out:UnsafeMutablePointer<SharedHit>?)->Int32
extension PinyinTable {
    private func probe(_ key:ArraySlice<UInt8>,_ mode:Int32)->Int{
        guard key.count<=32 else{return -1}
        return key.withUnsafeBufferPointer{
            Int(yyLexSearch(bytes.baseAddress!,inventory,third.baseAddress,$0.baseAddress,Int32($0.count),0,0,mode,nil))
        }
    }
    private func joint(_ key:ArraySlice<UInt8>,_ cuts:Set<Int>,_ limit:Int,_ hits:inout [Lexeme],_ completion:Bool)->Bool{
        guard !key.isEmpty,key.count<=32 else{return false}
        var flags:UInt64=0
        if !cuts.isEmpty {
            for k in cuts {
                let j=k-key.startIndex
                if j>0 && j<32 && (completion || j<key.count) { flags |= 1<<j }
            }
        }
        return withUnsafeTemporaryAllocation(of:SharedHit.self,capacity:completion ? 3:max(1,min(384,limit))) {res in
            let n=key.withUnsafeBufferPointer {
                Int(yyLexSearch(bytes.baseAddress!,inventory,third.baseAddress,$0.baseAddress,Int32($0.count),flags,Int32(max(0,min(384,limit))),completion ? 1:0,res.baseAddress))
            }
            if n<=0{return n==0}
            if !completion && n>2 && hits.isEmpty {hits.reserveCapacity(n)}
            for i in 0..<n {
                let entry=res[i].word()
                if !completion {hits.append(entry);continue}
                if hits.count==3 && entry.weight<=hits[2].weight {break}
                var pos=hits.count
                if pos<3 {hits.append(entry)} else {pos=2}
                while pos>0 && hits[pos-1].weight<entry.weight {
                    hits[pos]=hits[pos-1];pos-=1
                }
                hits[pos]=entry
            }
            return true
        }
    }
}
