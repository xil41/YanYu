import Foundation

@MainActor func runKeyboardEfficiencyChecks() {
    let options = Options.shared
    let saved = (options.terms, options.custom)
    defer { options.terms = saved.0; options.custom = saved.1 }
    options.terms = " LaTeX， Python, \nOpenAI"
    options.custom = "js=脚本，py=拼音,py=Python,ABC=skip"
    precondition(options.keywords == ["LaTeX","Python","OpenAI"])
    precondition(options.aliases == ["py":"Python","js":"脚本"])
    options.terms = (1...40).map { "词\($0)" }.joined(separator:",")
    options.custom = "py=朋友"
    precondition(options.keywords.count == 32 && options.keywords.last == "词32")
    precondition(options.aliases == ["py":"朋友"])
    options.terms = ""; options.custom = ""
    precondition(options.keywords.isEmpty && options.aliases.isEmpty)

    let buffer = Composition(engine:PinyinEngine(),lexicon:nil)
    func verify() {
        let expected = CommitContext.exportable(buffer.priorText)
        precondition(buffer.exportablePrior == expected)
        precondition(buffer.exportablePrior == expected)
    }
    for chunk in ["天气", "预警", "。", "密", " ", "码", "保密", "。", "输入法", " ", "语境", "123", "明天", "好"] {
        if chunk==" " { buffer.rememberSpace() } else { buffer.remember(chunk) }
        verify()
    }
    buffer.clearContext()
    precondition(buffer.exportablePrior.isEmpty)
    for c in "shijian" {
        buffer.type(c)
        precondition(buffer.pageHead == buffer.page.first)
    }
    for step in [1, 5, -1, 8, -10] {
        buffer.navigate(step)
        precondition(buffer.pageHead == buffer.page.first)
    }
    buffer.cancel()
    precondition(buffer.pageHead == nil)

    let patterns=["password","secret","apikey","token","mima","yanzhengma","passcode","verification","passwd","pwd"]
    for key in patterns + ["beijing", "WoYongPython", "computer use", "xian", "xi'an"] {
        for count in 1...key.count {
            let part=String(key.prefix(count))
            for raw in [part,part.uppercased(),"shi"+part+"a",part+" ",part+"'"] {
                let lower = raw.lowercased()
                for prefix in [true,false] {
                    let original = patterns.contains { lower.contains($0) || (prefix && $0.hasPrefix(lower)) }
                    precondition(Session.containsPrivateMarker(raw,checkPrefix:prefix)==original)
                }
            }
        }
    }
    for s in ["", "hello", "中文", "A\nB\r\nC", "预\u{2028}览", "录\u{200b}入", "👍🏽\t好", "👩‍💻"] {
        let expected=s.components(separatedBy:CharacterSet.controlCharacters.union(.newlines))
            .filter { !$0.isEmpty }.joined(separator:" ")
        precondition(Session.safeLine(s)==expected)
    }
    print("Keyword, alias, privacy marker, context, page and safe line equivalence passed")
}
