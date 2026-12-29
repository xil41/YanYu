import AppKit

@MainActor func windowDictationChecks() {
    let options=Options.shared
    let saved=(options.key,options.longVoice,options.polishVoice,options.realtime)
    options.key="offline-dictation"
    options.longVoice=true
    options.polishVoice=false
    options.realtime=true
    defer {(options.key,options.longVoice,options.polishVoice,options.realtime)=saved}
    func key(_ code:UInt16,_ mods:NSEvent.ModifierFlags=[])->NSEvent {
        NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:mods,timestamp:0,windowNumber:0,
            context:nil,characters:" ",charactersIgnoringModifiers:" ",isARepeat:false,keyCode:code)!
    }
    let first=NSObject(), other=NSObject(), caret=NSRange(location:3,length:0)
    let origin=VoiceOrigin(client:first,pid:10,bundle:"test",range:caret)!
    var focused=first, position=caret, secure=false, allowWrite=false
    var writes=[String](), presented=0, closed=0
    func make(_ s:Session) -> WindowDictation {
        WindowDictation(session:s, destination:{
            origin.matches(client:focused,pid:10,bundle:"test",range:position,secure:secure)
        }, insert:{ text in
            guard allowWrite else {return false}
            writes.append(text)
            return true
        },present:{ _ in presented+=1 },dismiss:{closed+=1})
    }

    let s=Session()
    let run=make(s)
    run.start()
    precondition(s.longVoiceRecording && presented>0 && closed==0)
    let p=presented
    run.focusChanged()
    precondition(presented==p)
    let speech=s.speech
    speech.simulateSegment("先说中文。")
    // Same process, same cursor, different field, then the original field
    // at a different position. Only the original input may confirm.
    focused=other
    run.focusChanged()
    precondition(s.longVoiceAway && s.longVoiceRecording && run.route(key(49))==nil)
    precondition(run.route(key(53))==nil && run.route(key(0))==nil)
    speech.onStatus?("第 2 段已暂存 · 等待重连")
    precondition(s.longVoiceStatus.contains("已暂存"))
    speech.simulateCaption("再说 Python。")
    precondition(run.route(key(38,.control))==true && speech.awaitingVerification)
    precondition(s.longVoiceStatus.contains("已暂存"))
    speech.onStatus?("第 2 段已恢复")
    precondition(!s.longVoiceStatus.contains("已暂存"))
    speech.simulateResult("再说 Python。")
    precondition(s.longVoiceReview && !s.longVoiceCanConfirm && !s.longVoiceCanResume)
    let original=s.longVoiceText
    precondition(original.contains("先说中文") && original.contains("Python"))
    run.stopOrResume()
    precondition(!speech.isRecording && writes.isEmpty)
    focused=first
    position.location+=1
    run.focusChanged()
    precondition(s.longVoiceAway && run.route(key(49))==nil)
    position=caret
    secure=true
    run.focusChanged()
    precondition(s.longVoiceAway && !s.longVoiceCanConfirm)
    secure=false
    run.focusChanged()
    precondition(!s.longVoiceAway && s.longVoiceCanConfirm && writes.isEmpty)
    precondition(run.route(key(49))==true && s.longVoiceText==original && writes.isEmpty)
    allowWrite=true
    // The app switches immediately before the confirm click.
    focused=other
    s.longVoiceAction(.confirm)
    precondition(writes.isEmpty && s.longVoiceVisible)
    focused=first
    run.focusChanged()
    s.longVoiceAction(.confirm)
    precondition(writes==[original] && closed==1 && !s.longVoiceVisible)
    run.cancel()
    run.start()
    precondition(closed==1 && !s.speech.isRecording && run.route(key(49))==nil)
    for _ in 0..<25 {
        let v=Session()
        let d=make(v)
        d.start()
        focused=other
        d.focusChanged()
        v.longVoiceAction(.cancel)
        precondition(!v.longVoiceVisible && !v.speech.isBusy)
        focused=first
        d.focusChanged()
    }
    precondition(closed==26 && writes==[original])
    print("Detached dictation: foreground changes, held audio status, secure input, exact destination and teardown passed")
}

@MainActor private final class ContinuityProbe:TextProviding {
    var isBusy:Bool { false }
    var semanticMode:SemanticMode { .verbatim }
    var semanticGenre:String { "other" }
    var previews=0,finals=0
    func cancel(){}
    func request(_ task: TextAssist.TaskKind,input:String,keywords:[String],apiKey:String,completion:@escaping (Result<[String],Error>)->Void){
        precondition(task.isSemantic && apiKey=="isolated-test")
        if task == .semanticPreview {previews+=1} else {finals+=1}
        let spec=try! JSONDecoder().decode(VoiceIntent.Writing.self,from:Data(input.utf8))
        completion(.success([spec.request]))
    }
}
@MainActor func continuousWindowChecks() {
    let p=Options.shared
    let original=(p.key,p.longVoice,p.realtime,p.polishVoice)
    defer {(p.key,p.longVoice,p.realtime,p.polishVoice)=original}
    p.longVoice=true
    p.realtime=true
    p.polishVoice=true
    p.key="isolated-test"
    let ai=ContinuityProbe()
    let s=Session(assistant:ai)
    var output=[String]()
    var focused=true
    var closed=0
    let host=WindowDictation(session:s,destination:{focused},insert:{text in
        precondition(focused)
        output.append(text)
        return true
    },present:{_ in},dismiss:{closed+=1})
    var n=0
    let paragraphs=(0..<40).map{i in "第"+String(i)+"段，"+String(repeating:"科研语音测试，保留文中的 Python 和 LaTeX 符号。",count:12)}
    let expected=paragraphs.joined()
    s.speech.simulatedSegmentRequest={i,r,reply in
        precondition(i==n && r.value(forHTTPHeaderField:"Authorization")==nil)
        n+=1;reply(.success(paragraphs[i]))
    }
    let second=speechFrame(Array(repeating:Int16(800),count:24000).withUnsafeBytes{Data($0)})
    host.start()
    for i in paragraphs.indices {
        autoreleasepool {
            precondition(s.longVoiceRecording && output.isEmpty && !s.longVoiceCanConfirm)
            focused = i%5==0
            host.focusChanged()
            precondition(focused != s.longVoiceAway)
            s.speech.simulateCaption(paragraphs[i])
            s.flushLongPreview()
            for _ in 0..<45 {s.speech.simulatePCM(second)}
            let deadline=Date().addingTimeInterval(4)
            while (n<i+1 || (i==39 && !s.longVoiceReview)) && Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.001))}
            precondition(n==i+1)
            if i<39 {precondition(s.longVoiceText==paragraphs.prefix(i+1).joined())}
        }
    }
    precondition(!focused && !s.longVoiceCanConfirm && expected==s.longVoiceRaw && expected==s.longVoiceText)
    s.longVoiceAction(.confirm)
    precondition(output.isEmpty && closed==0)
    focused=true
    host.focusChanged()
    precondition(s.longVoiceCanConfirm && output.isEmpty && closed==0)
    s.longVoiceAction(.confirm)
    s.longVoiceAction(.confirm)
    precondition(output==[expected] && closed==1)
    print("Simulated 30 min across focus changes, 40 segments,",expected.count,"characters, exactly one confirmed insert")
}
