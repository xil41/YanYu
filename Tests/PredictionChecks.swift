import AppKit

// Intentionally keeps callbacks after cancellation to simulate a late response.
@MainActor private final class DelayedReply: TextProviding {
    var calls: [(TextAssist.TaskKind,String,([String])->Void)] = []
    var fail:((TextAssistFailure)->Void)?
    var isBusy = false
    func request(_ kind: TextAssist.TaskKind, input: String, keywords: [String], apiKey: String,
                 completion: @escaping (Result<[String], Error>) -> Void) {
        precondition(apiKey == "offline-fixture")
        isBusy = true
        fail = { [weak self] error in self?.isBusy=false;completion(.failure(error)) }
        calls.append((kind, input, { [weak self] in self?.isBusy = false; completion(.success($0)) }))
    }
    func cancel() { isBusy = false }
}

@MainActor func runPredictionChecks() {
    let stub = DelayedReply(), opts = Options.shared
    let s = Session(assistant:stub)
    var written = [String]()
    s.onCommit = { written.append($0) }
    opts.key = "offline-fixture"
    opts.next = true
    opts.autoPinyin = true
    defer { opts.key = ""; opts.next = false; opts.autoPinyin = false; s.stop() }
    func press(_ x:String,_ code:UInt16 = 0) {
        let e = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
         windowNumber:0,context:nil,characters:x,charactersIgnoringModifiers:x,isARepeat:false,keyCode:code)!
        precondition(s.handle(e))
    }
    func waitFor(_ n: Int) {
        let end = Date().addingTimeInterval(2)
        while stub.calls.count < n && Date() < end { RunLoop.main.run(until:Date().addingTimeInterval(0.025)) }
        precondition(stub.calls.count == n)
    }
    for c in "nihaoshijie" { press(String(c)) }
    let first = s.buffer.page.first
    precondition(stub.calls.isEmpty)
    waitFor(1)
    precondition(stub.calls[0].0 == .pinyin && stub.calls[0].1 == "nihaoshijie")
    stub.calls[0].2(["你好世界", "拟好十届"])
    precondition(first == s.buffer.page.first && s.buffer.page.contains("拟好十届"))
    s.reset()
    s.buffer.setTranscript("我在复查推导。")
    s.select()
    waitFor(2)
    precondition(stub.calls[1].0 == .continuation && stub.calls[1].1 == "我在复查推导。")
    stub.calls[1].2(["先看量纲。"])
    precondition(s.hint == "先看量纲。" && written == ["我在复查推导。"])
    press("\t",48)
    precondition(s.hint.isEmpty && written == ["我在复查推导。","先看量纲。"])
    s.buffer.setTranscript("下一步先验证。")
    s.select()
    waitFor(3)
    press("w")
    stub.calls[2].2(["这句已经过期。"])
    precondition(s.hint.isEmpty && s.buffer.raw == "w")
    s.reset()
    s.buffer.setTranscript("保留所有原始结果。")
    s.requestHelp()
    precondition(stub.calls[3].0 == .dictation)
    s.stop()
    stub.calls[3].2(["过期的整理稿"])
    precondition(s.buffer.isEmpty && s.hint.isEmpty)
    s.buffer.setTranscript("这是未采纳的建议。")
    s.select()
    waitFor(5)
    stub.calls[4].2(["不应提交。"])
    press("\u{1b}",53)
    precondition(s.hint.isEmpty && written.count == 4)
    s.allowNetwork = false
    for c in "nihaoshijie" { press(String(c)) }
    s.requestHelp()
    RunLoop.main.run(until:Date().addingTimeInterval(0.55))
    precondition(stub.calls.count == 5)
    s.stop()
    s.allowNetwork=true
    opts.autoPinyin=false
    let request=try! TextAssistWire.request(.continuation,input:"这次换个方案。",keywords:[],apiKey:"offline-fixture")
    let body=try! JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
    let instructions=body["instructions"] as! String
    precondition(instructions.contains("非空") && instructions.contains("原作者"))
    precondition(!instructions.contains("翻译、续写") && !instructions.contains("返回空字符串"))
    precondition(!instructions.contains("这次换个方案") && body["store"] as? Bool==false)
    // Exercise the same punctuation and Tab path as the IMK test, without
    // substituting a transcript for a keyboard composition.
    for c in "nihaoshijie" {press(String(c))}
    press(".",47)
    waitFor(6)
    let preceding=written.last!
    precondition(preceding.hasSuffix("。") && stub.calls[5].0 == .continuation && stub.calls[5].1==preceding)
    stub.calls[5].2(["  ",preceding,"希望你一切都好。"])
    precondition(s.hint=="希望你一切都好。" && s.hintIsModel)
    press("\t",48)
    precondition(written.last=="希望你一切都好。" && s.hint.isEmpty && !s.hintIsModel)
    func predict(_ sentence:String) {
        s.reset()
        let start=stub.calls.count
        s.buffer.setTranscript(sentence)
        s.select()
        s.requestHelp()
        precondition(stub.calls.count==start+1 && stub.calls.last!.0 == .continuation)
    }
    for (sentence,expected) in [
        ("我们下周去见客户。","几点出发比较合适？"),
        ("我刚到宿舍了。","先给你报个平安。"),
        ("讨论改到下周一。","这个时间你方便吗？"),
        ("测量数据出现异常。","需要再核对一下输入条件吗？")
    ] {
        predict(sentence)
        stub.fail?(.noCandidate)
        precondition(!s.hintIsModel && s.hint==expected && written.last==sentence)
        press("\t",48)
        precondition(written.last==expected && s.hint.isEmpty)
    }
    predict("我们还没决定去哪里。")
    stub.fail?(.noCandidate)
    precondition(s.hint.isEmpty)
    func tab(_ flags:NSEvent.ModifierFlags=[])->Bool {
        s.handle(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:0,
            context:nil,characters:"\t",charactersIgnoringModifiers:"\t",isARepeat:false,keyCode:48)!)
    }
    precondition(!tab())
    predict("先把几组样本对照一下。")
    stub.calls.last!.2(["。","先把几组样本对照一下！","可疑\t内容","\u{202e}危险"])
    precondition(s.hint.isEmpty)
    predict("报告已经发过去了。")
    stub.fail?(.network)
    precondition(!s.hintIsModel && s.hint.contains("打开"))
    precondition(!tab(.shift) && written.last=="报告已经发过去了。")
    predict("这些数据刚刚算好。")
    s.canContinueText={false}
    stub.calls.last!.2(["你先看一下。"])
    precondition(s.hint.isEmpty)
    s.canContinueText={true}
    predict("这些数据需要再核实。")
    stub.calls.last!.2(["你先看一下。"])
    precondition(s.hintIsModel)
    s.canContinueText={false}
    press("\t",48)
    precondition(s.hint.isEmpty && written.last=="这些数据需要再核实。")
    s.canContinueText={true}
    predict("我们再核实一遍。")
    stub.calls.last!.2(["你先看一下。"])
    s.allowNetwork=false
    precondition(!tab() && s.hint.isEmpty && written.last=="我们再核实一遍。")
    s.allowNetwork=true
    s.reset()
    s.onCommit={ [weak s] _ in s?.reset() }
    s.buffer.setTranscript("刚才突然切换了窗口。")
    let lastCount=stub.calls.count
    s.select()
    s.requestHelp()
    precondition(lastCount==stub.calls.count)
}
