import Foundation

/// Forward search with a shared read-only lexicon and a per-composition beam.
/// UTF-16 codes in the offline tables are restricted to basic Han characters.
final class SentenceDecoder {

    // A single directory lookup provides both character priors and the
    // column rank. Common columns use a bit mask and a population count.
    // The short, sorted tail and the missing-pair prior are unchanged.
    private final class Continuations {
        let map:NSData, rows:UnsafePointer<UInt64>, payload:UnsafeRawPointer
        let size:Int
        init?(){
            let url:URL
            if let u=Bundle.main.url(forResource:"Backoff",withExtension:"yyp"){url=u}
            else if Bundle.main.bundleURL.pathExtension != "app" {url=URL(fileURLWithPath:".build/tables/Backoff.yyp")}
            else {return nil}
            let start=8+8*0x5200
            guard let m=try? NSData(contentsOf:url,options:.alwaysMapped),
                  m.length==1312262,m.bytes.load(as:UInt32.self)==0x32504259,
                  m.bytes.load(fromByteOffset:4,as:UInt32.self)==UInt32(m.length) else{return nil}
            map=m;size=m.length-start
            rows=(m.bytes+8).assumingMemoryBound(to:UInt64.self)
            payload=m.bytes+start
        }
        @inline(__always) func pair(_ a:Int,_ b:Int)->Int {
            let r=a-0x4e00,s=b-0x4e00
            guard UInt(bitPattern:r)<0x5200,UInt(bitPattern:s)<0x5200 else{return 0}
            let left=rows[r],right=rows[s]
            let start=Int(left & 0x1fffff)
            let col=Int(right >> 35) & 8191,block=col>>6
            let blocks=Int(left >> 28) & 127
            var c=20
            if block<blocks {
                let offset=start+block*10
                guard offset+10<=size else{return 0}
                let mask=payload.loadUnaligned(fromByteOffset:offset,as:UInt64.self)
                let bit=UInt64(1) &<< col
                if mask & bit != 0 {
                    let base=Int(payload.loadUnaligned(fromByteOffset:offset+8,as:UInt16.self))
                    let i=start+base+(mask & (bit &- 1)).nonzeroBitCount
                    guard i<size else{return 0}
                    c=Int(payload.load(fromByteOffset:i,as:UInt8.self))
                }
            } else if col != 8191 {
                var width=Int(left >> 21) & 127
                if width>0 {
                    var low=start+blocks*10
                    guard low+width*3<=size else{return 0}
                    while width>1 {
                        let half=width>>1,mid=low+half*3
                        let next=Int(payload.loadUnaligned(fromByteOffset:mid,as:UInt16.self))
                        low=next<=b ? mid:low
                        width-=half
                    }
                    if Int(payload.loadUnaligned(fromByteOffset:low,as:UInt16.self))==b {
                        c=Int(payload.load(fromByteOffset:low+2,as:UInt8.self))
                    }
                }
            }
            let freq=Int((left>>48)&255)+Int((right>>48)&255)
            return (c*10-freq*4+214)/10
        }
    }
    private static let continuations=Continuations()
    final class Tables {
        let words: NSData, pairs: NSData, graph:SlipGraph
        let count:Int, relative:UnsafePointer<UInt8>, meta:UnsafePointer<UInt64>, symbols:UnsafePointer<UInt16>
        let offsets: UnsafePointer<UInt32>, bytes: UnsafeRawPointer, tags: UnsafeRawPointer, directory: UnsafeRawPointer, ranks16: UnsafeRawPointer, bankB:UnsafeRawPointer, bankC:UnsafeRawPointer, denseBase:UInt64
        let size:Int, cells:UInt64, salt:UInt64

        init?() {
            func data(_ name:String) -> NSData? {
                let url:URL
                if let file=Bundle.main.url(forResource:name,withExtension:"yyp") { url=file }
                else if Bundle.main.bundleURL.pathExtension != "app" {
                    url=URL(fileURLWithPath:".build/tables/\(name).yyp")
                } else { return nil }
                return try? NSData(contentsOf:url,options:.alwaysMapped)
            }
            guard let g=SlipGraph.shared else{return nil}
            guard let w=data("Lattice"),let p=data("Pairing"),w.length==g.latticeBytes,w.length>=16,p.length>20,
                  w.bytes.load(as:UInt32.self)==0x354c5959,
                  p.bytes.load(as:UInt32.self)==0x36524759 else { return nil }
            let span=Int(p.bytes.load(fromByteOffset:4,as:UInt32.self))
            let m=Int(w.bytes.load(fromByteOffset:4,as:UInt32.self))
            let pages=1+(m>>6),header=32784+pages*4+(m+1)
            let width=Int(w.bytes.load(fromByteOffset:12,as:UInt32.self))
            guard m>0,m==g.entryCount,width<0x1000000,w.length==header+width+8,
                  w.bytes.load(fromByteOffset:8,as:UInt32.self)==7 else{return nil}
            graph=g;count=m
            meta=(w.bytes+16).assumingMemoryBound(to:UInt64.self)
            symbols=(w.bytes+16400).assumingMemoryBound(to:UInt16.self)
            relative=(w.bytes+32784+pages*4).assumingMemoryBound(to:UInt8.self)
            let index=(w.bytes+32784).assumingMemoryBound(to:UInt32.self)
            let tagCount=Int(p.bytes.load(fromByteOffset:16,as:UInt32.self))
            let tagBase=20+10*((span+63)>>6)
            guard span>0,span<10_000_000,span==2818422,tagCount==7384174,p.length==tagBase+(3*tagCount+1)/2+2,
                  Int(index[0])+Int(relative[0])==512,Int(index[m>>6])+Int(relative[m])+(m&63)*7==width+512 else{return nil}
            words=w; pairs=p; offsets=index
            size=width;bytes=w.bytes+header;tags=p.bytes+tagBase;directory=p.bytes+20;denseBase=UInt64(tagCount-2*span)
            ranks16=directory+8*((span+63)>>6)
            bankB=tags+3*(tagCount-2*span)/2
            bankC=bankB+3*span/2
            cells=UInt64(span);salt=UInt64(p.bytes.load(fromByteOffset:8,as:UInt32.self))
        }

        // Small static XOR filter. A false positive may change a transition
        // score, but can never create a word or consume an unmatched spelling.
        @inline(__always) private func value(_ index:UInt64) -> UInt64 {
            let i=Int(truncatingIfNeeded:index)
            let row=i>>6
            let bits=directory.loadUnaligned(fromByteOffset:8 &* row,as:UInt64.self)
            let bit=UInt64(1) &<< i
            let pos=Int(ranks16.load(fromByteOffset:2 &* row,as:UInt16.self)) &+ ((row &* (row &+ 118478)) >> 12) &+ (bits & (bit &- 1)).nonzeroBitCount
            let word=tags.loadUnaligned(fromByteOffset:pos &+ (pos>>1),as:UInt16.self)
            return bits & bit == 0 ? 0 : UInt64(word &>> ((pos & 1)*4))
        }
        @inline(__always) private func dense(_ bank:UnsafeRawPointer,_ index:UInt64) -> UInt64 {
            let i=Int(truncatingIfNeeded:index)
            let word=bank.loadUnaligned(fromByteOffset:i &+ (i>>1),as:UInt16.self)
            return UInt64(word &>> ((i & 1)*4))
        }
        @inline(__always) func hint(_ context:UInt64) -> Int {
            var h=context &+ salt
            h=(h ^ (h>>30)) &* 0xbf58476d1ce4e5b9
            h=(h ^ (h>>27)) &* 0x94d049bb133111eb
            h ^= h>>31
            let a=((h & 0xffffffff) &* cells)>>32
            let b=(((h>>21) & 0xffffffff) &* cells)>>32
            let c=((((h>>42)|(h<<22)) & 0xffffffff) &* cells)>>32
            let key=h ^ (h>>15) ^ (h>>44)
            return Int((key ^ dense(bankB,b) ^ dense(bankC,c) ^ value(a)) & 4095)
        }

        // Check each cross-word pair and every 3/4-character window across
        // the boundary. Evidence from overlapping contexts is correlated.
        @inline(__always) func transition(_ left:UInt64, _ right:UInt64, _ length:Int) -> Int {
            let head=right >> ((length-1)*16)
            let two = hint(((left & 65535)<<16) | head)==2
            var tri=0
            if left>65535 {
                let q=hint(((left & 0xffffffff)<<16)|head)
                if q==3 || q==5 {tri=q}
            }
            if length>=2 && tri<5 {
                let q=hint(((left & 65535)<<32)|(right >> ((length-2)*16)))
                if q==3 || q==5 {tri=q}
            }
            var four=false
            if left>0xffffffff {four=hint((left<<16)|head)==6}
            if !four && length>=2 && left>65535 {
                four=hint((left<<32)|(right >> ((length-2)*16)))==6
            }
            if !four && length>=3 {four=hint((left<<48)|(right >> ((length-3)*16)))==6}
            return (four ? 80 : tri>0 ? tri*16 : two ? 22 : 0) + (two ? 11 : 0) + (tri>0 ? 11 : 0)
        }

        @inline(__always) func at(_ rank:Int)->Int {
            Int(offsets[rank>>6]) &+ Int(relative[rank]) &+ (rank&63) &* 7 &- 512
        }
        // Frequent words share 248 direct layout codes, with a two-byte escape for the rest.
        @inline(__always) func descriptor(_ p:inout Int) -> UInt64 {
            var k=Int(bytes.load(fromByteOffset:p,as:UInt8.self))
            p+=1
            if k>=248 {
                k=((k-248)<<8)+Int(bytes.load(fromByteOffset:p,as:UInt8.self))
                p+=1
            }
            return meta[k]
        }
        // The table is padded by eight bytes. Store the first symbol at the
        // low end and assemble the same big-endian UTF-16 key as the beam.
        @inline(__always) func word(_ payload:UInt64,_ width:Int,_ n:Int)->UInt64 {
            let mask=(UInt64(1) &<< width) &- 1
            var v=payload, key:UInt64=0
            for _ in 0..<n {
                key=(key &<< 16) | UInt64(symbols[Int(v & mask)])
                v &>>= width
            }
            return key
        }
    }
    // Selectional preferences for closely competing verbs. Compare their
    // suffixes so that a longer dictionary entry does not hide the verb.
    private static let objects:[UInt64:(prefer:UInt64,avoid:UInt64)] = {
        func code(_ w:String) -> UInt64 {w.utf16.reduce(0){$0<<16|UInt64($1)}}
        var result=[UInt64:(UInt64,UInt64)]()
        func add(_ yes:String,_ no:String,_ words:String) {
            for word in words.split(separator:" ") {
                result[code(String(word))]=(code(yes),code(no))
            }
        }
        add("受到","收到","影响 打击 冲击 限制 批评 表扬 处罚 鼓励 重视 启发 支持 关注 质疑 威胁 伤害 感染 吸引 欢迎 认可 保护 约束 阻碍 惩罚 压力 干扰")
        add("收到","受到","消息 通知 申请 信件 文件 快递 短信 包裹 反馈 订单 款项 礼物 邀请 回复 邮件 附件")
        return result
    }()
    // Resolve competing boundaries using grammatical roles, not the
    // length of a pinyin chunk. Lexical classes are read only once.
    private static let discourse:[UInt64:UInt16] = {
        var map=[UInt64:UInt16]()
        func group(_ bit:UInt16,_ text:String) {
            for w in text.split(separator:" "){
                map[w.utf16.reduce(0){$0<<16|UInt64($1)},default:0] |= bit
            }
        }
        group(1,"是 为 到 从 在 有 没有 还有 周末 明天 今天 后天 上午 下午 早上 晚上 周一 周二 周三 周四 周五 周六 周日 昨天 下周")
        group(2,"星期 周 礼拜 号 月 年 季度 点 天 几号 什么时候 几点 哪天 几时 何时 多久 几")
        group(4,"着 们 了 过 得 呢 啊 吗 呗 嘛 地")
        group(8,"去 来 跑 回 走 出 送 看 见 试 找 读 查 写 做 买 吃 约 带 交 坐 拿 打 寄 换 订 借 取 拍 开 上 下")
        group(16,"趟 次 声 份 位 遍 张 场 下 套 会儿 一下 一趟 一遍 一次 个 封")
        group(32,"快递 超市 商场 学校 公司 商店 旅馆 医院 银行 车站 机场 图书馆 办公室 餐厅 公园 饭店 书店 市场 邮局 实验室")
        group(64,"还 也 已经 能 要 又 就 仍 都 先 别 在 很 有点 快 更 太 比较 才 那么 这么 不 早就 一直")
        group(128,"订 定 确认 预订 预约 取消 付款 买 处理 检查 修改 讨论 核对 完成 保存 发送 回复 接 收 预定 支付 退 改签")
        group(256,"订单 申请 商品 数据 实验 机票 合同 邮件 清单 报告 工作 方案 车票 计划 消息 通知 文件 结果 文档 酒店 餐厅 账单 发票")
        group(512,"我 你 他 她 我们 大家 咱们 他们 刚才 今天 已经 差点 又 是 不好意思 抱歉 对不起")
        group(1024,"晚了 迟到 晚点 早到 迟了 来晚 来迟 耽误 忘记 忘了 来不及 遗漏 误会")
        group(2048,"哪里 哪儿 哪边 哪个 哪家 什么 哪天 哪位 多远 多大 多长 多高 多少")
        group(4096,"放在 放 到 在 位于 属于 算在 存在 写在 放到 去 走到 搬到 寄到 选 选择 需要 买 要 是")
        group(8192,"电视 手机 电脑 平板 机器 设备 屏幕 耳机 汽车 电池 充电器 显示器 打印机 仪器 相机 冰箱 空调 风扇 路由器 服务器 机器人 电梯 洗衣机")
        group(16384,"充电 没电 断电 开机 关机 没电了 坏了 失灵 死机 断网 没网 重启 更新 卡住 充满 修理 维修 发热")
        group(32768,"这 那 这些 那些 那里 这里 你 我 他 她 我们 大家 这个 那个 他们 哪儿 谁 什么 哪里")
        return map
    }()
    // One inexpensive bit test screens unclassified words before
    // probing the Swift dictionary. The exact key still decides every hit.
    private static let roleSlots:[UInt64] = {
        var bits=[UInt64](repeating:0,count:64)
        for key in discourse.keys {
            let slot=Int((key &* 0x9e3779b97f4a7c15) >> 52)
            bits[slot >> 6] |= UInt64(1) &<< slot
        }
        return bits
    }()
    @inline(__always) private static func classBits(_ key:UInt64)->UInt16 {
        let slot=Int((key &* 0x9e3779b97f4a7c15) >> 52)
        guard (roleSlots[slot >> 6] & (UInt64(1) &<< slot)) != 0 else{return 0}
        return discourse[key] ?? 0
    }
    static let model=Tables()

    // Reuse both mappings and the same continuation statistics. The two
    // owners are lifetime statics. No additional mapping is created here.
    fileprivate static func abbreviatedModel(_ lex:NSData,_ tiny:NSData) -> OpaquePointer? {
        guard let words=model, let continuation=continuations,
              words.pairs.length==11516663, words.cells==2818422, words.denseBase==1747330,
              continuation.map.length==1312262 else { return nil }
        let result=loadLM(lex.bytes,words.pairs.bytes,continuation.map.bytes,tiny.bytes)
        if let grammar=Nova.dialogueTable {attachDialogue(result,grammar.bytes,grammar.length)}
        if let prior=Nova.jpTable {attachDegree(result,prior.bytes,prior.length)}
        if let terms=Nova.termTable {attachTerms(result,terms.bytes,terms.length)}
        if let links=Nova.linkTable { attachLinks(result,links.bytes,links.length) }
        return result
    }

    // Recover the same subject bits as the beam, from words the user actually
    // committed. The table is indexed by reversed Pinyin, not by Hanzi.
    private static func topic(_ text:Substring)->UInt32 {
        guard let t=model,let key=PinyinForecast.spelling(text) else{return 0}
        let input=Array(key.utf8)
        guard let group=t.graph.lookup(input),group<t.count else{return 0}
        let stop=t.at(group+1)
        guard stop<=t.size else{return 0}
        var p=t.at(group)
        guard p>=0 else{return 0}
        while p+3<=stop {
            let entry=t.descriptor(&p)
            let n=1+Int((entry>>8)&3)
            let bits=UInt32(truncatingIfNeeded:entry>>24)
            let width=Int((entry >> 56)&15),next=p+Int(entry>>60)
            guard width>=10,width<=13,next>p,next<=stop else{return 0}
            if bits != 0 && n==text.utf16.count {
                let key=t.word(t.bytes.loadUnaligned(fromByteOffset:p,as:UInt64.self),width,n)
                if text.utf16.reduce(UInt64(0),{($0<<16)|UInt64($1)})==key {return bits}
            }
            p=next
        }
        return 0
    }
    static func topicMask(_ text:String)->UInt32 {
        // Per commit only. Ignore isolated characters and fall back if the
        // passage is so diverse that the subject offers little information.
        var bits:UInt32=0
        var rest=text[...]
        while rest.utf16.count>=2 {
            bits |= topic(rest.prefix(2))
            if rest.utf16.count>=3 {bits |= topic(rest.prefix(3))}
            rest=rest.dropFirst()
        }
        return bits.nonzeroBitCount>9 ? 0:bits
    }
    private struct Node {
        var word:UInt64=0
        var tail:UInt64=0
        var cost:Int=0
        var parent:Int = -1
        var flags:Int=0
        var subjects:UInt32=0
        var field:Bool=false
        var domains:UInt64=0
        var syntax:UInt16=0
        var slip:Slip?
        var evidence:Int=0
        var boost:Int=0
        var edited:UInt64=0
        var adjacent:Bool=false
        var priorMatch:Bool=false
    }
    // Direct-mapped, 256 bytes per active decoder. A slot holds an immutable
    // dictionary record offset and its exact signed intra-word contribution.
    // No text, neighbouring words or learned scores are ever cached here.
    private var intrinsic=[UInt32]()
    @inline(__always) private func fixedCredit(_ id:Int,_ word:UInt64,_ n:Int,_ lm:Continuations)->Int {
        let slot=(id ^ (id >> 6)) & 63
        let token=UInt32(truncatingIfNeeded:id) &<< 8
        if intrinsic.isEmpty {intrinsic=[UInt32](repeating:0,count:64)}
        let entry=intrinsic[slot]
        // The index is the positive byte position after a descriptor.
        // The loader checks that the whole payload fits in the 24-bit key.
        if entry & 0xffffff00 == token {return Int(Int8(truncatingIfNeeded:entry))}
        var sum=0,u=word
        for _ in 1..<n {
            sum+=34*lm.pair(Int((u>>16)&65535),Int(u&65535))/100
            u >>= 16
        }
        if (-128...127).contains(sum) {
            intrinsic[slot]=token|UInt32(UInt8(truncatingIfNeeded:sum))
        }
        return sum
    }
    private var raw=[UInt8]()
    private var leftEdge:UInt64=0
    private var priorTopics:UInt32=0
    private var pool=[Node()]
    private var boundaries=[0,1]

    // An edit path first links into the exact beam, then uses negative
    // backpointers. No approximate reading can evict a literal predecessor.
    private var alternatives=[Node]()
    private var cuts=[0,0]
    private var contextFields:UInt64=0
    private var historyRevision=0
    private var activeHistory:TypoHistory?

    func reset() {
        alternatives.removeAll(keepingCapacity:true)
        cuts=[0,0]
        contextFields=0
        activeHistory=nil
        // Forget all entries at the composition boundary. Reuse the
        // tiny allocation only if this decoder has needed it before.
        if !intrinsic.isEmpty {
            intrinsic.withUnsafeMutableBufferPointer { slots in
                slots.baseAddress?.update(repeating:0,count:slots.count)
            }
        }
        leftEdge=0;priorTopics=0
        raw.removeAll(keepingCapacity:true)
        if pool.count>1 {pool.removeLast(pool.count-1)}
        if boundaries.count>2 {boundaries.removeLast(boundaries.count-2)}
    }

    // Codepoints fit in UInt16. Only the winning paths need String storage.
    private func render(_ at:Int) -> String {
        // At most 96 key positions with four BMP characters per arc.
        // Backfill once so there is no heap array or reverse operation.
        withUnsafeTemporaryAllocation(of:UInt8.self,capacity:96*4*3) { data in
            var i=at, j=data.count
            while i != 0 {
                let current=i<0 ? alternatives[-1-i] : pool[i]
                var word=current.word
                while word>0 {
                    j-=3
                    data[j] = 0xe0 | UInt8((word>>12)&15)
                    data[j+1] = 0x80 | UInt8((word>>6)&63)
                    data[j+2] = 0x80 | UInt8(word&63)
                    word >>= 16
                }
                i=current.parent
            }
            return String(decoding:data[j...],as:UTF8.self)
        }
    }

    @inline(__always) private static func insert(_ item:Node, from first:Int, in pool:inout [Node], width:Int=6) {
        var pos=pool.count
        if pos-first==width && pool[pos-1].cost>=item.cost {return}
        for j in first..<pos where pool[j].tail==item.tail && pool[j].subjects==item.subjects {
            if pool[j].cost>=item.cost {return}
            pos=j
            break
        }
        if pos==pool.count {
            if pos-first<width {pool.append(item)} else {pos-=1}
        }
        while pos>first && pool[pos-1].cost<item.cost {
            pool[pos]=pool[pos-1]
            pos-=1
        }
        pool[pos]=item
    }

    // All transitions, including the words on the right of a slip, use the
    // same lexical, grammatical and co-occurrence scores as the literal path.
    private func expand(_ t:Tables,_ group:Int,_ start:Int,_ first:Int,_ lo:Int,_ hi:Int,
                        continuing:Bool=false,edit:Slip?=nil,penalty:Int=0,boost:Int=0) {
        guard group<t.count else{return}
        let stop=t.at(group+1)
        guard stop<=t.size else{return}
        var p=t.at(group)
        // Standalone short words keep their third homophone. In a
        // sentence only the two leading readings enter the repair beam.
        var remaining=edit==nil ? 255 : (start==0 ? 3 : 2)
        guard p>=0 else{return}
        while p+3<=stop && remaining>0 {
            remaining-=1
            let desc=t.descriptor(&p)
            let entry=Int(desc & 65535)
            let flags=Int((desc>>16)&255) | ((entry>>10)<<8)
            let n=1+((entry>>8)&3)
            let subjects=UInt32(truncatingIfNeeded:desc>>24)
            let width=Int((desc>>56)&15),size=Int(desc>>60)
            guard width>=10,width<=13,size>0,p+size<=stop else{break}
            let packed=t.bytes.loadUnaligned(fromByteOffset:p,as:UInt64.self)
            let word=t.word(packed,width,n)
            p+=size
            let term=flags&1 != 0
            var base=(entry & 127)*2-336-(n==1 && Self.continuations==nil ? 16 : 0)
            if start==0 && flags&64 != 0 {base+=45}
            if term {base+=11}
            if subjects != 0 && n>1 {base+=14}
            if flags&8192 != 0 {base+=32}
            if start==0 && flags&4 != 0 {base+=14}
            let domain=n>1 ? SemanticFields.word(word) : 0
            let role=Self.classBits(word)
            if start==0 && leftEdge==0 {
                if role&4 != 0 {base-=55}
                if role&32768 != 0 {base+=14}
            }
            let head=Int(word >> ((n-1)*16))
            if n>1, let lm=Self.continuations {
                if entry&127>=65 {base+=Int(Int8(truncatingIfNeeded:packed &>> ((size &- 1) &* 8)))}
                else {
                    base+=fixedCredit(p-size,word,n,lm)
                }
            }
            var lastChar = -1, cached = 0
            for i in lo..<hi {
                let left=continuing ? alternatives[i] : pool[i]
                var score=left.cost+base
                var join=0
                if start==0 && priorTopics & subjects != 0 { score+=48 }
                if start==0 && leftEdge != 0 {
                    join=t.transition(leftEdge,word,n)
                    score+=join*3/4
                }
                if start>0 {
                    join=t.transition(left.tail,word,n)
                    if let lm=Self.continuations {
                        // Paths at the same syllable often end in the same Hanzi.
                        let last=Int(left.tail&65535)
                        if last != lastChar {
                            lastChar=last
                            cached=48*lm.pair(last,head)/100
                        }
                        score+=join*70/100+cached
                    } else {score+=join}
                    // Classifier and predicate cues also apply when the
                    // previous dictionary edge contains its own determiner.
                    if role != 0 {
                        let prev=left.syntax
                        if role&8192 != 0 && left.tail&65535==0x53f0 {score+=76} // 台
                        if role&16384 != 0 && prev&8192 != 0 {score+=52}
                        if role&32 != 0 && left.tail&65535==0x8d9f {score+=55} // 趟
                        if role&32768 != 0 && left.tail&65535==0x662f {score+=8}
                        if role&2 != 0 && (prev&3 != 0 || left.flags&32 != 0) {score+=35}
                        if role&16 != 0 && prev&8 != 0 {score+=54}
                        if role&32 != 0 && prev&16 != 0 {score+=42}
                        if role&128 != 0 && prev&64 != 0 {score+=21}
                        if role&256 != 0 && prev&128 != 0 {score+=34}
                        if role&1024 != 0 && prev&512 != 0 {score+=32}
                        if role&2048 != 0 && prev&4096 != 0 {score+=18}
                    }
                    if flags&8 != 0 && left.flags&16 != 0 {score+=41}
                    if flags&4 != 0 && left.flags&2 != 0 {score+=17}
                    if term && left.field {score+=46}
                    if left.subjects & subjects != 0 && left.word != word {score+=76}
                    if flags&256 != 0 && left.flags&32 != 0 {score+=82}
                    if flags&1024 != 0 && left.flags&2048 != 0 {score+=86}
                    if flags&8192 != 0 && left.flags&4 != 0 {score+=39}
                    if word==0x518d && left.flags&4096 != 0 {score+=39} // 再
                    if word==0x5728 && left.flags&4096 != 0 {score-=6}  // 在
                    if flags&4 != 0 && left.word==0x518d {score+=32}
                    if flags&4 != 0 && left.flags&512 != 0 {score+=8}
                    if n==2 && left.tail & 65535 == 0x5230, let pair=Self.objects[word] {
                        let verb=left.tail & 0xffffffff
                        if verb==pair.prefer {score+=88}
                        if verb==pair.avoid {score-=88}
                    }
                    if flags&8192 != 0 && left.word==0x4ea4 {score+=55} // 交 + object
                    if flags&128 != 0 && n==1 && left.word==0x56de6765 {score+=27}
                    if word==0x4f1a && left.flags&512 != 0 {score-=22}
                    if flags&4 != 0 && left.flags&1 != 0 && word==0x53d6 {score+=32} // 取
                    if flags&128 != 0 && left.flags&128 != 0 {score-=12}
                    // Interrogatives after a copula are more likely than
                    // a demonstrative in otherwise ambiguous questions.
                    if left.tail & 65535 == 0x662f && word >> ((n-1)*16) == 0x54ea {score+=32}
                    if left.flags&32 != 0 && word==0x518d {score+=12}
                    if left.tail & 65535==0x628a && term {score+=25}
                }
                let tail=((left.tail << (n*16)) | word) & 0xffffffffffff
                var item=Node(word:word,tail:tail,cost:score,parent:continuing ? -1-i : i,flags:flags,
                              subjects:left.subjects | subjects,field:left.field || term,domains:left.domains | domain,syntax:role)
                if let edit {
                    let matches=domain & (contextFields | left.domains) != 0
                    let topical=subjects & (priorTopics | left.subjects) != 0 && n>1
                    item.cost += boost-penalty + (matches ? 118 : topical ? 34 : 0)
                    item.slip=edit
                    item.boost=boost
                    item.priorMatch=domain & contextFields != 0
                    item.evidence=max(join,matches ? 134 : topical ? 74 : 0)
                    item.edited=domain
                    item.adjacent=true
                } else if continuing {
                    item.slip=left.slip
                    item.priorMatch=left.priorMatch
                    item.edited=left.edited
                    item.boost=left.boost
                    item.evidence=max(left.evidence,left.adjacent ? join : 0)
                    if domain & left.edited != 0 && word != left.word && left.evidence<134 {
                        item.cost+=118
                        item.evidence=134
                        item.edited=0
                    }
                } else {
                    Self.insert(item,from:first,in:&pool)
                    continue
                }
                Self.insert(item,from:first,in:&alternatives,width:3)
            }
        }
    }

    private func extend(_ t:Tables,_ letters:[UInt8],_ end:Int,repairing:Bool=false) {
        let first=repairing ? alternatives.count : pool.count
        t.graph.exact(letters,end) { start,group in
            let lo=repairing ? cuts[start] : boundaries[start]
            let hi=repairing ? cuts[start+1] : boundaries[start+1]
            if hi>lo {expand(t,group,start,first,lo,hi,continuing:repairing)}
        }
        if !repairing {boundaries.append(pool.count);return}
        t.graph.edits(letters,end:end,reachable:boundaries) { start,group,edit,penalty in
            let lo=boundaries[start]
            // Spend the second predecessor only on a close ambiguity.
            // A strong literal prefix already survives in the separate beam.
            let end=boundaries[start+1]
            let hi = end>lo+1 && pool[lo].cost-pool[lo+1].cost<20 ? lo+2:min(end,lo+1)
            guard lo<hi,group<t.count else{return}
            expand(t,group,start,first,lo,hi,edit:edit,penalty:penalty,boost:activeHistory?.bonus(edit) ?? 0)
        }
        cuts.append(alternatives.count)
    }

    // Reuse the same scores across the commit boundary. The left context
    // never appears in the decoded text or in any remote input.
    static func boundary(_ text:String)->UInt64 {
        var code:UInt64=0
        for u in text.utf16.suffix(3) {
            if u<0x4e00 || u>0x9fff {code=0}
            else {code=(code<<16)|UInt64(u)}
        }
        return code
    }
    // Compare the actual output strings, irrespective of the beam's preferred
    // segmentation. A known phrase shouldn't lose to a different spelling just
    // because that spelling happened to use fewer dictionary edges.
    static func connection(_ text:String,after left:UInt64)->Int {
        guard left != 0,let t=model else{return 0}
        var head:UInt64=0,n=0
        for u in text.utf16.prefix(3){head=(head<<16)|UInt64(u);n+=1}
        return n==0 ? 0:t.transition(left,head,n)
    }

    // A useful local correction connects an isolated character to its
    // neighbours. Contrast *both* readings at the same positions. A single
    // frequent word elsewhere in the sentence cannot satisfy this test.
    static func bridgesGap(_ original:String,_ suggestion:String,left:UInt64)->Bool {
        guard let t=model,original.utf16.count==suggestion.utf16.count else{return false}
        let a=Array(original.utf16),b=Array(suggestion.utf16)
        guard let i=a.indices.first(where:{a[$0] != b[$0]}),
              a[(i+1)...].elementsEqual(b[(i+1)...]) else{return false}
        var prefix=left
        for c in a[..<i]{prefix=(prefix<<16)|UInt64(c)}
        let count=min(3,a.count-i-1)
        var right:UInt64=0
        for k in 0..<count {right=(right<<16)|UInt64(a[i+1+k])}
        func links(_ c:UInt16)->(Int,Int) {
            let prev=(prefix<<16)|UInt64(c)
            let before=prefix==0 ? 0 : t.transition(prefix,UInt64(c),1)
            let after=count==0 ? 0 : t.transition(prev,right,count)
            return (before,after)
        }
        let old=links(a[i]),new=links(b[i])
        if max(old.0,old.1)<33 && new.0+new.1>=100 {return true}
        // Test the boundary immediately before the changed compound as
        // well, e.g. a verb selecting a two-character object. Both readings
        // can be well-formed internally.
        if i>=2 || (i>0 && left != 0) {
            let history=prefix>>16,initial=(prefix&65535)<<16
            let positive=t.transition(history,initial|UInt64(b[i]),2)
            let negative=t.transition(history,initial|UInt64(a[i]),2)
            return positive>=90 && negative<33 && new.0+new.1>old.0+old.1
        }
        return false
    }

    static func cohesion(_ text:String, after left:UInt64)->Int {
        guard let t=model else{return 0}
        var score=0,tail=left
        for unit in text.utf16 {
            if tail != 0 {score+=t.transition(tail,UInt64(unit),1)}
            tail=(tail<<16|UInt64(unit)) & 0xffffffffffff
        }
        return score
    }

    // A matching suffix is not evidence for a homophone earlier in the
    // sentence. Contrast the two readings at each changed run, including
    // the edges to unchanged characters and to the same editor's history.
    // This runs only on a conflicting speculative response, never on Space.
    static func supportsForecast(_ local:String, _ proposed:String, left:UInt64, extending:Bool=false) -> Bool {
        guard let t=model,let lm=continuations else{return false}
        let old=Array(local.utf16),new=Array(proposed.utf16)
        guard old.count==new.count,(3...32).contains(old.count) else{return false}
        // Candidate and local output already match the typed reading.
        // Score only the contrasting region. Never credit arbitrary words
        // in the unchanged suffix. Multiple distant changes have to be
        // considered jointly, not rejected by one rare name.
        guard let lo=old.indices.first(where:{old[$0] != new[$0]}) else{return true}
        var end=old.count
        while end>lo && old[end-1]==new[end-1] {end-=1}
        func links(_ text:[UInt16])->(chain:Int,pair:Int) {
            var history=left,chain=0,pair=0
            for i in 0..<min(end+1,text.count) {
                let unit=UInt64(text[i])
                if i>=lo,history != 0 {
                    chain += t.transition(history,unit,1)
                    pair += lm.pair(Int(history & 65535),Int(unit))
                }
                history=(history<<16|unit) & 0xffffffffffff
            }
            return (chain,pair)
        }
        func word(_ text:[UInt16])->Int {
            var score=0
            // Use the strongest overlapping word only. Include cross-word
            // cuts; ignore any unchanged interval within a multi-edit span.
            let focus=extending ? end-1:lo
            for i in max(0,focus-3)..<end {
                let stop=min(text.count,i+4), start=max(i+2,focus+1)
                if start>stop {continue}
                for j in start...stop {
                    if old[i..<j].elementsEqual(new[i..<j]) {continue}
                    let w=String(decoding:text[i..<j],as:UTF16.self)
                    guard let key=PinyinForecast.spelling(w[...]) else {continue}
                    let prior=terminal(key,matching:w).matched
                    if prior>0 {score=max(score,prior+(j-i-2)*12)}
                    else if let rare=RareWords.lookup(key).exact,rare.text==w {
                        score=max(score,rare.score)
                    }
                }
            }
            return score
        }
        let a=links(old),b=links(new)
        if extending {
            // Without the two matching characters at a join we require
            // *positive* evidence. Do not accept an arbitrary homophone
            // merely because its spelling was verified by a partial call.
            let gain=(b.chain-a.chain)+(b.pair-a.pair)
            // An independently verified compound at the junction can
            // resolve a different segmentation, even if its frequency is
            // lower than the original reading. An isolated edit still
            // needs corroboration on both sides.
            let after=word(new)
            if end-lo>1 && after>=48 {return true}
            if gain < 0 {return false}
            let before=word(old)
            return (after>0 && before==0 && gain+after>=64)
                || (after>0 && gain>=64 && after>=before)
                || (b.chain>=80 && a.chain==0 && gain>=96)
        }
        guard a.chain>=b.chain,a.pair>b.pair else {return true}
        // Adjacency is normalised against character frequency. Only a
        // marked degradation to an unattested reading justifies a veto.
        let isolated=end==lo+1 && a.pair >= -32 && b.pair <= -60 && a.pair-b.pair>=48
        let loss=(a.chain-b.chain)+(a.pair-b.pair)
        if !isolated && (a.chain<33 || loss<40) {return true}
        if word(new)>0 {return true}
        if isolated {return false}
        let known=word(old)
        return known<72 || loss+known<176
    }

    static func preferShort(_ left:UInt64,raw:String,choices:[PinyinCandidate])->Int? {
        guard left != 0,raw.utf8.count<=12,let t=model,
              let first=choices.first,first.consumed==raw.utf8.count else{return nil}
        let n=first.text.utf8.count
        guard n==3 || n==6 || n==9 else{return nil}
        var best=0,at:Int?
        for (i,v) in choices.prefix(8).enumerated() where v.consumed==first.consumed && v.text.utf8.count==n {
            let right=boundary(v.text)
            guard right != 0 else{continue}
            let score=t.transition(left,right,n/3)
            if i==0 {best=score+36}
            else if score>best && score>=58 {best=score;at=i}
        }
        return at
    }
    static func contextualChoice(_ ctx:CommitContext,raw:String,choices:[PinyinCandidate])->Int? {
        guard !ctx.isEmpty,let model, let first=choices.first,
              first.consumed==raw.utf8.count,choices.count>1 else{return nil}
        let left=boundary(ctx.tail)
        let len=first.text.utf16.count
        guard (1...24).contains(len) else{return nil}
        var best=0,candidate:Int?
        // Compare full readings only. Even earlier evidence never consumes
        // new letters or bypasses the user dictionary.
        for (j,item) in choices.prefix(10).enumerated() {
            guard item.consumed==first.consumed,item.text.utf16.count==len else{continue}
            let head=item.text.prefix(3)
            let edge=boundary(String(head))
            guard edge != 0 else{continue}
            let score=left==0 ? 0 : model.transition(left,edge,head.utf16.count)
            let matches=ctx.topics != 0 && len>=2 && topic(item.text.prefix(2)) & ctx.topics != 0
            let repeated=len>=2 && ctx.tail.contains(item.text.prefix(min(len,3)))
            let value=score+(matches ? 52:0)+(repeated ? 56:0)
            if j==0 {best=value+40}
            else if value>best && value>=52 && PinyinForecast.spelling(item.text[...])==raw {
                candidate=j;best=value
            }
        }
        return candidate
    }
    private func advance(_ t:Tables,_ letters:[UInt8],_ previous:UInt64,_ topics:UInt32) {
        if leftEdge != previous || priorTopics != topics {reset();leftEdge=previous;priorTopics=topics}
        // Rewind only the changed suffix on deletion, selection or a mid-word edit.
        var keep=min(raw.count,letters.count)
        for i in 0..<keep where raw[i] != letters[i] {keep=i;break}
        if raw.count>keep {
            if cuts.count>keep+2 {
                alternatives.removeLast(alternatives.count-cuts[keep+1])
                cuts.removeLast(cuts.count-keep-2)
            }
            pool.removeLast(pool.count-boundaries[keep+1])
            boundaries.removeLast(raw.count-keep)
        }
        for i in keep..<letters.count {extend(t,letters,i+1)}
        raw=letters
    }

    func repairs(_ keys:[UInt8], previous:UInt64, topics:UInt32, fields:UInt64,
                 history:TypoHistory?)->[Repair] {
        guard (3...96).contains(keys.count) else{return []}
        // Every accepted literal in Spelling has <= 0 excess. This is additive
        // over paths. One substitution can change it by at most two, while a
        // deletion, insertion or swap cannot do better. A later vowel or edit
        // still calls advance with the whole updated buffer.
        var excess=0
        for c in keys {
            switch c {
            case 97,101,105,111,117,118:excess-=1
            case 110,103,104,109:break
            case 97...122:excess+=1
            default:return []
            }
        }
        guard excess<=2,let t=Self.model,let graph=SlipGraph.shared,graph.latticeBytes==t.words.length else{return []}
        advance(t,keys,previous,topics)
        let rev=history?.revision ?? 0
        if fields != contextFields || history !== activeHistory || rev != historyRevision {
            cuts=[0,0]
            alternatives.removeAll(keepingCapacity:true)
            contextFields=fields
            historyRevision=rev
            activeHistory=history
        }
        for i in (cuts.count-2)..<keys.count {extend(t,keys,i+1,repairing:true)}
        let start=cuts[keys.count]
        guard start<alternatives.count else{return []}
        func finalScore(_ item:Node)->Int {
            item.cost + (item.flags&128 != 0 ? 78:0)
        }
        let hasLiteral=boundaries[keys.count]<pool.count
        var base=Int.min
        for i in boundaries[keys.count]..<pool.count {
            let node=pool[i]
            base=max(base,finalScore(node)+(contextFields & node.domains != 0 ? 118 : 0))
        }
        var result=[Repair]()
        let ranked=(start..<alternatives.count).sorted{finalScore(alternatives[$0])>finalScore(alternatives[$1])}
        for i in ranked {
            let node=alternatives[i]
            guard let edit=node.slip else{continue}
            let text=render(-1-i)
            guard !result.contains(where:{$0.text==text}) else{continue}
            result.append(Repair(text:text,edit:edit,advantage:hasLiteral ? finalScore(node)-base : 0,
                                 context:node.evidence,boost:node.boost,hasLiteral:hasLiteral,priorMatch:node.priorMatch))
            if result.count==3 {break}
        }
        return result
    }

    func choices(_ letters:[UInt8], previous:UInt64=0, topics:UInt32=0) -> [String] {
        guard let t=Self.model,letters.count<=96,!letters.isEmpty else{return []}
        advance(t,letters,previous,topics)
        let start=boundaries[letters.count]
        guard start<pool.count else{return []}
        let winners=(start..<pool.count).sorted { a,b in
            (pool[a].cost + (pool[a].flags&128 != 0 ? 78 : 0)) >
            (pool[b].cost + (pool[b].flags&128 != 0 ? 78 : 0))
        }
        var result=[String]()
        for i in winners {
            let text=render(i)
            if !result.contains(text) {result.append(text)}
            if result.count==5 {break}
        }
        return result
    }
}

import Foundation
@_silgen_name("attachDialogue") private func attachDialogue(_ model:OpaquePointer,_ data:UnsafeRawPointer,_ length:Int)
@_silgen_name("supportedClause") private func supportedClause(_ model:OpaquePointer,_ text:UnsafePointer<UInt16>,_ n:Int32)->Bool
@_silgen_name("attachDegree") private func attachDegree(_ model:OpaquePointer,_ data:UnsafeRawPointer,_ length:Int)
@_silgen_name("attachTerms") private func attachTerms(_ model:OpaquePointer,_ data:UnsafeRawPointer,_ length:Int)
@_silgen_name("attachLinks") private func attachLinks(_ model:OpaquePointer,_ data:UnsafeRawPointer,_ length:Int)
@_silgen_name("loadLM") private func loadLM(_ t:UnsafeRawPointer,_ p:UnsafeRawPointer,_ b:UnsafeRawPointer,_ tiny:UnsafeRawPointer)->OpaquePointer
@_silgen_name("createSearch") private func makeSearch(_ m:OpaquePointer)->OpaquePointer
@_silgen_name("deleteSearch") private func destroySearch(_ s:OpaquePointer)
@_silgen_name("runSearch") private func stepSearch(_ s:OpaquePointer,_ key:UnsafePointer<UInt8>,_ n:Int32,_ ctx:UInt64,_ dest:UnsafeMutablePointer<UInt16>,_ meta:UnsafeMutablePointer<Int32>)->Int32

final class Nova {
    private static func table(_ name:String,_ count:Int)->NSData? {
        guard let url=Bundle.main.url(forResource:name,withExtension:"bin"),
              let d=try? NSData(contentsOf:url,options:.alwaysMapped),d.length==count else {return nil}
        return d
    }
    fileprivate static let dialogueTable=table("Dialogue",98138)
    fileprivate static let jpTable=table("jp",19855)
    fileprivate static let termTable=table("terms",340524)
    fileprivate static let linkTable=table("links",1048592)
    private static let tri=table("shape",19683)
    private static let lex=table("c",529908)
    private static let tiny=table("j256",65540)
    private static let lm:OpaquePointer? = {
        guard let l=lex,let tiny,tri != nil,
              l.bytes.load(as:UInt32.self)==404,l.bytes.load(fromByteOffset:4,as:UInt32.self)==4320 else{return nil}
        return SentenceDecoder.abbreviatedModel(l,tiny)
    }()
    private let state=Nova.lm.map(makeSearch)
    private var output=[UInt16](repeating:0,count:410),meta=[Int32](repeating:0,count:18)
    deinit {if let state {destroySearch(state)}}
    // Language selection deliberately has no Chinese path cost, confidence
    // margin or word count inputs. A scoring change must not silently switch
    // the language of a literal token.
    static func shape(_ raw:String) -> Int {
        guard let t=tri?.bytes.assumingMemoryBound(to:Int8.self) else{return 100}
        var score=0,slot=0
        for c in raw.utf8 {
            guard (97...122).contains(c) else{return 100}
            let i=slot*27+Int(c-96)
            score+=Int(t[i])
            slot=i%729
        }
        return (score+Int(t[slot*27]))*10/(raw.utf8.count+1)
    }
    private func preferLetters(_ raw:String,_ style:InputStyle,wholeTerm:Bool,margin:Int32) -> Bool {
        if style.literalCue { return true }
        if style.chineseCue { return false }
        let n=raw.utf8.count
        let z=Self.shape(raw)
        if style.codeApp || style.technical || style.level<0 {return z > -52 || n<=5}
        if style.level>=2 {return z>20}
        if n<=3 {return true}
        if (4...5).contains(n), Int(meta[1])==n, z < -33,
           raw.utf8.allSatisfy({$0 != 97 && $0 != 101 && $0 != 105 && $0 != 111 && $0 != 117 && $0 != 118}),
           let model=Self.lm, supportedClause(model,output,Int32(n)),
           !EnglishSpacing.isSingleWord(raw) {return false}
        // A partial spelling ending in a full syllable can be a single word.
        if n<=6, wholeTerm, z < -18, meta[1]>=2, meta[1]<n,
           (meta[2]&255)>0, margin>=10, meta[0]+32*(meta[2]&255) >= -148,
           !EnglishSpacing.isSingleWord(raw) {return false}
        // English-like tokens and identifiers keep their literal path.
        if n<=6 && z < -38 && (n>=6 || (Int(meta[1])==n && margin>=26)) &&
            !EnglishSpacing.isSingleWord(raw) {return false}
        if n<=6 {
            if wholeTerm && Int(meta[1]) == n && z < -30 { return false }
            // In a neutral context a very short isolated ASCII token can
            // denote a command, identifier or acronym. Require a strong
            // shape signal or a conversational boundary to displace it.
            if n<5 {return true}
            let last=output[Int(meta[1])-1]
            let first=output[0]
            let conversational = (first==0x6211 || first==0x4f60 || first==0x4ed6 || first==0x5979) &&
                (last==0x5417 || last==0x4e86 || last==0x5427 || last==0x5462 || last==0x554a || n>=5 && z < -40)
            return !(conversational && z < -22)
        }
        return z > -6
    }
    // Binary log odds of two actually different renderings. A unit is
    // 1/256 nat. The feature order and offline fit are in Tools/FitChannels.md.
    // Full spellings and explicit choices are protected before this point.
    private func preferShortForm(_ n:Int,_ count:Int,_ top:PinyinCandidate,
                                 _ repair:Repair?,_ ctx:UInt64)->Bool {
        let length=Int(meta[1]), shorts=Int(meta[2])&255
        guard shorts>0,length>=2 else{return false}
        let oneTerm=meta[2]>=256
        let margin=count>1 ? min(Int(meta[0]-meta[3]),80) : 80
        if n==2 {return oneTerm && shorts==2 && margin >= (ctx==0 ? 4:12) && repair==nil}
        let quality=(Int(meta[0])+32*shorts)/length
        let delta=min(3,length-top.text.utf16.count)
        var logit=140 - n + 11*quality + 4*margin - 94*min(shorts,4) - 398*delta
        if oneTerm {logit+=920}
        if length==2 {logit-=301} else if length==3 {logit-=160}
        if length==shorts {logit-=755}
        var required=0
        if let repair {
            guard !repair.priorMatch,repair.boost==0 else{return false}
            logit += 4*min(120,repair.context)
            switch repair.edit.kind {
            case .omit: logit-=98
            case .swap: logit-=176
            case .replace: logit+=227
            case .extra: logit+=183
            }
            if repair.text.utf16.count>=2 {logit+=37}
            if repair.text.utf16.count<2 && repair.edit.kind == .extra {required=230}
        } else if oneTerm && length==shorts {
            // Short isolated initialisms have a different prior from a
            // random missing vowel. Avoid overwhelming a committed meaning.
            required = -900
            if margin<6 && ctx==0 && n>=3 {return false}
        }
        if ctx != 0 {
            let mapped=String(decoding:output.prefix(length),as:UTF16.self)
            let d=SentenceDecoder.connection(mapped,after:ctx)-SentenceDecoder.connection(top.text,after:ctx)
            logit += 3*max(-80,min(80,d))
        }
        if n>=7 && length>=3 && shorts<length && repair==nil &&
           delta>0 && margin>=14 && (oneTerm || quality >= -102) {
            return true
        }
        return logit>=required
    }

    @inline(__always) func merge(_ raw:String,_ n:Int,_ ctx:UInt64,_ list:inout [PinyinCandidate],_ style:InputStyle,competing:Bool,repair:Repair?) {
        guard let state else{return}
        let got=raw.utf8.withContiguousStorageIfAvailable { ptr in
            Int(stepSearch(state,ptr.baseAddress!,Int32(n),ctx,&output,&meta))
        } ?? 0
        if got==0{return}
        defer {
            if meta[12]>0 && !style.codeApp && !style.technical && !style.literalCue {
                let size=Int(meta[12])
                let word=String(decoding:output[384..<(384+size)],as:UTF16.self)
                if !list.prefix(5).contains(where:{$0.text==word}) && (repair==nil || list.count<5 || repair?.edit.kind == .extra) {
                    let at=min(4,list.count)
                    if let i=list.firstIndex(where:{$0.text==word}){
                        if list[i].consumed==n {list.swapAt(at,i)}
                    } else {list.insert(PinyinCandidate(text:word,consumed:n),at:at)}
                }
            }
            // A separate complete interpretation from the local syntax
            // graph can fill a missing candidate. Do not undo an edit
            // decision, replace a complete spelling or displace a code cue.
            if meta[14]>=2 && !style.codeApp && !style.technical && !style.literalCue &&
                style.level>=0 && repair==nil && n>=3 {
                let word=String(decoding:output[388..<(388+Int(meta[14]))],as:UTF16.self)
                let latin = list[0].text==raw
                let sameStem=list[0].text.dropLast()==word.dropLast()
                let firm = !sameStem && n>=5 && meta[16]>=2 && meta[15]>=60 && meta[17]>0 &&
                    (!latin || (n>=5 && Nova.shape(raw) < -39 && !EnglishSpacing.isSingleWord(raw)))
                let target=firm ? 0 : min(3,list.count)
                if let i=list.firstIndex(where:{$0.text==word}) {
                    if i>target && list[i].consumed==n {list.swapAt(target,i)}
                } else { list.insert(PinyinCandidate(text:word,consumed:n),at:target) }
            }
        }
        if competing {
            // The older path can already be a full repair or an acronym.
            // A late alternative must never steal a partial-selection slot.
            let replacingDeletion = repair?.text==list[0].text
            if replacingDeletion {
                // A single extra key and a new abbreviated syllable can
                // encode exactly the same text event. Do not overwrite the
                // best established correction on this ambiguous evidence.
                let size=Int(meta[1])
                guard Int(meta[2])&255==1,size>list[0].text.utf16.count else{return}
                let gap=got>1 ? meta[0]-meta[3]:80
                let confident=meta[2]>=256 || (gap>=15 && size>=3)
                if !confident && list.count>=5 {return}
                let candidate=String(decoding:output[0..<size],as:UTF16.self)
                // A distinct trailing consonant may be the first letter
                // of the next syllable rather than an accidental extra key.
                // Require evidence for the complete Han reading and preserve
                // the shorter reading in the same slot on the first page.
                let literal=list[0].text
                let score=Int(meta[0])+32
                let supported = n>=5 && size>=2 && repair?.edit.typed==raw.utf8.last &&
                    score >= -66*size && (gap>=34 || (meta[2]>=256 && gap>=10)) &&
                    candidate.hasPrefix(literal) && size == literal.utf16.count+1 &&
                    !style.codeApp && !style.technical && !style.literalCue &&
                    PinyinRanking.ordinaryNegatives(candidate).isEmpty &&
                    PinyinRanking.preservesMeaning(literal,candidate)
                let at=supported ? 0 : (confident ? 1 : min(4,list.count))
                if let j=list.firstIndex(where:{$0.text==candidate}) {
                    if j>at && list[j].consumed==n {list.swapAt(at,j)}
                } else {
                    // Replace a partial fifth slot first, retaining the
                    // strongest full-word typo corrections and the raw key.
                    if list.count>=5,let j=(1..<5).last(where:{list[$0].consumed<n}){
                        let partial=list.remove(at:j)
                        list.insert(partial,at:4)
                    }
                    list.insert(PinyinCandidate(text:candidate,consumed:n),at:at)
                }
                return
            }
            let ranked=preferShortForm(n,got,list[0],repair,ctx)
            if !ranked {
                // Preserve the preferred correction, but never discard all
                // alternative exact abbreviated paths just because it exists.
                guard Int(meta[2])&255 != 0,Int(meta[1])>=2,n>=2 else{return}
                if repair != nil && list.count>=5 {return}
                let reserve=min(repair != nil ? 4:3,list.count)
                var at=reserve
                for j in 0..<min(2,got) {
                    let r=96*j
                    if at>=5 {break}
                    let option=String(decoding:output[r..<(r+Int(meta[j*3+1]))],as:UTF16.self)
                    if let i=list.firstIndex(where:{$0.text==option}){
                        if i<5 || list[i].consumed != n {continue}
                        list.swapAt(at,i)
                    } else {list.insert(PinyinCandidate(text:option,consumed:n),at:at)}
                    at+=1
                }
                return
            }
            let text=String(decoding:output[0..<Int(meta[1])],as:UTF16.self)
            if n>=6 && got>1 && repair==nil && meta[4]>=3 &&
                meta[0]-meta[3]<48 && (meta[5]&255)>0 {
                let second=String(decoding:output[96..<(96+Int(meta[4]))],as:UTF16.self)
                if second != text && !list.prefix(5).contains(where:{$0.text==second}) {
                    let index=min(3,list.count)
                    if let slot=list.firstIndex(where:{$0.text==second}) {
                        if list[slot].consumed==n {list.swapAt(index,slot)}
                    } else {list.insert(PinyinCandidate(text:second,consumed:n),at:index)}
                }
            }
            if text==list[0].text{return}
            if let i=list.firstIndex(where:{$0.text==text}) {
                guard list[i].consumed==n else{return}
                list.swapAt(0,i)
            } else {
                list.insert(PinyinCandidate(text:text,consumed:n),at:0)
            }
            return
        }
        let bare=list[0].text==raw
        let keep = bare && preferLetters(raw,style,wholeTerm:meta[2] >= 256,margin:got>1 ? meta[0]-meta[3]:0)
        if keep {
            if bare && list.count==1 {
                for i in 0..<min(got,4) {
                    let text=String(decoding:output[(i*96)..<(i*96+Int(meta[i*3+1]))],as:UTF16.self)
                    list.append(PinyinCandidate(text:text,consumed:n))
                }
            }
            return
        }

        let preserve=list.dropFirst().prefix(4).contains(where:{$0.consumed==n})
        var spot=preserve ? min(5,list.count):0
        for i in 0..<min(got,4) {
            let str=String(decoding:output[(i*96)..<(i*96+Int(meta[i*3+1]))],as:UTF16.self)
            let alt=PinyinCandidate(text:str,consumed:n)
            if preserve && i==0 {
                if let old=list.firstIndex(where:{$0.text==str}){
                    if list[old].consumed==n {list.swapAt(0,old)}
                } else {
                    let was=list[0]
                    list[0]=alt;list.insert(was,at:spot);spot+=1
                }
            } else if !list.contains(where:{$0.text==str}){
                list.insert(alt,at:spot);spot+=1
            }
        }
    }
}


#if OFFLINE_CHECKS
@_silgen_name("checkPairHint") private func checkPairHint(_ p:OpaquePointer,_ x:UInt64)->Int32
extension SentenceDecoder {
    static func checkSharedPairs() {
        guard let t=model,let p=Nova.testModel else {preconditionFailure("missing tables")}
        var positives=0
        for w in ["今天","我在","没有","这是","我想","大家","你好","这个","天气","飞机","下雨","可以","谢谢"] {
            let key=w.utf16.reduce(UInt64(0)) { ($0<<16)|UInt64($1) }
            let tier=t.hint(key)
            precondition(tier == Int(checkPairHint(p,key)))
            if tier==2 { positives+=1 }
        }
        precondition(positives>=10)
        var x:UInt64=517
        for _ in 0..<4096 {
            x=x &* 6364136223846793005 &+ 1
            precondition(t.hint(x)==Int(checkPairHint(p,x)))
        }
    }
}
extension Nova {
    fileprivate static var testModel:OpaquePointer? { lm }
}
#endif
