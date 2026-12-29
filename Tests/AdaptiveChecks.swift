import Foundation

func runAdaptiveChecks() {
    let folder = URL(fileURLWithPath:".build/learning-fixture-"+UUID().uuidString)
    let lex = PersonalLexicon(directory:folder)
    defer { try? FileManager.default.removeItem(at:folder) }
    let engine = PinyinEngine()
    let c = Composition(engine:engine,lexicon:lex)
    func enter(_ keys:String, into v:Composition) {
        v.cancel()
        for k in keys { v.type(k) }
    }
    func choose(_ goal:String, from v:Composition) {
        for _ in 0..<10 {
            if let i = v.page.firstIndex(of:goal) { precondition(v.choose(i) == goal); return }
            v.turn(1)
        }
        preconditionFailure("fixture unavailable")
    }
    enter("shijie",into:c)
    precondition(c.page.first == "世界")
    choose("视界",from:c)
    enter("shijie",into:c)
    precondition(c.page.first == "视界" && lex.count == 0)
    enter("shijiebanjing",into:c)
    precondition(c.page.contains("视界半径"))
    c.resetLearning()
    enter("shijie",into:c)
    precondition(c.page.first == "世界")
    precondition(lex.setEnabled(true))
    c.addSuggestions(["视界"])
    choose("视界",from:c)
    c.setTranscript("视界")
    choose("视界",from:c)
    c.allowLearning = false
    enter("shijie",into:c)
    choose("视界",from:c)
    precondition(lex.count == 0)
    c.allowLearning = true
    enter("shijie",into:c)
    choose("视界",from:c)
    precondition(lex.count == 1)
    let reader = Composition(engine:engine,lexicon:PersonalLexicon(directory:folder))
    enter("shijie",into:reader)
    precondition(reader.page.first == "视界")
    enter("shijieguan",into:reader)
    precondition(reader.page.first == "世界观")
    enter("shijiebanjing",into:reader)
    precondition(reader.page.contains("视界半径"))
    precondition(lex.undoLastLearning() && lex.count == 0)
    precondition(lex.setEnabled(false))
    let cache = PinyinEngine.PrefixCache()
    for keys in ["nihao", "nihaoshijie", "nihao", "xi'an", "xian", "womendekexue", "womendekexueyanjiu"] {
        for i in 1...keys.count {
            let part = String(keys.prefix(i))
            let incremental = engine.candidates(for:part,limit:50,cache:cache)
            precondition(incremental == engine.candidates(for:part,limit:50))
        }
    }
}
