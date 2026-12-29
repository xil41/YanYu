import Foundation

func runCompositionChecks() {
    let c = Composition(engine: PinyinEngine())
    func enter(_ keys: String) {
        c.cancel()
        for key in keys { c.type(key) }
        precondition(c.raw == keys && c.marked == keys && c.caret == keys.utf16.count)
    }

    precondition(c.isEmpty && c.page.isEmpty && !c.canCommitSelection && c.choose() == nil)
    for key in ["tcw","wjtxqsf","zhaopfwo","nihao","jipao","woyongpython"] {
        enter(key)
        let direct=c.page
        let whole=c.canCommitSelection
        enter(String(key.dropLast())+"e"+String(key.suffix(1)))
        c.move(-1)
        c.backspace()
        c.move(1)
        precondition(c.raw==key && c.caret==key.utf16.count && c.page==direct && c.canCommitSelection==whole)
    }
    enter("tcw")
    c.move(-1)
    c.type("e")
    c.backspace()
    c.navigate(1)
    let userChoice=c.selectedText
    c.move(1)
    precondition(c.selectedText==userChoice && c.selected==1)
    enter("niho")
    c.move(-1)
    c.type("a")
    precondition(c.raw == "nihao" && c.caret == 4 && c.page.first == "你好")
    c.backspace()
    precondition(c.raw == "niho" && c.caret == 3)
    c.type("a")
    c.move(20)
    precondition(c.caret == 5 && c.page.count == 5 && c.selected == 0)
    let first = c.page
    let label = c.pageLabel
    c.turn(1)
    precondition(c.pageLabel != label && c.page != first && c.selected == 0)
    c.navigate(-1)
    precondition(c.page == first && c.selected == 4)
    precondition(c.choose(5) == nil && c.raw == "nihao")
    precondition(c.choose(0) == "你好" && c.isEmpty && c.caret == 0)

    enter("nihaoshijie")
    c.addSuggestions(["你好"])
    let partial = c.page.firstIndex(of: "你好")!
    precondition(!c.isGPTCandidate("你好") && c.canCommitSelection)
    c.navigate(partial)
    precondition(!c.canCommitSelection && c.selectedText == "你好")
    precondition(c.choose(partial) == nil)
    precondition(c.canCommitSelection)
    precondition(c.marked == "你好shijie" && c.raw == "shijie" && c.caret == 8)
    c.backspace()
    precondition(c.raw == "nihaoshijie" && c.marked == c.raw)
    precondition(c.choose(partial) == nil)
    precondition(c.choose() == "你好世界" && c.isEmpty)

    enter("shi")
    let preferred = c.page[1]
    let standard = c.page[0]
    c.navigate(1)
    precondition(c.choose() == preferred)
    enter("shi")
    precondition(c.page[0] == preferred)
    c.resetLearning()
    precondition(c.page[0] == standard)

    c.aliases = ["mylab": "量子实验室", "labx": "🔬实验室"]
    enter("mylab")
    precondition(c.choose() == "量子实验室")
    enter("labxnihao")
    let laboratory = c.page.firstIndex(of: "🔬实验室")!
    precondition(c.choose(laboratory) == nil)
    precondition(c.marked == "🔬实验室nihao" && c.caret == c.marked.utf16.count)
    precondition(c.choose() == "🔬实验室你好")

    for (keys, expected) in [
        ("woaini", "我爱你"), ("nihaoAIshijie", "你好 AI 世界"),
        ("woyongpythonxiedaima", "我用 Python 写代码"),
        ("woyongLaTeX", "我用 LaTeX"), ("yongQCDjisuan", "用 QCD 计算"),
        ("nihao OpenAI shijie", "你好 OpenAI 世界"),
        ("jintianmeeting", "今天 meeting"), ("jianchaAPI", "检查 API"),
        ("nihaoGPT-6", "你好 GPT-6")
    ] {
        enter(keys)
        precondition(c.choose() == expected, keys)
    }
    // A full mixed phrase must not be cloned by replacing the second
    // homophone of either span. Partial candidates keep the entire suffix.
    for keys in ["woyongPythonxiedaima","woyongpythonxiedaima","woyongSwiftxiedaima",
                 "woyongRustxiedaima","woyongJavashixian","woyongLaTeXxielunwen"] {
        enter(keys)
        precondition(c.page.count >= 2 && c.page[1] == "我用", "\(keys) \(c.page)")
        precondition(!c.page.contains(where: { $0.hasPrefix("我永") || $0.contains("携带吗") }))
        let intended = c.page[0]
        precondition(c.choose(1) == nil)
        precondition(c.raw == String(keys.dropFirst("woyong".count)))
        c.backspace()
        precondition(c.raw == keys)
        precondition(c.choose(1) == nil)
        precondition(c.choose() == intended)
        c.resetLearning()
    }
    enter("woyongPythonxiedaima")
    precondition(c.page == ["我用 Python 写代码","我用","我"])
    let mixed = "我用 Python 写代码"
    c.addSuggestions([mixed])
    c.extendWordList()
    c.showGrid(true)
    precondition(c.grid.filter(c.isGPTCandidate) == [mixed])
    precondition(c.selectInGrid(1) == 1 && !c.canCommitSelection)
    // Space known lower-case word sequences only in the candidate. Explicit
    // casing and separators are intentional, and Return keeps all keystrokes.
    let phrases = [
        ("computeruse", "computer use"), ("tooluse", "tool use"),
        ("machinelearning", "machine learning"), ("deeplearning", "deep learning"),
        ("userinterface", "user interface"), ("codereview", "code review"),
        ("machinelearningmodel", "machine learning model"), ("helloworld", "hello world")
    ]
    let unchanged = ["ComputerUse", "computer use", "Computer Use", "computer-use", "computer_use",
                     "computer vision", "user interface", "OpenAI", "ChatGPT", "GitHub"]
    for (keys, expected) in phrases + unchanged.map({ ($0, $0) }) {
        enter(keys)
        precondition(c.page.first == expected, "\(keys) \(c.page)")
        precondition(c.literal() == keys && c.isEmpty)
        enter(keys)
        precondition(c.choose() == expected && c.isEmpty)
        c.resetLearning()
    }
    // The input span and its candidate can now have different lengths.
    // Picking either side and backing out must preserve the unconsumed suffix.
    for (term, display) in [("computeruse", "computer use"), ("tooluse", "tool use")] +
                          unchanged.map({ ($0, $0) }) {
        let suffix = term + "jiancha"
        let keys = "wojianyiniyong" + suffix
        let expected = "我建议你用 " + display + " 检查"
        enter(keys)
        precondition(c.page.first == expected, "\(keys) \(c.page)")
        let head = c.page.firstIndex(of: "我建议你用")!
        precondition(c.choose(head) == nil && c.raw == suffix)
        c.backspace()
        precondition(c.raw == keys)
        precondition(c.choose(head) == nil && c.raw == suffix)
        let middle = c.page.firstIndex(of: display)!
        precondition(c.choose(middle) == nil && c.raw == "jiancha")
        c.backspace()
        precondition(c.raw == suffix)
        precondition(c.choose(middle) == nil && c.raw == "jiancha")
        precondition(c.choose() == expected)
        c.resetLearning()
    }
    enter("woaicomputeruseshijie")
    precondition(c.choose() == "我爱 computer use 世界")
    c.aliases["computeruse"] = "Computer Use"
    enter("computeruse")
    precondition(c.choose() == "Computer Use")
    enter("woyongcomputerusejiancha")
    precondition(c.choose() == "我用 Computer Use 检查")
    c.aliases.removeValue(forKey:"computeruse")
    enter("woyongcomputerusejiancha")
    precondition(c.choose() == "我用 computer use 检查")
    for (term, display) in [("computeruse", "computer use"), ("ComputerUse", "ComputerUse"),
                           ("computer use", "computer use")] {
        let raw = "wojianyiniyong" + term + "bashijuedougaogaohao"
        enter(raw)
        let expected = "我建议你用 " + display + " 把视觉都搞搞好"
        precondition(c.page.first == expected && c.page.contains("我建议你用"), "\(raw) \(c.page)")
        precondition(c.choose() == expected)
        enter(raw)
        precondition(c.literal() == raw)
    }
    for (keys,token) in [("niyongPythonxiedaima","Python"),
                          ("tamenyongSwiftxiedaima","Swift"),
                          ("womenyongLaTeXxielunwen","LaTeX")] {
        enter(keys)
        precondition(c.page.filter { $0.contains(token) }.count == 1)
    }
    for keys in ["shangpu", "huaping", "shenlong"] {
        enter(keys)
        precondition(c.page.first?.contains(where: { $0.isASCII }) == false)
    }
    enter("Create_aTest(v2)")
    precondition(c.literal() == "Create_aTest(v2)" && c.isEmpty)
    enter("nihao")
    c.addSuggestions(["拟好", "拟好", "你好"])
    precondition(c.page.prefix(2) == ["拟好", "你好"] && c.page.contains("你"))
    precondition(c.page.filter(c.isGPTCandidate) == ["拟好","你好"])
    precondition(c.choose() == "拟好")
    precondition(!c.isGPTCandidate("拟好") && !c.canCommitSelection)
    c.resetLearning()

    // Local protection may insert a reading that was absent from the reply.
    enter("nihao")
    c.addSuggestions(["你好","拟好"], fromGPT:["拟好"])
    precondition(c.page.filter(c.isGPTCandidate) == ["拟好"])
    c.type("m")
    c.backspace()
    precondition(c.page.first == "你好" && !c.isGPTCandidate("拟好"))

    // Page and grid positions can move. An explicit dictionary-only lookup
    // must not inherit the badges of matching text in the original list.
    enter("shi")
    let results = ["是","十","市","事","时","试","式"]
    c.addSuggestions(results)
    c.turn(1)
    precondition(c.page.filter(c.isGPTCandidate) == ["试","式"])
    precondition(c.selectedText == "试" && c.canCommitSelection)
    c.showGrid(true)
    precondition(c.grid.filter(c.isGPTCandidate) == results)
    c.showGrid(false)
    precondition(c.browseWords() && !c.isGPTCandidate("是"))
    precondition(c.browseWords() && c.selectedText == "试" && c.isGPTCandidate("试"))
    c.cancel()
    precondition(!c.isGPTCandidate("试"))
    enter(String(repeating:"X",count:97))
    precondition(!c.canCommitSelection) // First chunk would leave a pending suffix.
    c.backspace()
    precondition(c.canCommitSelection)

    let original = "嗯，请检查 QCD。"
    let cleaned = "请检查 QCD。"
    c.setTranscript(original)
    precondition(c.voice && c.raw == original && c.page == [original])
    c.addSuggestions([cleaned,original], fromGPT:[cleaned])
    precondition(c.page == [cleaned, original] && c.marked == cleaned && c.raw == original)
    precondition(c.page.filter(c.isGPTCandidate) == [cleaned])
    c.navigate(1)
    precondition(c.marked == original && c.choose() == original && !c.voice)
    c.setTranscript(original)
    c.addSuggestions([cleaned])
    precondition(c.literal() == original && c.isEmpty)
    c.setTranscript(original)
    c.cancel()
    precondition(c.page.isEmpty && c.marked.isEmpty && !c.voice)
}
