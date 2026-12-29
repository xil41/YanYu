#if OFFLINE_CHECKS
import AppKit

@MainActor private final class BackgroundVoiceProbe:TextProviding {
    typealias Reply=(Result<[String],Error>)->Void
    var reply:Reply?
    var isBusy:Bool {reply != nil}
    var requests=[VoiceIntent.Writing]()
    func cancel(){reply=nil}
    func request(_ kind:TextAssist.TaskKind,input:String,keywords:[String],apiKey:String,completion:@escaping Reply) {
        precondition(!isBusy && kind.isSemantic && apiKey=="background-offline")
        requests.append(try! JSONDecoder().decode(VoiceIntent.Writing.self,from:Data(input.utf8)))
        reply=completion
    }
    func respond(_ text:String) {
        let done=reply!
        cancel()
        done(.success([text]))
    }
}

@MainActor func backgroundSessionChecks() {
    let prefs=Options.shared
    let saved=(prefs.key,prefs.longVoice,prefs.polishVoice,prefs.realtime,prefs.voiceCommands)
    prefs.key="background-offline"
    prefs.longVoice=true
    prefs.polishVoice=true
    prefs.realtime=true
    prefs.voiceCommands=true
    let origin=Session(assistant:BackgroundVoiceProbe())
    let probe=BackgroundVoiceProbe()
    let voice=Session(assistant:probe)
    let mic=voice.speech
    defer {
        voice.stop()
        origin.stop()
        (prefs.key,prefs.longVoice,prefs.polishVoice,prefs.realtime,prefs.voiceCommands)=saved
    }
    var attached=true, accepted=true, allowWrite=true, permissionPending=true
    var reads=0, updates=0, attempts=0, remembers=0, starts=0
    var writes=[String]()
    voice.keepsLongVoice=true
    voice.canAccept={attached}
    voice.canStartLongVoice={attached}
    voice.canCommitLongVoice={attached && accepted}
    voice.onUpdate={updates+=1}
    voice.onCommit={_ in preconditionFailure("Independent dictation wrote through an unverified client")}
    voice.onPick={ [weak voice] i in voice?.select(i) }
    voice.selectedText={reads+=1;return "测试选区"}
    voice.commitLongVoice={ [weak voice] text in
        attempts+=1
        guard attached && accepted && allowWrite else{return false}
        voice?.select(0) // simulate IMK re-entry during insertion
        writes.append(text)
        return true
    }
    voice.onVerifiedVoiceCommit={ [weak origin] text in
        remembers+=1
        origin?.rememberVoiceCommit(text)
    }
    origin.deferFirstVoice={permissionPending}
    origin.beginIndependentVoice={ [weak origin, weak voice] in
        starts+=1
        voice!.inheritVoiceContext(from:origin!)
        voice!.voiceButton()
    }
    func key(_ code:UInt16,_ symbols:String=" ",mods:NSEvent.ModifierFlags=[])->Bool {
        voice.handle(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:mods,timestamp:0,windowNumber:0,
            context:nil,characters:symbols,charactersIgnoringModifiers:symbols,isARepeat:false,keyCode:code)!)
    }
    func leave() {
        attached=false
        let previous=updates
        voice.setLongVoiceAway(true)
        precondition(voice.longVoiceAway && previous==updates && mic.canContinueVoice())
    }
    func returnToEditor() {
        attached=true
        voice.setLongVoiceAway(false)
        precondition(!voice.longVoiceAway)
    }
    func finish(_ text:String) {
        voice.longVoiceAction(.stop)
        precondition(mic.awaitingVerification && !voice.longVoiceCanConfirm)
        mic.simulateResult(text)
    }
    origin.rememberVoiceCommit("原输入框的句子。")
    origin.voiceButton()
    precondition(starts==0 && !mic.isRecording)
    permissionPending=false
    origin.voiceButton()
    precondition(starts==1 && !origin.speech.isRecording && voice.longVoiceRecording)
    let id=voice.longVoiceID
    mic.simulateCaption("帮我写通知")
    voice.flushLongPreview()
    precondition(!key(48,"\t",mods:.command) && mic.isRecording)
    attached=false // an IMK target check may run before the deactivation notification
    precondition(mic.canContinueVoice())
    leave()
    voice.finishEditing()
    precondition(!key(49) && !key(53) && !key(38,"j",mods:.control))
    probe.respond("请留意以下通知。")
    precondition(voice.longVoiceID==id && voice.longVoiceRecording && voice.longVoiceText=="请留意以下通知。")
    mic.simulateSegment("帮我写通知。")
    mic.simulateCaption("改成邀请。")
    voice.flushLongPreview()
    precondition(probe.requests.last!.request.contains("改成邀请") && probe.requests.last!.source.isEmpty)
    probe.respond("欢迎参加活动。")
    finish("改成邀请。")
    precondition(probe.requests.last!.source.isEmpty && reads==0)
    probe.respond("诚邀您参加周五的活动。")
    precondition(voice.longVoiceReview && !voice.longVoiceCanConfirm && !voice.longVoiceCanResume)
    precondition(voice.longVoiceStatus.contains("原输入框"))
    voice.longVoiceAction(.toggleRaw)
    precondition(voice.longVoiceShowingRaw && voice.longVoiceText.contains("改成邀请"))
    voice.longVoiceAction(.toggleRaw)
    voice.longVoiceAction(.confirm)
    voice.longVoiceAction(.resume)
    voice.voiceButton()
    precondition(!mic.isRecording && attempts==0 && writes.isEmpty)
    returnToEditor()
    accepted=false
    voice.longVoiceAction(.confirm)
    precondition(attempts==0 && voice.longVoiceID==id)
    accepted=true
    allowWrite=false
    voice.longVoiceAction(.confirm)
    precondition(attempts==1 && voice.longVoiceID==id && voice.longVoiceCanConfirm && remembers==0)
    allowWrite=true
    voice.longVoiceAction(.confirm)
    voice.longVoiceAction(.confirm)
    precondition(writes==["诚邀您参加周五的活动。"] && attempts==2 && remembers==1 && !voice.longVoiceVisible)

    // Only the originating editor's verified history may reach a later command.
    origin.voiceButton()
    finish("请帮我润色上一段。")
    precondition(probe.requests.last!.source==writes[0])
    probe.respond("欢迎您参加周五的活动。")
    voice.longVoiceAction(.resume)
    leave()
    finish("改成周日。")
    probe.respond("欢迎您参加周日的活动。")
    voice.longVoiceAction(.undo)
    precondition(voice.longVoiceText=="欢迎您参加周五的活动。" && !voice.longVoiceCanConfirm)
    voice.longVoiceAction(.cancel)
    precondition(!voice.longVoiceVisible && !voice.longVoiceAway)

    let selectionRequest="请将选中的内容翻译成英文。"
    returnToEditor()
    origin.voiceButton()
    finish(selectionRequest)
    precondition(reads==1 && probe.requests.last!.source=="测试选区")
    voice.longVoiceAction(.cancel)
    for command in [selectionRequest,"请把刚才的话翻译成英文。"] {
        origin.voiceButton()
        leave()
        mic.simulateCaption(command)
        returnToEditor()
        finish(command)
        precondition(reads==1 && probe.requests.last!.source.isEmpty)
        let late=probe.reply!
        leave()
        voice.longVoiceAction(.cancel)
        late(.success(["过期回复"]))
        precondition(!voice.longVoiceVisible && writes.count==1)
        returnToEditor()
    }
    origin.voiceButton()
    leave()
    mic.onMissingSegment?(1)
    finish("请通知大家。")
    probe.respond("请大家留意。")
    precondition(voice.longVoiceStatus.contains("缺 1 段") && !voice.longVoiceCanConfirm)
    returnToEditor()
    precondition(key(49) && writes.count==2 && remembers==1)
    origin.voiceButton()
    leave()
    voice.allowNetwork=false
    precondition(!mic.isRecording && !voice.longVoiceVisible && !voice.longVoiceAway)
    voice.allowNetwork=true
    returnToEditor()
    prefs.longVoice=false
    let count=starts
    origin.voiceButton()
    precondition(starts==count && origin.speech.isRecording && !mic.isRecording)
    origin.canAccept={false}
    precondition(!origin.speech.canContinueVoice())
    print("Background voice capture, review, cancellation, context isolation and explicit origin-only insertion passed")
}
#endif
