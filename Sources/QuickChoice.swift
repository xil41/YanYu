import Foundation

// One terminal lookup in the existing reverse spelling graph. Use the same
// quantized priors as the sentence decoder, without a second vocabulary.
extension SentenceDecoder {
    static func terminal(_ key:String,matching current:String)->(best:RareWords.Hit?,matched:Int) {
        guard key.utf8.count<=24,let t=model,let id=t.graph.terminal(key),id<t.count else{return (nil,0)}
        var p=t.at(id)
        let end=t.at(id+1)
        guard p>=0,p<end,end<=t.size else{return (nil,0)}
        var first:RareWords.Hit?
        var match=0
        var other:UInt64=0
        if current.utf8.count<=12 {
            for ch in current.utf16.reversed(){other=(other<<16)|UInt64(ch)}
        }
        while p+3<=end {
            let desc=t.descriptor(&p)
            let n=1+Int((desc>>8)&3),score=Int(desc&127)
            let bits=Int((desc>>56)&15),width=Int(desc>>60)
            guard (10...13).contains(bits),width>0,p+width<=end else{return (nil,0)}
            if first==nil || n*3==current.utf8.count {
                let mask=(UInt64(1) &<< bits) &- 1
                var code:UInt64=0,v=t.bytes.loadUnaligned(fromByteOffset:p,as:UInt64.self)
                for i in 0..<n {
                    code |= UInt64(t.symbols[Int(v&mask)]) &<< (16 &* i)
                    v &>>= bits
                }
                if first==nil && other==code {return (.init(text:current,score:score),score)}
                if first==nil {
                    let txt=withUnsafeBytes(of:code){ String(decoding:$0.bindMemory(to:UInt16.self).prefix(n),as:UTF16.self) }
                    first = .init(text:txt,score:score)
                }
                if n*3==current.utf8.count {
                    if other==code {match=score;break}
                }
            }
            p += width
        }
        return (first,match)
    }

    // Some corpora count a word only as a unit. If a user committed its
    // beginning separately, the transition table can no longer see it.
    static func joinedWord(_ prior:String,_ raw:String,_ choices:[PinyinCandidate])->Int? {
        let n=raw.utf8.count
        guard !prior.isEmpty,(2...10).contains(n),let top=choices.first,top.consumed==n,
              top.text.utf8.count<=9,raw.utf8.allSatisfy({(97...122).contains($0)}) else{return nil}
        var best=0,bestID=0,existing=0
        for m in 1...min(prior.count,3) {
            let suffix=prior.suffix(m)
            guard let py=PinyinForecast.spelling(suffix) else{break}
            let entry=terminal(py+raw,matching:String(suffix)+top.text)
            existing=max(existing,entry.matched)
            guard let hit=entry.best,hit.score>=52,hit.score>best,hit.text.hasPrefix(suffix) else{continue}
            let tail=hit.text.dropFirst(m)
            guard !tail.isEmpty,let i=choices.prefix(8).firstIndex(where:{$0.consumed==n && $0.text==tail}) else{continue}
            best=hit.score;bestID=i
        }
        guard bestID>0,best>=existing+12,!["的","吗","太","呢","啊","啦","呀","了"].contains(top.text),
              PinyinRanking.preservesMeaning(top.text,choices[bestID].text) else{return nil}
        return bestID
    }
}

enum QuickChoice {
    // Distinguish a complete lexical reading, a completion and a repair.
    // A shorter candidate never becomes a full-buffer commit by promotion.
    static func merge(_ raw:String,_ n:Int,_ engine:PinyinEngine,_ choices:inout [PinyinCandidate],
                      _ strongRepair:Bool) {
        guard let first=choices.first,n>=2,n<=20,first.text.utf8.count<=18,
              raw.utf8.allSatisfy({(97...122).contains($0)}),
              raw.utf8.contains(where:{$0==97 || $0==101 || $0==105 || $0==111 || $0==117 || $0==118}),
              first.text.utf8.allSatisfy({$0>=128}) else{return}
        let info=SentenceDecoder.terminal(raw,matching:first.text)
        let exactPrimary=info.matched>0 && first.consumed==n
        if exactPrimary && info.matched>=55 {return}
        let lookup=RareWords.lookup(raw)
        guard info.best != nil || lookup.exact != nil || lookup.tail != nil else{return}
        var exact=info.best
        if let more=lookup.exact, more.score > (exact?.score ?? -1) {exact=more}
        // Never let an unfinished continuation absorb a sentence-final particle.
        if first.text.utf8.count>=6,let c=first.text.utf16.last, c==0x5427 || c==0x561b || c==0x5417 || c==0x5462 ||
            c==0x5440 || c==0x5566 || c==0x554a || c==0x54e6 || c==0x5457 || c==0x4e86,
           let key=PinyinForecast.spelling(first.text.suffix(1)),raw.hasSuffix(key),first.text.utf8.count>3 {return}
        let standing=exactPrimary || (first.consumed==n && (first.text==lookup.exact?.text ||
            (first.text.utf8.count<=12 && engine.isWord(first.text,for:raw))))
        func offer(_ text:String,_ primary:Bool) {
            let slot=primary ? 0 : 1
            if let j=choices.firstIndex(where:{$0.text==text}) {
                if j<=slot || choices[j].consumed != n {return}
                choices.remove(at:j)
            }
            choices.insert(PinyinCandidate(text:text,consumed:n),at:min(slot,choices.count))
        }
        if let e=exact,e.score>=24,e.text.utf8.count>=3 {
            let multi=e.text.utf8.count>=6
            let prefer = !standing && !strongRepair && (e.score>=55 || (multi && n>=4 && e.score>=29))
            if prefer || (multi && !standing) {offer(e.text,prefer)}
            if standing || prefer || e.score>=43 {return}
        }
        guard !standing,let t=lookup.tail,t.score>=50,t.text != first.text else{return}
        let prefer = !strongRepair && n>=3 && t.score>=55 && (exact?.score ?? 0)<38 &&
            (t.text.utf8.count>=6 || n<=5) && first.text.utf8.count<=t.text.utf8.count+3
        offer(t.text,prefer)
    }
}
