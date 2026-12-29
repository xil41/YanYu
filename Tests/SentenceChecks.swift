import Foundation

func runSentenceChecks() {
    let engine=PinyinEngine(), cache=PinyinEngine.PrefixCache()
    let examples=[
        ("wozaiditieshang","我在地铁上"),
        ("fapiaotaitouxiegongsiquancheng","发票抬头写公司全称"),
        ("chushisudushechenglingba","初始速度设成零吧"),
        ("womeishoudaoyingxiang","我没受到影响"),
        ("wohaimeishoudaoliwu","我还没收到礼物"),
        ("zhezushujuhaimeinihe","这组数据还没拟合"),
        ("shengaoyijianhuilaile","审稿意见回来了"),
        ("zhouwuqiantijiaozhoubao","周五前提交周报")
    ]
    for (keys,goal) in examples {
        for length in 1...keys.count {
            let prefix=String(keys.prefix(length))
            let live=engine.candidates(for:prefix,limit:50,cache:cache)
            precondition(live==engine.candidates(for:prefix,limit:50),"incremental mismatch at \(prefix)")
        }
        precondition(engine.candidates(for:keys,limit:50,cache:cache).first ==
            PinyinCandidate(text:goal,consumed:keys.count),"sentence regression at \(keys)")
    }
    let decoder=SentenceDecoder()
    for input in ["wozaiditieshang","wozaiditie","wozaiditiezhan","wozai","wozaijia",
                  "womeishoudaodaji","wohaimeishoudao","nihaoshijie",
                  String(repeating:"nihao",count:19),"","xian","zhege"] {
        let keys=Array(input.utf8)
        let incremental=decoder.choices(keys)
        precondition(incremental==SentenceDecoder().choices(keys))
        precondition(incremental.count<=5 && Set(incremental).count==incremental.count)
        if input=="wozaiditieshang" {precondition(incremental.first=="我在地铁上")}
    }
    decoder.reset()
    let latin=EnglishSpacing.Lookups()
    for word in ["rocket","rockets","rock","rocketpilot","rocketpil","nihaorocket","rocketpilot"] {
        let fast=EnglishSpacing.parts(word,engine:engine,cache:latin)
        let fresh=EnglishSpacing.parts(word,engine:engine)
        precondition(fast?.map(\.keys)==fresh?.map(\.keys) && fast?.map(\.literal)==fresh?.map(\.literal))
    }
    print("Sentence decoder, rewinds, spelling cache and object preferences passed")
}
