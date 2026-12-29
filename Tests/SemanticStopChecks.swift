import AppKit

// The real partial-caption handler and capture queue run here. The text
// provider supplies explicit, offline decisions. Never use a device or API.
@MainActor func runSemanticStopChecks() {
    let prefs=Options.shared
    let original=(prefs.key,prefs.polishVoice,prefs.realtime,prefs.handsFree,prefs.autoStop)
    precondition(!prefs.online)
    prefs.key="voice-example"
    prefs.polishVoice=true
    prefs.realtime=true
    prefs.handsFree=true
    prefs.autoStop=true
    let formatter=DictationFixture(), s=Session(assistant:formatter)
    let mic=s.speech
    var committed=[String]()
    s.onPick={ [weak s] i in s?.select(i) }
    s.onCommit={committed.append($0)}
    s.canInsertSpeech={true}
    defer {
        s.stop()
        (prefs.key,prefs.polishVoice,prefs.realtime,prefs.handsFree,prefs.autoStop)=original
    }
    func wait(_ ready:()->Bool) {
        let end=Date().addingTimeInterval(2.5)
        while !ready() && Date()<end {RunLoop.main.run(until:Date().addingTimeInterval(0.005))}
        precondition(ready())
    }
    func pcm(_ duration:Int,_ amplitude:Double,hz:Double=220) {
        let samples=(0..<(duration*24)).map { i in
            Int16(amplitude*sin(2 * Double.pi * hz * Double(i) / 24000)).littleEndian
        }
        mic.simulatePCM(speechFrame(samples.withUnsafeBytes{Data($0)}))
    }
    let phrase="请问他几点下班，回来想吃什么？"
    func start() {
        s.reset()
        s.voiceButton()
        pcm(400,1800)
        precondition(mic.isRecording)
    }
    // A stable caption must reach the formatter BEFORE any physical stop.
    start()
    mic.simulateCaption(phrase)
    wait { formatter.isBusy }
    precondition(mic.isRecording && formatter.input==phrase && committed.isEmpty)
    pcm(600,60,hz:120)
    formatter.answer(phrase,ready:true,turn:.complete)
    precondition(mic.isRecording && s.line.contains("等待停顿") && committed.isEmpty)
    pcm(1300,60,hz:120)
    wait { mic.simulatedPrepared }
    precondition(mic.awaitingVerification && s.line.contains("已停录") && committed.isEmpty)
    mic.onStreamFinal?(phrase)
    mic.simulateResult(phrase)
    precondition(formatter.count==1 && committed==[phrase])
    committed=[]
    // If the sentence is unfinished, give the speaker more than two seconds.
    start()
    let lead="请问他几点下班，还有"
    mic.simulateCaption(lead)
    wait {formatter.isBusy}
    formatter.answer(lead,ready:false,turn:.continuing)
    pcm(2300,0)
    RunLoop.main.run(until:Date().addingTimeInterval(0.02))
    precondition(mic.isRecording && s.line.contains("等你继续"))
    mic.simulateCaption(phrase)
    pcm(400,1800)
    pcm(2000,0)
    wait {mic.simulatedPrepared}
    mic.simulateResult(phrase)
    precondition(formatter.isBusy && formatter.input==phrase)
    formatter.answer(phrase,ready:false,turn:.complete)
    precondition(committed.isEmpty && s.buffer.voice)
    // A late answer to a superseded caption cannot stop or insert.
    start()
    mic.simulateCaption(phrase)
    wait {formatter.isBusy}
    let stale=formatter.finish!
    mic.simulateCaption(phrase+"还要再确认。")
    precondition(!formatter.isBusy)
    formatter.turnState = .complete
    stale(.success([phrase]))
    pcm(1900,0)
    RunLoop.main.run(until:Date().addingTimeInterval(0.02))
    precondition(mic.isRecording && committed.isEmpty)
    s.reset()
    // Even a stalled assistant cannot keep the microphone open.
    start()
    mic.simulateCaption(phrase)
    wait {formatter.isBusy}
    pcm(2500,0)
    wait {mic.simulatedPrepared}
    precondition(mic.awaitingVerification && committed.isEmpty)
    s.reset()
    // No speculative text request with auto-stop, realtime or polishing off.
    for (a,r,p) in [(false,true,true),(true,false,true),(true,true,false)] {
        prefs.autoStop=a; prefs.realtime=r; prefs.polishVoice=p
        let count=formatter.count
        start()
        mic.simulateCaption(phrase)
        RunLoop.main.run(until:Date().addingTimeInterval(0.36))
        precondition(formatter.count==count && !formatter.isBusy)
    }
    print("Early text decision, noisy stop, incomplete thought, stale caption, one-call reuse and privacy switches passed")
}
