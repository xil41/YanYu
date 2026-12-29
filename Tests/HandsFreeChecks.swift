import AppKit

@MainActor final class DictationFixture:TextProviding {
    var isBusy=false
    var readyToInsert=false
    var turnState:SpeechTurnState = .uncertain
    var finish:((Result<[String],Error>)->Void)?
    var input=""
    var count=0
    func request(_ kind:TextAssist.TaskKind,input:String,keywords:[String],apiKey:String,
                 completion:@escaping(Result<[String],Error>)->Void) {
        precondition(apiKey=="voice-example")
        count+=1
        self.input=input
        readyToInsert=false
        turnState = .uncertain
        finish=completion
        isBusy=true
    }
    func cancel(){isBusy=false; readyToInsert=false;finish=nil}
    func answer(_ value:String,ready:Bool, turn:SpeechTurnState = .uncertain) {
        turnState=turn
        let callback=finish!
        finish=nil
        isBusy=false
        readyToInsert=ready
        callback(.success([value]))
    }
}

@MainActor func runHandsFreeChecks() {
    let cloud=DictationFixture(), s=Session(assistant:cloud), prefs=Options.shared
    let mic=s.speech
    precondition(!prefs.online)
    prefs.key="voice-example"
    prefs.polishVoice=true
    prefs.handsFree=true
    defer {s.stop();prefs.key="";prefs.polishVoice=true;prefs.handsFree=true}
    var commits=[String]()
    var valid=true
    s.canInsertSpeech={ valid }
    s.onPick={ [weak s] i in s?.select(i) }
    s.onCommit={commits.append($0)}
    func key(_ code:UInt16, repeated:Bool=false) {
        let flags:NSEvent.ModifierFlags=code==38 ? [.control] : []
        let text=code==38 ? "\n" : code==49 ? " " : "\u{1b}"
        let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,
            windowNumber:0,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:repeated,keyCode:code)!
        precondition(s.handle(event))
    }
    let line="明天下午开会。"
    var inherited=DictationDraft()
    inherited.transform("未校对的数字",source:"未校对的数字",label:"未校对稿")
    for text in ["继续说下一句。","再补充一点。"] {
        _=inherited.apply(text,selected:"")
        precondition(inherited.current?.requiresConfirmation == true)
    }
    key(38)
    precondition(mic.isRecording)
    mic.onPartial?(line)
    precondition(commits.isEmpty && !s.liveCaption.isEmpty)
    key(49)
    precondition(!mic.isRecording && mic.awaitingVerification)
    key(49)
    precondition(mic.awaitingVerification && commits.isEmpty)
    mic.simulateResult(line)
    cloud.answer(line,ready:false)
    precondition(commits.isEmpty && s.buffer.voice)
    key(49,repeated:true)
    precondition(commits.isEmpty)
    key(49)
    precondition(commits==[line] && !s.visible)

    // Neither a provisional transcript nor the early polish may insert text.
    s.reset();commits=[]
    key(38)
    mic.simulateSilence()
    mic.onStreamFinal?(line)
    let requests=cloud.count
    cloud.answer(line,ready:true)
    precondition(commits.isEmpty && mic.awaitingVerification)
    mic.simulateResult(line)
    precondition(commits==[line] && !s.visible && requests==cloud.count)
    mic.simulateResult(line)
    precondition(commits.count==1)
    s.reset();commits=[]
    key(38);mic.simulateSilence();mic.simulateResult("嗯，明天下午开会。")
    cloud.answer(line,ready:true)
    precondition(commits==[line])
    s.reset();commits=[]
    key(38);key(38);mic.simulateResult("明天下午开会，输入。")
    precondition(cloud.input=="明天下午开会")
    cloud.answer(line,ready:false)
    precondition(commits==[line])
    s.reset();commits=[]
    key(38);mic.simulateSilence();mic.onStreamFinal?(line)
    mic.simulateResult("明天下午开会，输入。")
    cloud.answer("明天下午开会，输入。",ready:true)
    precondition(commits.isEmpty && s.buffer.raw.hasSuffix("输入。"))
    s.reset()
    key(38);mic.simulateSilence();mic.simulateResult("我在测试语音输入。")
    cloud.answer("我在测试语音输入。",ready:true)
    precondition(commits.isEmpty && s.buffer.marked.contains("语音输入"))
    key(53)
    key(38);mic.simulateSilence();mic.simulateResult("不要将 0.5 误写成 0.05。")
    cloud.answer("将 0.5 误写成 0.05。",ready:true)
    precondition(commits.isEmpty && s.buffer.marked.hasPrefix("不要"))
    s.reset()
    key(38);mic.simulateSilence();mic.onStreamFinal?("本周三见。")
    mic.simulateResult("本周四见。")
    cloud.answer("本周四见。",ready:true)
    precondition(commits.isEmpty && s.buffer.voice)
    s.reset()
    key(38);mic.simulateSilence();mic.simulateResult(line)
    let obsolete=cloud.finish!
    key(53);obsolete(.success([line]))
    precondition(commits.isEmpty && !s.visible)
    key(38);mic.onPartial?(line);key(53);mic.simulateSilence()
    precondition(!mic.isBusy && !s.visible)
    for enabled in [true,false] {
        prefs.handsFree=enabled;valid = !enabled
        key(38);mic.simulateSilence();mic.simulateResult(line)
        cloud.answer(line,ready:true)
        precondition(commits.isEmpty && s.buffer.voice)
        s.reset()
    }
    prefs.handsFree=true;valid=true
    key(38);mic.onPartial?(line)
    s.canAccept={false}
    mic.simulateSilence()
    precondition(!mic.isBusy && !s.visible && commits.isEmpty)
    s.canAccept={true}
    for c in "nihaoshijie" {s.buffer.type(c)}
    s.expandCandidates(true); key(38)
    precondition(!s.buffer.expanded && cloud.isBusy && cloud.input=="nihaoshijie")
    cloud.answer("你好世界",ready:true)
    precondition(s.buffer.isGPTCandidate("你好世界") && commits.isEmpty)
    print("Voice start, automatic/manual stop, pending Space, draft review, semantic intent, early reply, focus and cancellation passed")
}
