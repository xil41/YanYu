import Foundation

/// A tiny, context-conditioned confusion model. Only differing fragments of
/// phonetic twins survive. A match is evaluated against the unmodified local
/// candidate, never recursively against a prediction.
final class CorrectionModel {
    // Short edits only, kept in memory for the current process. A temporary
    // keyed fingerprint binds each edit to the exact raw, local and preceding
    // text. These edits never enter the persistent homophone rule set.
    private struct AbbreviatedEdit {
        let key:Int, start:Int, count:Int, insertion:String, until:TimeInterval
    }
    private var abbreviatedEdits=[AbbreviatedEdit]()
    private func abbreviationKey(_ raw:String,_ local:String,_ preceding:String)->Int {
        var h=Hasher()
        h.combine(raw);h.combine(local);h.combine(preceding)
        return h.finalize()
    }
    @discardableResult func observeAbbreviated(raw:String,local:String,corrected:String,preceding:String)->Bool {
        guard enabled, (4...32).contains(raw.utf8.count),local != corrected,
              PinyinRanking.abbreviations(raw:raw,local:local,suggestions:[corrected],protected:false).first==corrected else{return false}
        let a=Array(local.utf16),b=Array(corrected.utf16)
        var start=0,suffix=0
        while start<min(a.count,b.count),a[start]==b[start] {start+=1}
        while suffix<min(a.count,b.count)-start,a[a.count-1-suffix]==b[b.count-1-suffix] {suffix+=1}
        guard start+suffix>0, a.count-start-suffix<=4,b.count-start-suffix<=4 else{return false}
        let key=abbreviationKey(raw,local,preceding)
        let replacement=String(decoding:b[start..<(b.count-suffix)],as:UTF16.self)
        abbreviatedEdits.removeAll{$0.key==key}
        if abbreviatedEdits.count>=48 {abbreviatedEdits.removeFirst()}
        abbreviatedEdits.append(AbbreviatedEdit(key:key,start:start,count:a.count-start-suffix,insertion:replacement,
                                               until:ProcessInfo.processInfo.systemUptime+600))
        return true
    }
    func abbreviatedSuggestion(raw:String,local:String,preceding:String)->String? {
        guard enabled,!abbreviatedEdits.isEmpty else{return nil}
        let key=abbreviationKey(raw,local,preceding)
        guard let e=abbreviatedEdits.last(where:{$0.key==key}),
              e.until>ProcessInfo.processInfo.systemUptime else{return nil}
        let a=Array(local.utf16),end=e.start+e.count
        guard end<=a.count else{return nil}
        let guess=String(decoding:a[..<e.start],as:UTF16.self)+e.insertion+String(decoding:a[end...],as:UTF16.self)
        return PinyinRanking.abbreviations(raw:raw,local:local,suggestions:[guess],protected:false).first
    }


    private struct Change: Codable, Equatable {
        var from, to:String
        var cues:[UInt32]
        var confidence:UInt8
    }
    private struct State:Codable {
        var version=1
        var salt:UInt32
        var rules:[Change]
    }
    private struct Item {
        let from:[UInt16], to:String, cues:[UInt32], weight:Int
    }
    private let store:CorrectionStore?
    private var state=State(salt:UInt32.random(in:1...UInt32.max),rules:[])
    private var index=[UInt16:[Item]]()
    private var recent=[Int]()
    private(set) var enabled=false
    private(set) var needsRepair=false
    private(set) var revision=0
    var count:Int{state.rules.count}
    static let limit=320

    init(store:CorrectionStore?=nil) {
        self.store=store
        guard let store,let bytes=store.load() else {return}
        guard let saved=try? JSONDecoder().decode(State.self,from:bytes),saved.version==1,
              saved.salt != 0,saved.rules.count<=Self.limit,
              saved.rules.allSatisfy({Self.valid($0)}) else {needsRepair=true;return}
        state=saved
        enabled=true
        rebuild()
    }

    @discardableResult func setEnabled(_ value:Bool)->Bool {
        if value {
            guard !enabled else{return true}
            guard !needsRepair, let bytes=try? JSONEncoder().encode(state),store?.enable(bytes) ?? true else{return false}
            enabled=true
        } else {
            guard store?.remove() ?? true else{return false}
            enabled=false;needsRepair=false
            state=State(salt:UInt32.random(in:1...UInt32.max),rules:[])
        }
        abbreviatedEdits.removeAll();recent.removeAll();rebuild()
        return true
    }
    @discardableResult func clear()->Bool {
        guard enabled else{return setEnabled(false)}
        let empty=State(salt:state.salt,rules:[])
        if let store {
            guard let bytes=try? JSONEncoder().encode(empty) else{return false}
            store.save(bytes)
            guard store.flush() else{return false}
        }
        abbreviatedEdits.removeAll()
        state=empty
        recent.removeAll()
        rebuild()
        return true
    }
    // Retain no text in the duplicate filter. Swift's hash seed changes on launch.
    func due(_ raw:String)->Bool {enabled && !recent.contains(raw.hashValue)}
    private func mark(_ raw:String){
        let h=raw.hashValue
        if !recent.contains(h) {
            if recent.count>=48 {recent.removeFirst()}
            recent.append(h)
        }
    }
    private func persist(){
        guard enabled,let store,let bytes=try? JSONEncoder().encode(state) else{return}
        store.save(bytes)
    }
    private func rebuild(){
        index.removeAll(keepingCapacity:true)
        revision &+= 1
        for r in state.rules {
            guard let key=r.from.utf16.first else {continue}
            index[key,default:[]].append(Item(from:Array(r.from.utf16),to:r.to,cues:r.cues,weight:Int(r.confidence)))
        }
    }
    private static func valid(_ r:Change)->Bool {
        guard (1...3).contains(r.from.utf16.count),(1...3).contains(r.to.utf16.count),
              r.from != r.to,r.cues.count==8,(1...4).contains(r.confidence),
              safe(r.from),safe(r.to),let a=PinyinForecast.spelling(r.from[...]),
              let b=PinyinForecast.spelling(r.to[...]) else{return false}
        return a==b
    }

    static func safe(_ s:String)->Bool {
        // Exact two- and three-scalar matches. The accepted range is all
        // basic Han, so these windows never split a surrogate or a cluster.
        var a:Unicode.Scalar="\0",b=a
        for c in s.unicodeScalars {
            guard (0x4e00...0x9fff).contains(c.value) else{return false}
            switch (a,b,c) {
            case (_,"密","码"), (_,"口","令"), (_,"密","钥"),
                 (_,"账","号"), (_,"令","牌"), (_,"秘","钥"),
                 (_,"私","钥"), ("验","证","码"), (_,"住","址"),
                 (_,"地","址"), (_,"邮","箱"), (_,"手","机"),
                 (_,"姓","名"), (_,"电","话"), (_,"银","行"),
                 (_,"卡","号"), ("身","份","证"), (_,"护","照"),
                 (_,"证","件"), ("安","全","码"), (_,"验","证"),
                 ("助","记","词"):
                return false
            default: break
            }
            a=b;b=c
        }
        return true
    }
    // Store directional fingerprints, not the adjacent characters. This is
    // data minimization, not encryption. Never expose the fingerprints to GPT.
    private func cues(_ a:[UInt16], _ lo:Int,_ hi:Int)->[UInt32] {
        func feature(_ i:Int,_ n:Int,_ kind:UInt32)->UInt32 {
            guard i>=0,i+n<=a.count else{return 0}
            var h=state.salt ^ (kind &* 0x9e3779b9)
            for j in i..<(i+n){h=(h ^ UInt32(a[j])) &* 16777619}
            h=(h ^ (h>>16)) &* 0x7feb352d
            return (h ^ (h>>15)) | 1
        }
        return [feature(lo-1,1,1),feature(hi,1,2),
                feature(lo-2,2,3),feature(hi,2,4),
                feature(lo-3,2,5),feature(hi+1,2,6),
                feature(lo-4,2,7),feature(hi+2,2,8)]
    }
    // Overlapping one- and two-character windows are correlated. Do not
    // promote a homophone on that weak evidence, even after repetitions.
    private static func supported(_ x:[UInt32],_ y:[UInt32])->Bool {
        if x==y {return true}
        func match(_ i:Int)->Bool {x[i] != 0 && x[i]==y[i]}
        let left=match(2) && match(0)
        let right=match(3) && match(1)
        return (left && right) || (left && match(4)) || (right && match(5))
    }
    private static func agreement(_ x:[UInt32],_ y:[UInt32])->Int {
        var score=0
        for j in 0..<8 where x[j] != 0 && x[j]==y[j] { score += j<2 ? 2 : j<4 ? 5 : 3 }
        return score
    }

    /// During observation, align equal syllables by their offset in the
    /// spelling. This also handles one syllable split into two local Hanzi.
    @discardableResult func observe(raw:String,local:String,corrected:String,accepted:Bool=false,preceding:String="")->Bool {
        guard enabled,(10...96).contains(raw.utf8.count),raw.utf8.allSatisfy({(97...122).contains($0)}),
              (5...32).contains(local.utf16.count), (5...32).contains(corrected.utf16.count),
              Self.safe(local),Self.safe(corrected),
              PinyinForecast.spelling(local[...])==raw,PinyinForecast.spelling(corrected[...])==raw else{return false}
        let history=Array(preceding.utf16.suffix(4))
        let a=Array(local.utf16),b=Array(corrected.utf16)
        let joined=history+a
        var i=0,j=0
        var changes=[(Int,Int,Int,Int)]()
        while i<a.count && j<b.count {
            if a[i]==b[j]{i+=1;j+=1;continue}
            var match:(Int,Int)?
            loop: for k in 1...min(3,a.count-i) {
                let left=String(decoding:a[i..<i+k],as:UTF16.self)
                for l in 1...min(3,b.count-j) {
                    let right=String(decoding:b[j..<j+l],as:UTF16.self)
                    if PinyinForecast.spelling(left[...])==PinyinForecast.spelling(right[...]) {match=(k,l);break loop}
                }
            }
            guard let (n,m)=match else{return false}
            if let last=changes.last,last.1==i,i+n-last.0<=3,j+m-last.2<=3 {
                changes[changes.count-1]=(last.0,i+n,last.2,j+m)
            }else{changes.append((i,i+n,j,j+m))}
            i+=n;j+=m
        }
        guard i==a.count,j==b.count,changes.count<=3,
              changes.reduce(0,{$0+$1.1-$1.0})<=max(2,a.count/2) else{return false}
        mark(raw)
        var changed=false
        // Contradictory confirmations withdraw matching old evidence. Do not
        // punish a different meaning in another context merely for homophony.
        if let prior=suggestion(raw:raw,local:local,preceding:preceding),prior != corrected {
            let n=state.rules.count
            let rules=state.rules
            state.rules=rules.filter { rule in
                guard local.contains(rule.from),!corrected.contains(rule.to) else{return true}
                let from=Array(rule.from.utf16)
                for pos in a.indices where a[pos]==from[0] && a[pos...].starts(with:from) {
                    let cc=self.cues(joined,history.count+pos,history.count+pos+from.count)
                    if Self.supported(rule.cues,cc) {return false}
                }
                return true
            }
            changed=state.rules.count != n
        }
        for (lo,hi,u,v) in changes {
            let old=String(decoding:a[lo..<hi],as:UTF16.self)
            let new=String(decoding:b[u..<v],as:UTF16.self)
            let unstable="不无否非没勿别未他她它的地得零一二三四五六七八九十百千万亿"
            guard !old.contains(where:unstable.contains),!new.contains(where:unstable.contains) else{continue}
            let context=cues(joined,history.count+lo,history.count+hi)
            var item=Change(from:old,to:new,cues:context,confidence:accepted ? 2:1)
            guard Self.valid(item) else{continue}
            if let pos=state.rules.firstIndex(where:{$0.from==old && $0.cues==context}){
                let prior=state.rules.remove(at:pos)
                if prior.to==new {item.confidence=min(4,prior.confidence+1)}
            }
            if state.rules.count>=Self.limit {state.rules.removeFirst()}
            state.rules.append(item)
            changed=true
        }
        if changed {rebuild();persist()}
        return changed
    }

    func suggestion(raw:String,local:String,preceding:String="")->String? {
        guard enabled,!index.isEmpty,raw.utf8.count<=96,local.utf8.count<=96,
              (raw.utf8.count>=10 && local.utf8.count>=15) ||
                 (raw.utf8.count>=4 && local.utf16.count>=2 && !preceding.isEmpty) else{return nil}
        // The usual miss needs no allocation, transliteration or I/O.
        guard local.utf16.contains(where:{index[$0] != nil}) else{return nil}
        let units=Array(local.utf16)
        let history=Array(preceding.utf16.suffix(4))
        let joined=history+units
        var edits=[(Int,Int,String)](),skip=0
        for i in units.indices where i>=skip {
            guard let group=index[units[i]] else {continue}
            var best=0,second=0,replacement="",span=0
            for r in group where units[i...].starts(with:r.from) {
                let ctx=cues(joined,history.count+i,history.count+i+r.from.count)
                // For corrections confirmed more than once, allow a
                // shifted surrounding phrase if a bigram on one side and
                // a distinct adjacent character on the other agree. Never
                // relax this for an unconfirmed background observation.
                let strict=Self.supported(r.cues,ctx)
                let supportedByBoth = r.weight>=3 && ctx[0] != 0 && ctx[1] != 0 &&
                    ctx[0]==r.cues[0] && ctx[1]==r.cues[1] &&
                    ((ctx[2] != 0 && ctx[2]==r.cues[2]) || (ctx[3] != 0 && ctx[3]==r.cues[3]))
                guard strict || supportedByBoth else{continue}
                let score=Self.agreement(r.cues,ctx) + (strict ? 4 : 0)
                let priority=score+min(2,r.weight-1)
                if priority>best {
                    if replacement != r.to {second=best}
                    best=priority;span=r.from.count;replacement=r.to
                } else if replacement != r.to {second=max(second,priority)}
            }
            if best>second+1 {
                edits.append((i,i+span,replacement))
                skip=i+span
            }
        }
        guard !edits.isEmpty,edits.count<=3,Self.safe(local),
              PinyinForecast.spelling(local[...])==raw else{return nil}
        var out="",start=0
        for (lo,hi,text) in edits {out+=String(decoding:units[start..<lo],as:UTF16.self);out+=text;start=hi}
        out+=String(decoding:units[start...],as:UTF16.self)
        return out
    }
}
