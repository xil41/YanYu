// Compile the human-readable word lists once, never on the keystroke path.
import Foundation

struct Entry {
    let code, text: String
    let weight: Int
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1],isDirectory:true)
var shortcuts: [String:[Entry]] = [:]
let width = 26 * 27
func bucket(_ key:[UInt8])->Int {
    Int(key[0]-97)*27 + (key.count == 1 ? 0 : Int(key[1]-96))
}
// One 32-bit base for each block of 256 offsets, including the end sentinel.
// Check before narrowing, so larger future dictionaries cannot wrap silently.
func appendOffsets(_ offsets: [UInt32], to data: inout Data) {
    var bases = [UInt32](), relative = [UInt16]()
    relative.reserveCapacity(offsets.count)
    for (i,x) in offsets.enumerated() {
        if i & 255 == 0 { bases.append(x) }
        let delta = x - bases.last!
        precondition(delta <= UInt16.max, "Word block exceeds 65535 bytes")
        relative.append(UInt16(delta))
    }
    bases.withUnsafeBytes { data.append(contentsOf:$0) }
    relative.withUnsafeBytes { data.append(contentsOf:$0) }
}

func write(_ name:String, _ records: [Entry]) throws {
    // YYP2 | group count | 703 prefix bounds | block bases | offsets | payload
    // A group is one spelling (including syllable cuts), followed by its homophones.
    var payload = [UInt8](), offsets = [UInt32](), counts = [Int](repeating:0,count:width)
    var previous = "", lastKey = [UInt8]()
    for r in records {
        if previous != r.code {
            var letters = [UInt8]()
            for b in r.code.utf8 {
                if b == 39 { precondition(!letters.isEmpty); letters[letters.count-1] |= 128 }
                else { precondition((97...122).contains(b)); letters.append(b) }
            }
            let key = letters.map { $0 & 127 }
            precondition(!letters.isEmpty && letters.count <= 63 && !key.lexicographicallyPrecedes(lastKey))
            let slot = bucket(key)
            counts[slot] += 1
            offsets.append(UInt32(payload.count))
            // The prefix bucket already encodes the first one or two letters.
            // Preserve their syllable cuts in the two high bits of the length.
            let firstCut = (letters[0] & 128) >> 1
            let secondCut:UInt8 = letters.count == 1 ? 0 : letters[1] & 128
            payload.append(UInt8(letters.count) | firstCut | secondCut)
            payload.append(contentsOf:letters.dropFirst(2))
            previous = r.code
            lastKey = key
        }
        // All current source words are basic CJK. Preserve exact integer frequencies.
        let scalars = r.text.utf16
        precondition((1...8).contains(scalars.count) && r.weight > 0 && r.weight < 100_000_000)
        var field = (r.weight << 3) | (scalars.count - 1)
        while field >= 128 {
            payload.append(UInt8(field & 127) | 128)
            field >>= 7
        }
        payload.append(UInt8(field))
        for u in scalars {
            precondition((0x4E00...0x9FFF).contains(u))
            payload.append(UInt8(truncatingIfNeeded:u))
            payload.append(UInt8(u >> 8))
        }
    }
    var header: [UInt32] = [0x32505959, UInt32(offsets.count), 0]
    for count in counts { header.append(header.last! + UInt32(count)) }
    offsets.append(UInt32(payload.count))
    var data = header.withUnsafeBytes { Data($0) }
    appendOffsets(offsets, to:&data)
    data.append(contentsOf:payload)
    try data.write(to:folder.appendingPathComponent(name+".yyp"),options:.atomic)
    print("\(name)  \(records.count) entries, \(data.count) bytes")
}

for name in ["Pinyin","Words","Initials"] {
    let body = try String(contentsOfFile:"Resources/\(name).tsv",encoding:.utf8)
    let rows = body.split(separator:"\n").map { line -> Entry in
        let fields = line.split(separator:"\t")
        precondition(fields.count == 3)
        return Entry(code:String(fields[0]),text:String(fields[1]),weight:Int(fields[2])!)
    }
    if name == "Initials" { precondition(rows.allSatisfy { $0.code.utf8.count<=8 }) }
    if name == "Pinyin" {
        // A local lookup validates every character in a speculative result
        // against the actual keys. Keep at most one ordinary reading per
        // character. An ambiguity can miss a prediction but never appends text.
        var sounds = [String:UInt16]()
        var syllables = [String]()
        var readings = [UInt16](repeating:0,count:0xA000-0x4E00)
        var best = [Int](repeating:0,count:readings.count)
        for row in rows where row.text.utf16.count == 1 && !row.code.contains("'") {
            let pos = Int(row.text.utf16.first!) - 0x4E00
            guard readings.indices.contains(pos), row.weight > best[pos], row.code.utf8.count <= 6 else { continue }
            if sounds[row.code] == nil {
                syllables.append(row.code)
                sounds[row.code] = UInt16(syllables.count)
            }
            readings[pos] = sounds[row.code]!
            best[pos] = row.weight
        }
        var reverse = readings.withUnsafeBytes { Data($0) }
        reverse.append(Data(syllables.joined(separator:" ").utf8))
        try reverse.write(to:folder.appendingPathComponent("Readings.yyp"),options:.atomic)
        for row in rows where row.code.contains("'") {
            let sounds = row.code.split(separator:"'")
            let initials = String(sounds.compactMap(\.first))
            shortcuts[initials,default:[]].append(row)
            for j in 1..<sounds.count {
                let a = sounds.prefix(j).joined() + String(initials.dropFirst(j))
                let b = String(initials.prefix(j)) + sounds.dropFirst(j).joined()
                shortcuts[a,default:[]].append(row)
                shortcuts[b,default:[]].append(row)
            }
        }
    }
    try write(name,rows)
}
let short = shortcuts.keys.sorted().flatMap { key in
    shortcuts[key]!.sorted { $0.weight > $1.weight }.prefix(5).map {
        Entry(code:key,text:$0.text,weight:$0.weight)
    }
}
try write("Shortcuts",short)

// Resources retains the original grammar data. Only the packaged tables use
// shared traversal. The terminal rank in the reverse graph is the lattice row.
func packSentenceTables() throws {
    let words = [UInt8](try Data(contentsOf:URL(fileURLWithPath:"Resources/Lattice.yyp")))
    let graph = [UInt8](try Data(contentsOf:URL(fileURLWithPath:"Resources/Spelling.yyp")))
    func read(_ b:[UInt8], _ offset:Int) -> Int {
        Int(b[offset]) | Int(b[offset+1]) << 8 | Int(b[offset+2]) << 16 | Int(b[offset+3]) << 24
    }
    let header = 8+65537*4
    precondition(graph.count>=24 && words.count>=header && read(graph,0)==0x31535959 &&
                 read(words,0)==0x324c5959 && read(graph,4)==words.count)
    let n=read(graph,8), e=read(graph,12), count=read(graph,16), firstWide=read(graph,20)
    let edges=24+8*n, wide=edges+4*e, groups=wide+4*(e-firstWide)
    precondition(n>1 && n<131072 && e>0 && firstWide<=e && count>0 &&
                 count==read(words,4) && graph.count==groups+4*count)
    // A small number of large ranks occupy the top of the 15-bit codespace.
    // Spill any colliding ordinary rank too, until the cutoff is stable.
    var ranks=[Int]()
    ranks.reserveCapacity(e)
    for i in 0..<e {
        let arc=read(graph,edges+4*i)
        let rank=i<firstWide ? arc>>17 : read(graph,wide+4*(i-firstWide))
        precondition(arc&131071<n && rank<count)
        ranks.append(rank)
    }
    var cutoff=32768, overflow=[Int]()
    repeat {
        overflow=Set(ranks.filter { $0>=cutoff }).sorted()
        precondition(overflow.count<32768)
        cutoff=32768-overflow.count
    } while ranks.contains(where: { $0>=cutoff && $0 < (overflow.first ?? 32768) })
    let codes=Dictionary(uniqueKeysWithValues:overflow.enumerated().map { ($1,cutoff+$0) })
    var arcs=[UInt32]()
    arcs.reserveCapacity(e)
    for (i,rank) in ranks.enumerated() {
        let target=read(graph,edges+4*i)&131071
        arcs.append(UInt32(target | ((codes[rank] ?? rank)<<17)))
    }

    // Verify each graph edge's rank against the number of reachable terminal
    // spellings, independent of the old offset table, including shared nodes.
    var leaves=[Int](repeating:0,count:n)
    for state in 0..<n {
        let flags=read(graph,24+8*state), first=read(graph,28+8*state)
        let end=first+(flags&0x03ffffff).nonzeroBitCount
        precondition(end<=e)
        var reached=flags>>31
        for i in first..<end {
            let code=Int(arcs[i]>>17), dest=Int(arcs[i]&131071)
            let increment=code<cutoff ? code : overflow[code-cutoff]
            precondition(dest<state && reached==increment && increment==ranks[i])
            reached+=leaves[dest]
        }
        leaves[state]=reached
    }
    precondition(leaves[n-1]==count)
    var starts=[UInt32](), payload=[UInt8]()
    starts.reserveCapacity(count+1)
    var covered=header
    for row in 0..<count {
        let p=header+read(graph,groups+4*row)
        precondition(p+3<=words.count)
        let length=Int(words[p]), k=Int(words[p+1]), entries=Int(words[p+2])
        precondition((1...24).contains(k) && p+length<=words.count && entries>0 && length>=3+k+5)
        let start=p+3+k, end=p+length
        var state=n-1, rank=0
        for letter in words[(p+3)..<start].reversed() {
            precondition((97...122).contains(letter))
            let mask=read(graph,24+8*state), bit=1<<Int(letter-97)
            precondition(mask & bit != 0)
            let i=read(graph,28+8*state)+(mask & (bit-1)).nonzeroBitCount
            state=Int(arcs[i]&131071)
            rank+=ranks[i]
        }
        precondition(rank==row && read(graph,24+8*state)>>31 != 0)
        var cursor=start
        for _ in 0..<entries {
            precondition(cursor+5<=end)
            let size=1+Int(words[cursor+1]&3)
            cursor+=3+2*size+(words[cursor]&128 == 0 ? 0 : 4)
        }
        precondition(cursor==end)
        starts.append(UInt32(payload.count))
        payload.append(contentsOf:words[start..<end])
        covered+=length
    }
    precondition(covered==words.count)
    starts.append(UInt32(payload.count))
    var lattice=[UInt32(0x334c5959),UInt32(count)].withUnsafeBytes { Data($0) }
    appendOffsets(starts,to:&lattice)
    lattice.append(contentsOf:payload)
    let metadata:[UInt32]=[0x32535959,UInt32(lattice.count),UInt32(n),UInt32(e),UInt32(count),UInt32(cutoff)]
    var index=metadata.withUnsafeBytes { Data($0) }
    index.append(contentsOf:graph[24..<edges])
    arcs.withUnsafeBytes { index.append(contentsOf:$0) }
    overflow.map { UInt32($0) }.withUnsafeBytes { index.append(contentsOf:$0) }
    try lattice.write(to:folder.appendingPathComponent("Lattice.yyp"),options:.atomic)
    try index.write(to:folder.appendingPathComponent("Spelling.yyp"),options:.atomic)
    print("Shared pinyin index  \(count) spellings, \(lattice.count+index.count) bytes")
}
try packSentenceTables()
