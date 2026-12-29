import AppKit

@MainActor func runSessionChecks() {
    var ctx = ContinuationContext()
    ctx.append("明天开会")
    precondition(!ctx.eligible)
    ctx.append("。")
    precondition(ctx.eligible)
    ctx.forget()
    for sample in ["验证码为123456。", "密码在这里。", "打开 https://example.org。", "测试 user@example.org。"] {
        ctx.append(sample)
        precondition(!ctx.eligible)
        ctx.forget()
    }
    ctx.append(String(repeating:"字",count:400) + "！")
    precondition(ctx.tail.count == 240 && ctx.eligible)
    precondition(Session.safeLine("ls\npwd\r\u{1b}hello") == "ls pwd hello")
    let s = Session()
    var result = ""
    s.onCommit = { result += $0 }
    func press(_ x:String,_ code:UInt16 = 0,mods:NSEvent.ModifierFlags = []) -> Bool {
        s.handle(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:mods,timestamp:0,
         windowNumber:0,context:nil,characters:x,charactersIgnoringModifiers:x,isARepeat:false,keyCode:code)!)
    }
    precondition(!Options.shared.online)
    for c in "nihao" { precondition(press(String(c))) }
    precondition(press(" ",49))
    precondition(result=="你好")
    for c in "QCD" { precondition(press(String(c))) }
    precondition(press("\r",36))
    precondition(result=="你好QCD")
    s.buffer.setTranscript("第一个稿子。")
    s.buffer.addSuggestions(["第二个稿子。"])
    precondition(press(" ",49))
    precondition(result=="你好QCD第二个稿子。")
    precondition(!press("q",12,mods:.command))
    precondition(press("v",9,mods:[.control,.shift]) && !s.speech.isBusy)
    s.reset()
    s.allowNetwork = false
    Options.shared.key = "synthetic-unused"
    s.voiceButton()
    precondition(!s.speech.isBusy)
    Options.shared.key = ""
    s.stop()
}
