import Foundation

// Compare a reused, rewound dictionary search against the same query with
// no saved prefix. The last syllable can change a particle's weight.
func runEditingReuseChecks() {
    let e=PinyinEngine()
    let memo=PinyinEngine.PrefixCache()
    let eng=EnglishSpacing.Lookups()
    func check(_ key:String) {
        let fresh=PinyinEngine.PrefixCache()
        let a=e.candidates(for:key,limit:50,cache:memo)
        let b=e.candidates(for:key,limit:50,cache:fresh)
        precondition(a==b && memo.completeReading==fresh.completeReading)
        let x=EnglishSpacing.parts(key,engine:e,cache:eng)
        let y=EnglishSpacing.parts(key,engine:e)
        precondition(x?.map{$0.keys}==y?.map{$0.keys})
        precondition(x?.map{$0.literal}==y?.map{$0.literal})
    }
    for key in ["banihai","nishimangma","jintianzenmeyang","guoqule","zenmehuishi",
                "xianzaiquba","diannaoyoumeidianle","xinlide","zhongguode",
                "keyboardinput","usecomputer","woyongcomputerdaxie","woyongpythonxiedaima",
                "zhongwenenglish","systemsettings","zhongwencharacter","confidence",
                "xi'an","chang'an","shi'jie","wodeemail","computeruse","weekend",
                String(repeating:"keyboardcomputer",count:4),String(repeating:"pinyinjianpin",count:4)] {
        memo.reset();eng.reset()
        var s=""
        for c in key {s.append(c);check(s)}
        while !s.isEmpty {
            let before=s
            s.removeLast()
            if s.isEmpty {break}
            check(s)
            check(s+"v")
            check(before)
            check(s)
        }
        check(key)
        for n in [1,2,key.count/2,key.count-1] {
            let altered=String(key.prefix(n))+"z"+String(key.dropFirst(n+1))
            check(altered)
            check(key)
        }
    }
    // Editing includes composed characters in a mixed-language string.
    let a=Composition(engine:e,lexicon:nil)
    for c in "ni👩‍💻" {a.type(c)}
    // The existing control filter rejects the zero-width joiner.
    precondition(a.raw=="ni" && a.caret==2)
    for grapheme:Character in ["👩🏽","e\u{301}","汉"] {
        a.type(grapheme)
        precondition(a.raw=="ni"+String(grapheme) && a.caret==2+String(grapheme).utf16.count)
        a.backspace()
        precondition(a.raw=="ni" && a.caret==2)
    }
    a.cancel()
    precondition(a.raw.isEmpty && a.grid.isEmpty)
    for c in "zhongguo" {a.type(c)}
    a.move(-1);a.backspace();a.type("u");a.move(1)
    precondition(a.raw=="zhongguo" && a.pageHead=="中国")
    print("Edit rewind checks passed")
}
