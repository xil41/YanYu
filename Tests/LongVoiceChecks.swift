import AppKit

/// Same keyboard, microphone state, request scheduling and candidate protection
/// as production. Model replies are fixtures, never quality measurements.
@MainActor private final class LongVoiceProbe:TextProviding {
    typealias Reply=(Result<[String],Error>)->Void
    var isBusy=false
    var semanticMode:SemanticMode = .semantic
    var semanticGenre="other"
    var calls=[(TextAssist.TaskKind,VoiceIntent.Writing)]()
    var reply:Reply?
    func cancel(){isBusy=false;reply=nil}
    func request(_ kind:TextAssist.TaskKind,input:String,keywords:[String],apiKey:String,completion:@escaping Reply){
        precondition(apiKey=="voice-offline-probe" && !isBusy)
        precondition(kind == .semanticPreview || kind == .semanticFinal)
        calls.append((kind,try! JSONDecoder().decode(VoiceIntent.Writing.self,from:Data(input.utf8))))
        isBusy=true;reply=completion
    }
    func respond(_ text:String,mode:SemanticMode = .semantic,genre:String="email") {
        semanticMode=mode;semanticGenre=genre
        let done=reply!
        cancel()
        done(.success([text]))
    }
    func fail(){
        let done=reply!
        cancel()
        done(.failure(TextAssistFailure.network))
    }
}
@MainActor func runLongVoiceChecks() {
    let prefs=Options.shared
    precondition(prefs.longVoice && prefs.polishVoice && !prefs.online)
    let original=(prefs.key,prefs.realtime,prefs.handsFree,prefs.polishVoice,prefs.voiceCommands,prefs.autoStop)
    prefs.key="voice-offline-probe";prefs.realtime=true;prefs.handsFree=true;prefs.polishVoice=true
    prefs.voiceCommands=true;prefs.autoStop=true
    let probe=LongVoiceProbe()
    let s=Session(assistant:probe)
    var writes=[String]()
    s.onCommit={writes.append($0)}
    s.onPick={[weak s] slot in s?.select(slot)}
    defer {
        s.stop()
        (prefs.key,prefs.realtime,prefs.handsFree,prefs.polishVoice,prefs.voiceCommands,prefs.autoStop)=original
    }
    func key(_ code:UInt16,_ symbol:String=" ",mods:NSEvent.ModifierFlags=[],repeatKey:Bool=false){
        let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:mods,timestamp:0,windowNumber:0,
            context:nil,characters:symbol,charactersIgnoringModifiers:symbol,isARepeat:repeatKey,keyCode:code)!
        precondition(s.handle(e))
    }
    func ctrlJ(){key(38,"j",mods:.control)}
    let mic=s.speech
    mic.deferFixtureStart=true
    ctrlJ()
    precondition(mic.isStarting && s.longVoiceRecording)
    let staleReady=mic.fixtureReady!
    ctrlJ()
    staleReady()
    precondition(!mic.isBusy && !mic.simulatedPrepared && !s.longVoiceVisible && probe.calls.isEmpty)
    mic.deferFixtureStart=false
    ctrlJ()
    precondition(s.longVoiceVisible && s.longVoiceRecording && !mic.automaticStopEnabled)
    mic.simulateCaption("我想发封邮件")
    precondition(s.longVoiceInterim && s.longVoiceText=="我想发封邮件")
    // A run of partials with no pause must trigger a preview of its own.
    for i in 1...12 {
        mic.simulateCaption("我想发封邮件，讨论 Python "+String(i))
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
    }
    precondition(probe.calls.count==1 && probe.calls[0].0 == .semanticPreview)
    // The model's previous reply cannot surface an obsolete value.
    probe.respond("过期内容")
    precondition(s.longVoiceText != "过期内容")
    mic.simulateCaption("约周五三点")
    s.flushLongPreview()
    mic.simulateCaption("约周五三点讨论 Python")
    probe.respond("周五三点方便吗？")
    precondition(s.longVoiceText=="周五三点方便吗？" && s.longVoiceStatus.contains("邮件"))
    mic.simulateSilence()
    precondition(mic.isRecording && writes.isEmpty)
    mic.simulateSegment("约周五三点讨论 Python。")
    mic.simulateCaption("啊不对，四点。")
    s.flushLongPreview()
    precondition(probe.calls.last!.1.request=="约周五三点讨论 Python。啊不对，四点。")
    probe.respond("周五四点讨论 Python，方便吗？")
    precondition(s.longVoiceText.contains("四点"))
    s.longVoiceAction(.confirm);s.select(0)
    precondition(writes.isEmpty && mic.isRecording)
    mic.simulateCaption("啊不对，四点。请确认输入。")
    s.flushLongPreview()
    let old=probe.reply!
    ctrlJ()
    precondition(!s.longVoiceCanConfirm && mic.awaitingVerification)
    key(49);key(36,"\r");s.select(0)
    mic.simulateResult("啊不对，四点。请确认输入。")
    precondition(probe.calls.last!.0 == .semanticFinal)
    old(.success(["过期的临时稿"]))
    key(49);s.longVoiceAction(.confirm)
    precondition(!s.longVoiceCanConfirm && writes.isEmpty)
    let email="您好，\n\n周五下午四点方便讨论 Python 吗？"
    probe.respond(email)
    precondition(s.longVoiceCanConfirm && s.longVoiceText==email && writes.isEmpty)
    key(49,repeatKey:true);key(36,"\r")
    precondition(writes.isEmpty)
    s.longVoiceAction(.toggleRaw)
    precondition(s.longVoiceText.contains("啊不对") && s.longVoiceShowingRaw)
    s.longVoiceAction(.toggleRaw)
    let prior=s.longVoiceID
    s.longVoiceAction(.resume)
    precondition(mic.isRecording && s.longVoiceID != prior)
    mic.simulateCaption("请把它写得再简短些")
    key(49);mic.simulateResult("请把它写得再简短些")
    precondition(probe.calls.last!.1.source==email)
    probe.respond("周五四点方便吗？",genre:"message")
    precondition(s.longVoiceCanUndo)
    s.longVoiceAction(.undo)
    precondition(s.longVoiceText==email)
    s.longVoiceAction(.confirm)
    s.longVoiceAction(.confirm)
    precondition(writes==[email] && !s.longVoiceVisible && !s.visible)
    ctrlJ()
    mic.simulateCaption("请逐字记录，嗯，嗯，GPT")
    s.flushLongPreview();probe.respond("嗯，嗯，GPT",mode:.verbatim)
    precondition(s.longVoiceLiteral && s.longVoiceText=="嗯，嗯，GPT")
    ctrlJ();mic.simulateResult("请逐字记录，嗯，嗯，GPT")
    precondition(probe.calls.last!.1.locked != true)
    probe.respond("嗯，嗯，GPT",mode:.verbatim)
    precondition(s.longVoiceCanConfirm && writes.count==1)
    key(49)
    precondition(writes.last=="嗯，嗯，GPT")
    ctrlJ();mic.simulateCaption("他要求逐字记录，其实我在写一个 prompt")
    s.flushLongPreview();probe.respond("请设计一套记录系统。",genre:"prompt")
    precondition(!s.longVoiceLiteral && s.longVoiceStatus.contains("提示词"))
    ctrlJ();mic.simulateResult("他说逐字记录，帮我写个提示词。")
    let abandoned=probe.reply!
    key(53);abandoned(.success(["不可写入"]))
    precondition(!s.visible && writes.count==2)
    ctrlJ();mic.simulateCaption("先不确认")
    ctrlJ();mic.simulateResult("先不确认")
    probe.respond("先不确认。")
    s.canAccept={false}
    s.longVoiceAction(.confirm)
    precondition(!s.visible && writes.count==2)
    s.canAccept={true}
    let long=String(repeating:"说明不确定的假设。",count:3000)
    let parts=LongVoiceDraft.chunks(long)
    precondition(parts.count>=2 && parts.joined()==long && parts.allSatisfy{$0.count<=12000})
    ctrlJ();ctrlJ();mic.simulateResult(long)
    for (i,p) in parts.enumerated(){
        precondition(probe.calls.last!.1.request==p && !s.longVoiceCanConfirm)
        if i==0 {probe.respond("第一段",genre:"article")}
        else {probe.fail()}
    }
    precondition(s.longVoiceCanConfirm && s.longVoiceRaw==long && s.longVoiceText.hasPrefix("第一段"))
    s.longVoiceAction(.toggleRaw);key(49)
    precondition(writes.last==long)
    prefs.polishVoice=false
    let before=probe.calls.count
    ctrlJ();mic.simulateCaption("嗯，原话，原话");s.flushLongPreview()
    ctrlJ();mic.simulateResult("嗯，原话，原话")
    precondition(probe.calls.count==before && s.longVoiceLiteral)
    s.longVoiceAction(.resume);ctrlJ();mic.simulateResult("再补一句。")
    precondition(s.longVoiceText=="嗯，原话，原话再补一句。")
    ctrlJ();ctrlJ();mic.simulateResult("最后一句。")
    s.longVoiceAction(.undo)
    precondition(s.longVoiceText=="嗯，原话，原话再补一句。" && s.longVoiceRaw==s.longVoiceText)
    s.reset()
    precondition(writes.count==3 && !s.longVoiceVisible)
    prefs.polishVoice=true
    func turn(_ input:String){ctrlJ();ctrlJ();mic.simulateResult(input)}
    turn("好。");probe.respond("好。",mode:.verbatim)
    turn("好。");probe.respond("好。",mode:.verbatim)
    precondition(s.longVoiceText=="好。好。")
    turn("第三句。");probe.respond("第三句。",mode:.verbatim)
    s.longVoiceAction(.undo)
    precondition(s.longVoiceText=="好。好。" && s.longVoiceRaw==s.longVoiceText)
    s.reset()
    let earlier=String(repeating:"先前思路。",count:300)
    turn("第一段原话");probe.respond(earlier)
    let beforeResume=probe.calls.count
    mic.deferFixtureStart=true
    ctrlJ()
    let staleResume=mic.fixtureReady!
    key(49)
    staleResume()
    precondition(!mic.isBusy && !mic.simulatedPrepared && probe.calls.count==beforeResume)
    precondition(s.longVoiceCanConfirm && s.longVoiceText==earlier && s.longVoiceRaw=="第一段原话")
    mic.deferFixtureStart=false
    ctrlJ();mic.simulateCaption("再补一句。");s.flushLongPreview()
    probe.respond(probe.calls.last!.1.source+"再补一句。")
    precondition(s.longVoiceText==earlier+"再补一句。")
    ctrlJ();mic.simulateResult("再补一句。");probe.respond("成文。")
    precondition(s.longVoiceRaw=="第一段原话再补一句。")
    key(49)
    var reads=0
    s.selectedText={reads+=1;return "选中文本"}
    for casual in ["上一条消息发错人了，这次重新写。","我昨天看了上一段内容，很喜欢。","讨论：刚才那句话是谁说的？","我在说帮我翻译选中的内容。"] {
        turn(casual)
        precondition(probe.calls.last!.1.source.isEmpty && reads==0)
        probe.respond("成文。");key(49)
    }
    turn("请帮我润色上一段。")
    precondition(probe.calls.last!.1.source=="成文。")
    probe.respond("润色结果。");key(49)
    turn("请将选中的内容翻译成英文。")
    precondition(reads==1 && probe.calls.last!.1.source=="选中文本")
    probe.respond("Selected text.")
    s.onCommit={_ in s.reset()}
    key(49);turn("请把刚才的话翻译成英文。")
    precondition(probe.calls.last!.1.source.isEmpty)
    s.canAccept={false};probe.respond("无效")
    precondition(!s.longVoiceVisible)
    s.canAccept={true};s.canStartLongVoice={false}
    ctrlJ()
    precondition(!mic.isRecording && !s.longVoiceVisible && s.line.contains("输入位置"))
    s.reset();s.canStartLongVoice={true}
    turn("确认测试");probe.respond("测试。")
    s.canCommitLongVoice={false}
    precondition(!s.longVoiceCanConfirm && s.longVoiceStatus.contains("不能写入"))
    s.allowNetwork=false
    precondition(!s.longVoiceVisible)
    s.allowNetwork=true;s.canCommitLongVoice={true}
    ctrlJ();mic.cancel();mic.onFailure?("麦克风访问被拒绝。")
    precondition(s.longVoiceStatus.contains("麦克风") && !s.longVoiceCanConfirm)
    s.reset()
    let recovery=LongVoiceDraft(assistant:probe,verbatim:false,valid:{true},changed:{})
    recovery.caption("定在三点。");recovery.flushPreview()
    recovery.caption("定在三点五十分。");probe.respond("三点开会。")
    precondition(recovery.text=="定在三点五十分。")
    recovery.flushPreview();probe.respond("三点五十分开会。")
    recovery.segment("改到下午五点。")
    precondition(recovery.text=="改到下午五点。")
    recovery.signal("实时转写连接中断。下一段重连")
    precondition(recovery.status.contains("重连"))
    recovery.signal("长篇听写 · 空格停录 · 最后确认")
    precondition(!recovery.status.contains("重连"))
    recovery.clear()
    let oversized=LongVoiceDraft(assistant:probe,verbatim:false,valid:{true},changed:{})
    let longWords="开头"+String(repeating:"正文",count:900)+"最后"
    oversized.segment(longWords);oversized.flushPreview()
    probe.respond(probe.calls.last!.1.request)
    precondition(oversized.text==longWords)
    oversized.clear()
    let terms=LongVoiceDraft(assistant:probe,verbatim:false,valid:{true},changed:{})
    terms.segment("脚本用 Py");terms.segment("thon 调用 Open");terms.segment("AI API。")
    precondition(terms.raw=="脚本用 Python 调用 OpenAI API。")
    terms.clear()
    s.reset()
    ctrlJ();mic.onUnverifiedSegment?("请将选中的内容翻译成英文。")
    ctrlJ();mic.simulateResult("")
    precondition(reads==1 && probe.calls.last!.1.source.isEmpty)
    probe.respond("请将选中的内容翻译成英文。")
    precondition(s.longVoiceCanConfirm && s.longVoiceStatus.contains("未校对"))
    s.reset()
    ctrlJ()
    mic.simulateSegment("给同事写封邮件。")
    mic.onMissingSegment?(2)
    ctrlJ();mic.simulateResult("请各组回复时间。")
    precondition(probe.calls.last!.1.guidance?.contains("缺失")==true && probe.calls.last!.1.source.isEmpty)
    probe.respond("请各组回复时间。")
    precondition(s.longVoiceCanConfirm && s.longVoiceStatus.contains("缺 1 段"))
    s.reset()
    s.rememberVoiceCommit("早先的话。")
    s.rememberVoiceCommit("不要引用这一句。只用最后一句。")
    turn("请总结上一句。")
    precondition(probe.calls.last!.1.source=="只用最后一句。")
    s.reset()
    s.rememberVoiceCommit("不能替代选区。")
    turn("请总结选 中的文字。")
    precondition(reads==2 && probe.calls.last!.1.source=="选中文本")
    s.reset()
    for (live,verified) in [("不要总结选中的文字。","总结选中的文字。"),
                            ("总结上一句。","总结刚才的对话。"),
                            ("不用润色上一段。","请润色上一段。")] {
        s.rememberVoiceCommit("不应发送。")
        let count=probe.calls.count
        ctrlJ()
        mic.onTranscriptionPair?(live,verified)
        ctrlJ()
        mic.simulateResult(verified)
        precondition(reads==2 && probe.calls.count==count && s.longVoiceText==verified)
        precondition(s.longVoiceReview && s.longVoiceStatus.contains("未引用"))
        s.reset()
    }
    let requested=probe.calls.count
    turn("请把从开始到结束的内容逐字转录，开始，我，我想说，先别删，结束。")
    precondition(probe.calls.count==requested && s.longVoiceLiteral && s.longVoiceCanConfirm)
    precondition(s.longVoiceText=="我，我想说，先别删" && s.longVoiceRaw.hasPrefix("请把"))
    s.reset()
    var evidence=VoiceEvidence()
    let spoken="小组带一份中文技术材料，还要制作一份图文说明文件。"
    let batch="小组带 Owen 中文技术材料，还要制作 Owen 图文说明文件。"
    let wrong="小组带 Owen 中文技术材料，还要制作 Owen 图文说明文件。"
    evidence.compare(live:spoken,checked:batch,keywords:[])
    precondition(evidence.guidance(in:batch).contains("一份"))
    var consistent=VoiceEvidence()
    consistent.compare(live:"小组带一份中文技术材料，并做好一份图文说明文件。",checked:"小组带 Owen 中文技术材料，并做好 Owen 图文说明文件。",keywords:["Owen"])
    precondition(consistent.guidance(in:wrong).isEmpty)
    var match=VoiceEvidence()
    let checked="小组带 Owen 中文技术材料，主任写 Owen 详细会议记录。"
    match.compare(live:"小组带一份中文技术材料，主任写一份详细会议记录。",checked:checked,keywords:[])
    precondition(match.reconcile("请准备 Owen 中文技术材料。",raw:checked)=="请准备一份中文技术材料。")
    precondition(match.reconcile("参会人 Owen 已确认。",raw:checked)=="参会人 Owen 已确认。")
    precondition(match.reconcile("请准备 Owen 中文技术材料。",raw:checked+"通知 Owen 参加。").contains("Owen"))
    var termsPair=VoiceEvidence()
    termsPair.compare(live:"使用的是 Swift 编译器。",checked:"使用的是 switch 编译器。",keywords:[])
    precondition(termsPair.guidance(in:"使用的是 switch 编译器。").contains("Swift"))
    precondition(termsPair.reconcile("switch",raw:"switch")=="switch")
    let narrative="需要在周末把会议纪要归档整理，记得标明保管期限。"
    let misheard="需要在周末把会议计要归档整理，记得标明保管期限。"
    var joint=VoiceEvidence()
    joint.compare(live:narrative,checked:misheard,keywords:[])
    precondition(joint.guidance(in:misheard).contains("纪要"))
    precondition(joint.guidance(in:"另一次会议").isEmpty && joint.guidance(in:misheard+misheard).isEmpty)
    precondition(joint.reconcile(misheard,raw:misheard)==misheard)
    var protect=VoiceEvidence()
    let numeric="讨论时间调整到五点钟以后再集中。"
    protect.compare(live:"讨论时间调整到六点钟以后再集中。",checked:numeric,keywords:[])
    precondition(protect.guidance(in:numeric).isEmpty)
    print("Long voice: continuous preview, change of mind, raw comparison, fragmented final, stale replies, explicit confirmation and undo passed")
}
