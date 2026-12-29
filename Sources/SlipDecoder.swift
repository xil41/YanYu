import Foundation

// A reverse minimal deterministic automaton. State masks and prefix ranks
// identify the exact existing Lattice entry, without materializing a guessed
// spelling. Each walk admits one error; it rejoins the literal graph immediately.
final class SlipGraph {
    static let shared=SlipGraph()
    private let mapping:NSData
    private let graph:UnsafePointer<UInt32>, ranks:UnsafePointer<UInt32>
    private let root,limit,largeStart:Int
    let entryCount:Int
    let latticeBytes:Int
    private init?() {
        let file:URL
        if let url=Bundle.main.url(forResource:"Spelling",withExtension:"yyp"){file=url}
        else if Bundle.main.bundleURL.pathExtension != "app" {file=URL(fileURLWithPath:".build/tables/Spelling.yyp")}
        else{return nil}
        guard let data=try? NSData(contentsOf:file,options:.alwaysMapped),data.length>=36 else{return nil}
        let words=data.bytes.assumingMemoryBound(to:UInt32.self)
        guard words[0]==0x34535959 else{return nil}
        let n=Int(words[2]),size=Int(words[3]),m=Int(words[4]),big=Int(words[5]),last=Int(words[6])
        guard n>1,n<131072,big>=16,big<=8192,size>=8,size<2097152,size&3==0,last<size/4,m>0,
              data.length==36+size+4*(8192-big) else{return nil}
        mapping=data;latticeBytes=Int(words[1]);limit=size/4;root=last
        entryCount=m;largeStart=big
        ranks=words+8;graph=words+8+(8192-big)
    }
    @inline(__always) private func read(_ offset:Int) -> UInt32 {
        graph[offset]
    }
    @inline(__always) private func rank(_ arc:UInt32) -> Int {
        let r=Int(arc>>19)
        return r<largeStart ? r : Int(ranks[r-largeStart])
    }
    // Enumerate exact matches in increasing suffix length. A missing edge
    // rules out all longer matches ending here, including those beyond cuts.
    @inline(__always) func exact(_ input:[UInt8],_ end:Int,_ emit:(Int,Int)->Void) {
        guard end>0,end<=input.count else{return}
        var x=Cursor(state:root,rank:0)
        var i=end
        while i>0 && end-i<24 {
            i-=1
            if !step(&x,input[i]) {return}
            if read(x.state)&0x80000000 != 0 && x.rank<entryCount {emit(i,x.rank)}
        }
    }
    @inline(__always) func terminal(_ key:String) -> Int? {
        var x=Cursor(state:root,rank:0)
        for c in key.utf8.reversed() {if !step(&x,c) {return nil}}
        return read(x.state)&0x80000000 != 0 && x.rank<entryCount ? x.rank : nil
    }
    func lookup(_ input:[UInt8])->Int? {
        var x=Cursor(state:root,rank:0)
        for c in input.reversed() { if !step(&x,c) {return nil} }
        return read(x.state)&0x80000000 != 0 && x.rank<entryCount ? x.rank : nil
    }
    private struct Cursor {
        var state:Int
        var rank:Int
    }
    @inline(__always) private func step(_ cursor:inout Cursor,_ letter:UInt8)->Bool {
        guard (97...122).contains(letter) else{return false}
        let bit=UInt32(1) << (letter &- 97)
        let mask=read(cursor.state)
        guard bit & mask != 0 else{return false}
        let i=cursor.state+1+(mask & (bit-1)).nonzeroBitCount
        guard i<limit else{return false}
        let arc=read(i)
        cursor.rank += rank(arc)
        cursor.state=Int(arc&524287)
        return cursor.state<limit
    }

    private static let row:[Int]={
        let rows=["qwertyuiop","asdfghjkl","zxcvbnm"]
        return (97...122).map{ key in rows.firstIndex(where:{$0.utf8.contains(UInt8(key))})! }
    }()
    private static let neighbours:[UInt32] = {
        let keyboard=["qwertyuiop","asdfghjkl","zxcvbnm"].map{Array($0.utf8)}
        var a=[UInt32](repeating:0,count:26)
        for (y,row) in keyboard.enumerated(){
            for (x,c) in row.enumerated(){
                for r in max(0,y-1)...min(keyboard.count-1,y+1){
                    for j in keyboard[r].indices where abs(j-x)<=1 && keyboard[r][j] != c {
                        a[Int(c-97)] |= 1<<(keyboard[r][j]-97)
                    }
                }
            }
        }
        return a
    }()
    // The penalties are in the same units as lattice word and context scores.
    @inline(__always) private func follow(_ at:Cursor,_ letters:[UInt8],_ start:Int,_ end:Int,
        _ slip:Slip,_ penalty:Int,_ emit:(Int,Int,Slip,Int)->Void){
        var x=at,i=start
        while true {
            if read(x.state)&0x80000000 != 0 && i<end && x.rank<entryCount {
                emit(i,x.rank,slip,penalty)
            }
            if i==0 || end-i>=21 {return}
            i-=1
            if !step(&x,letters[i]){return}
        }
    }
    func enumerate(_ letters:[UInt8],end:Int,_ emit:(Int,Int,Slip,Int)->Void) {
        guard end>0,end<=letters.count else{return}
        var x=Cursor(state:root,rank:0)
        var i=end
        while true {
            let typed=i>0 ? letters[i-1]:0
            let last=i<end ? letters[i]:0
            let header=read(x.state)
            var mask=header&0x03ffffff
            // Consuming the set bits in order visits successive arcs. The
            // numeric rank is identical to step(), without a second mask
            // lookup and population count for each possible missing key.
            var arcIndex=x.state+1
            let near:UInt32=(97...122).contains(typed) ? Self.neighbours[Int(typed-97)]:0
            while mask != 0 {
                let offset=mask.trailingZeroBitCount
                mask &= mask-1
                let key=UInt8(offset+97)
                guard arcIndex<limit else{return}
                let arc=read(arcIndex)
                let base=rank(arc)
                arcIndex+=1
                let next=Cursor(state:Int(arc&524287),rank:x.rank+base)
                guard next.state<limit else{continue}
                // Missing letters may occur on either side of any syllable.
                if key != last {
                    let p:Int
                    switch key {
                    case 104,110,103: p=44  // h, n and g
                    case 97,101,105,111,117: p=50
                    default:p=62
                    }
                    follow(next,letters,i,end,Slip(kind:.omit,typed:0,intended:key),p,emit)
                }
                if near & (UInt32(1)<<offset) != 0 {
                    let sameRow=Self.row[Int(typed-97)]==Self.row[offset]
                    follow(next,letters,i-1,end,Slip(kind:.replace,typed:typed,intended:key),sameRow ? 55:62,emit)
                }
            }
            guard i>0,end-i<=20 else{return}
            if last != typed {
                let repeated=i>1 && letters[i-2]==typed
                follow(x,letters,i-1,end,Slip(kind:.extra,typed:typed,intended:0),repeated ? 18:64,emit)
            }
            if i>1,letters[i-2] != typed {
                var swapped=x
                if step(&swapped,letters[i-2]),step(&swapped,typed) {
                    follow(swapped,letters,i-2,end,Slip(kind:.swap,typed:letters[i-2],intended:typed),24,emit)
                }
            }
            i-=1
            if !step(&x,typed){return}
        }
    }
}

struct Repair {
    let text:String
    let edit:Slip
    let advantage:Int
    let context:Int
    let boost:Int
    let hasLiteral:Bool
    let priorMatch:Bool
}

@_silgen_name("yySuffixEdits") private func suffixEdits(_ graph:UnsafePointer<UInt32>,_ ranks:UnsafePointer<UInt32>,_ root:Int32,_ length:Int32,_ entries:Int32,_ big:Int32,_ key:UnsafePointer<UInt8>,_ end:Int32,_ starts:UnsafePointer<Int>,_ out:UnsafeMutablePointer<UInt64>)->Int32
extension SlipGraph {
    func edits(_ letters:[UInt8],end:Int,reachable:[Int],_ emit:(Int,Int,Slip,Int)->Void) {
        guard end>0 && end<=96 && end<=letters.count && reachable.count>end else{return}
        withUnsafeTemporaryAllocation(of:UInt64.self,capacity:128) { buf in
            let count=Int(suffixEdits(graph,ranks,Int32(root),Int32(limit),Int32(entryCount),Int32(largeStart),letters,Int32(end),reachable,buf.baseAddress!))
            if count<0 {enumerate(letters,end:end,emit);return}
            for i in 0..<count {
                let u=buf[i]
                let kind:Slip.Kind
                switch (u>>40)&3 {
                case 0:kind = .omit
                case 1:kind = .replace
                case 2:kind = .extra
                default:kind = .swap
                }
                let edit=Slip(kind:kind,typed:UInt8(truncatingIfNeeded:u>>42),intended:UInt8(truncatingIfNeeded:u>>50))
                emit(Int((u>>32)&255),Int(u&0xffffffff),edit,1+Int(u>>58))
            }
        }
    }
}
