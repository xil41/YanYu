import AppKit

// Feed the same key handling used by the IMK controller. Check after every key
// that a separator did not commit anything to the client, even temporarily.
@MainActor func runSpaceChecks() {
    let s = Session()
    precondition(!Options.shared.online)
    var written = [String]()
    s.onCommit = { written.append($0) }
    func start() { s.reset(); written.removeAll(); s.buffer.resetLearning() }
    @discardableResult func press(_ text:String,_ code:UInt16,_ mods:NSEvent.ModifierFlags = []) -> Bool {
        let e = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:mods,timestamp:0,
            windowNumber:0,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code)!
        return s.handle(e)
    }
    func compose(_ input:String) {
        var raw = s.buffer.raw
        let head = String(s.buffer.marked.dropLast(raw.count))
        for ch in input {
            raw.append(ch)
            precondition(press(String(ch),ch == " " ? 49 : 0))
            precondition(written.isEmpty && s.buffer.raw == raw && s.buffer.marked == head + raw,
                         "Early commit or lost preedit at \(raw)")
        }
    }
    func commit(_ expected:String) {
        precondition(press(" ",49))
        precondition(written == [expected] && s.buffer.isEmpty,"Commit mismatch for \(expected)")
    }
    let prefix = "wojianyiniyong", tail = "bashijuedougaogaohao"
    let expected = "我建议你用 computer use 把视觉都搞搞好"
    for term in ["computer use","computer use ","computeruse"] {
        start()
        compose(prefix+term+tail)
        precondition(s.buffer.page.first == expected)
        commit(expected)
    }
    let groups = [
        ("text to speech","text to speech"), ("state of the art","state of the art"),
        ("how are you","how are you"), ("speech to text","speech to text"),
        ("computer use","computer use"), ("computer vision","computer vision"),
        ("machine learning model","machine learning model"), ("deep learning","deep learning"),
        ("natural language processing","natural language processing"),
        ("large language model","large language model"), ("user interface","user interface"),
        ("artificial intelligence","artificial intelligence"), ("code review","code review"),
        ("open source","open source"), ("quantum field theory","quantum field theory"),
        ("data analysis","data analysis"), ("hello world","hello world"),
        ("visual studio code","visual studio code"), ("model context protocol","model context protocol")
    ]
    for (typed,display) in groups {
        for keys in [typed,typed.replacingOccurrences(of:" ",with:"")] {
            start()
            compose("woyong"+keys+"jiancha")
            let result = "我用 " + display + " 检查"
            precondition(s.buffer.page.first == result, "Candidate mismatch for \(keys) \(s.buffer.page)")
            commit(result)
        }
    }
    if EnglishSpacing.isSingleWord("rocket") && EnglishSpacing.isSingleWord("pilot") {
        for keys in ["woyongrocket pilotjiancha","woyongrocketpilotjiancha"] {
            start()
            compose(keys)
            commit("我用 rocket pilot 检查")
        }
    }
    for keys in ["computerusekeyi","computer usekeyi","computer use keyi"] {
        start()
        compose(keys)
        commit("computer use 可以")
    }
    start()
    compose("computer ")
    precondition(press(".",47) && written == ["computer。"])
    start()
    compose("computer ")
    precondition(press("1",18) && written == ["computer"])
    // The second word may itself be followed by another editable boundary.
    start()
    compose("computer use")
    precondition(press(" ",49) && s.buffer.raw == "computer use " && written.isEmpty)
    commit("computer use")
    start()
    compose("machinelearningmodel")
    precondition(press("1",18) && written == ["machine learning model"])
    start()
    compose("computeruse")
    precondition(press("\r",36) && written == ["computeruse"])
    start()
    compose("computer use")
    precondition(press("\r",36) && written == ["computer use"])
    start()
    compose(prefix+"computer ")
    precondition(press("\u{7f}",51) && s.buffer.raw == prefix+"computer" && written.isEmpty)
    compose("use"+tail)
    commit(expected)
    start()
    compose("computeruse")
    for _ in 0..<3 { precondition(press("",123)) }
    precondition(press(" ",49) && s.buffer.raw == "computer use" && s.buffer.caret == 9 && written.isEmpty)
    precondition(press("\u{7f}",51) && s.buffer.raw == "computeruse" && written.isEmpty)
    precondition(press("\u{1B}",53) && written.isEmpty && s.buffer.isEmpty)
    start()
    compose("nihao")
    precondition(press(" ",49,.shift) && s.buffer.raw == "nihao " && written.isEmpty)
    compose("shijie")
    commit("你好 世界")
    // A chosen prefix, a voice draft and actual pinyin keep Space selection.
    for (raw,value) in [("nihao","你好"),("women","我们"),("shanghai","上海"),("shijie","世界"),
                        ("nihaoshijie","你好世界"),("shijue","视觉"),("keyi","可以")] {
        start()
        compose(raw)
        commit(value)
    }
    start()
    for token in ["san","long","run","shenlong"] {
        start()
        compose(token)
        let original = s.buffer.page[0]
        precondition(!original.contains(where: { $0.isASCII }))
        commit(original)
    }
    start()
    compose("woyongcomputeruse")
    let heads = s.buffer.page
    precondition(heads[1] == "我用")
    precondition(press("",125) && s.buffer.expanded && s.buffer.selected==0)
    precondition(press("",124) && press(" ",49) && s.buffer.raw == "computeruse" && written.isEmpty)
    compose("jiancha")
    commit("我用 computer use 检查")
    start()
    s.buffer.setTranscript("computer use")
    commit("computer use")
    start()
    precondition(!press(" ",49))
    s.toggle()
    precondition(!press("c",8) && !press(" ",49))
    s.stop()
    print("Space checks passed: manual, automatic, 3-word phrases, editing, prefix, cancellation, voice, Chinese and direct mode")
}
