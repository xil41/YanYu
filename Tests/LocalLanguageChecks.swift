import Foundation

func runLocalLanguageChecks() {
    let engine = PinyinEngine()
    let cache = PinyinEngine.PrefixCache()
    // Confirm the original prior, a contextual reading, and a right-hand
    // disambiguation. Appending letters must invalidate earlier decisions.
    let cases = [
        ("shoudao", "受到"), ("wohaimeishoudao", "我还没收到"),
        ("wohaimeishoudaoliwu", "我还没收到礼物"),
        ("womeishoudaoyingxiang", "我没受到影响"),
        ("womeishoudaodaji", "我没受到打击"),
        ("mingtianzaijia", "明天在家")
    ]
    for (raw,expected) in cases {
        var prefix = ""
        for c in raw {
            prefix.append(c)
            let cached = engine.candidates(for:prefix,limit:50,cache:cache)
            precondition(cached == engine.candidates(for:prefix,limit:50))
        }
        for limit in [1,9,16,50] {
            precondition(engine.candidates(for:raw,limit:limit).first ==
                         PinyinCandidate(text:expected,consumed:raw.utf8.count))
        }
        for _ in raw {
            prefix.removeLast()
            precondition(engine.candidates(for:prefix,limit:50,cache:cache) ==
                         engine.candidates(for:prefix,limit:50))
        }
    }
    precondition(engine.candidates(for:"wohaimeishoudao").contains {
        $0.text == "我还没受到" && $0.consumed == "wohaimeishoudao".utf8.count
    })
}
