import Foundation

func runPinyinChecks() {
    checkAdaptiveDecoding()
    runEditingReuseChecks()
    let lexical=PinyinTable("Words")!
    for (typing, boundaries) in [("zh",[2]),("zhongg",[6]),("xian",[2,4]),("xian",[4]),("ye",[])] {
        let cuts=Set(boundaries),key=Array(typing.utf8)
        var actual=[Lexeme]()
        _=lexical.lookup(key[...],cuts:cuts,limit:96,into:&actual,completion:true)
        var expected=[Lexeme](),budget=96
        let body=try! String(contentsOfFile:"Resources/Words.tsv",encoding:.utf8)
        for line in body.split(separator:"\n") {
            let row=line.split(separator:"\t")
            let raw=row[0].split(separator:"'")
            let full=raw.joined()
            guard full.hasPrefix(typing) else{continue}
            var valid=Set<Int>(),n=0
            for piece in raw {n+=piece.utf8.count;valid.insert(n)}
            guard cuts.isSubset(of:valid) else{continue}
            expected.append(Lexeme(text:String(row[1]),weight:Int(row[2])!))
            budget-=1;if budget==0 {break}
        }
        let sorted=expected.sorted{$0.weight>$1.weight}.prefix(3)
        precondition(actual.map(\.text)==sorted.map(\.text) && actual.map(\.weight)==sorted.map(\.weight))
    }
    let engine = PinyinEngine()
    // Differential check of the compact automaton against the packed dictionary.
    let rawTable=PinyinTable("Pinyin")!
    var checked=Set<String>()
    for line in try! String(contentsOfFile:"Resources/Pinyin.tsv",encoding:.utf8).split(separator:"\n") {
        let sample=String(line.split(separator:"\t")[0]).replacingOccurrences(of:"'",with:"")
        if !checked.insert(sample).inserted {continue}
        let letters=Array(("ni"+sample+"q").utf8)
        var original=[Bool](repeating:false,count:letters.count+1)
        original[0]=true
        for start in letters.indices where original[start] {
            for end in (start+1)...min(letters.count,start+6) {
                let match=rawTable.spelling(letters[start..<end])
                if !match.prefix {break}
                if match.exact {original[end]=true}
            }
        }
        precondition(engine.pinyinBoundaries(letters)==original,sample)
    }
    print("Syllable index verified against",checked.count,"spelling paths")
    let cases: [(String, String)] = [
        ("nihao", "你好"), ("NI'HAO", "你好"), ("ni'hao'", "你好"),
        ("xian", "先"), ("xi'an", "西安"), ("yinhang", "银行"), ("chongqing", "重庆"),
        ("nv", "女"), ("lv", "绿"), ("lve", "略"), ("xiexie", "谢谢"),
        ("pinyinshurufa", "拼音输入法"), ("yuyinshibie", "语音识别"),
        ("zhongguoren", "中国人"), ("liangzichanglun", "量子场论"),
        ("gaonengwuli", "高能物理"), ("chongzhenghua", "重整化"),
        ("womenjintianxiawuqukaihui", "我们今天下午去开会"),
        ("wozaixuexiliangzilixue", "我在学习量子力学"),
        ("woxiangyaoyigezhongwenshurufa", "我想要一个中文输入法"),
        ("woxiangqingnibangwoyanzhengyixia", "我想请你帮我验证一下"),
        ("wobawenjianfadaoqunlile", "我把文件发到群里了"),
        ("womenxianzaikaishiba", "我们现在开始吧"),
        ("nichiguowanfanlema", "你吃过晚饭了吗"),
        ("wozaizhongguoshenghuolehenduonian", "我在中国生活了很多年"),
        ("nh", "你好"), ("srf", "输入法"), ("lzcl", "量子场论"),
        ("pinyinsrf", "拼音输入法"), ("nihaosj", "你好世界"),
        ("nihoa", "你好"), ("pinyn", "拼音"), ("jintianwmenqukaihui", "今天我们去开会")
    ]
    for (raw, expected) in cases {
        let choices = engine.candidates(for: raw)
        precondition(choices.first == PinyinCandidate(text: expected, consumed: raw.utf8.count),
                     "Unexpected first candidate for \(raw): \(choices)")
        precondition(choices.count <= 9 && Set(choices.map(\.text)).count == choices.count)
        precondition(choices.allSatisfy { (1...raw.utf8.count).contains($0.consumed) && !$0.text.isEmpty })
    }
    // Separate the effects of weak standalone readings and overlapping
    // reduplications. Also cover mixed-segment decoding (16) and live caching (50).
    let context: [(String,String)] = [
        ("wojianyiniyong","我建议你用"), ("shijue","视觉"), ("shijuexiaoguo","视觉效果"),
        ("gaogaohao","搞搞好"), ("bagongzuogaogaohao","把工作搞搞好"),
        ("bashijuedougaogaohao","把视觉都搞搞好"), ("ba'shi'jue'dou'gao'gao'hao","把视觉都搞搞好"),
        ("jue","觉"), ("woshijuede","我是觉得"), ("zongshijuede","总是觉得"),
        ("xiaohaizishuijue","小孩子睡觉"), ("gao","高"), ("gaogao","高高"),
        ("gaogaozaishang","高高在上"), ("gaogaoxingxing","高高兴兴"), ("gangganghao","刚刚好")
    ]
    for (raw,word) in context {
        let target = PinyinCandidate(text:word,consumed:raw.utf8.count)
        for limit in [1,9,16,50] {
            precondition(engine.candidates(for:raw,limit:limit).first == target, "Rank: \(raw) limit \(limit)")
        }
    }
    let cache = PinyinEngine.PrefixCache()
    var incremental = ""
    for ch in "bashijuedougaogaohao" {
        incremental.append(ch)
        let cached = engine.candidates(for:incremental,limit:50,cache:cache)
        precondition(cached == engine.candidates(for:incremental,limit:50))
    }
    precondition(!engine.candidates(for:"ga'o'ga'o'hao").contains { $0.text == "搞搞好" })
    let partial = engine.candidates(for: "ni'hao")
    precondition(partial.contains(PinyinCandidate(text: "你", consumed: 3)))
    precondition(!engine.candidates(for: "xi'an").contains { $0.text == "先" })
    precondition(engine.candidates(for: "shi", limit: 45).count == 45)
    precondition(engine.candidates(for: "shijie", limit: 1).first?.text == "世界")
    precondition(engine.candidates(for: "zongguo").prefix(3).contains { $0.text == "中国" })
    precondition(engine.candidates(for: "pinyingshurufa").prefix(3).contains { $0.text == "拼音输入法" })
    for raw in ["", "'", "''", "p1", "ni hao", "中", "📝"] {
        precondition(engine.candidates(for: raw).isEmpty)
    }
    precondition(engine.candidates(for: "nihao", limit: 0).isEmpty)
    let repeated = String(repeating: "nihao", count: 1024)
    let chunk = engine.candidates(for: repeated)
    precondition(!chunk.isEmpty && chunk.allSatisfy { $0.consumed > 0 && $0.consumed <= 96 })
}
