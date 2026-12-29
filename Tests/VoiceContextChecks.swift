import AppKit

@MainActor private final class VoiceFixture: TextProviding {
    struct Call {
        let kind:TextAssist.TaskKind
        let input:String
        let reply:(Result<[String],Error>)->Void
        var json:[String:Any] { try! JSONSerialization.jsonObject(with:Data(input.utf8)) as! [String:Any] }
    }
    var calls:[Call] = []
    var isBusy = false
    var voiceIntent = VoiceIntent.dictate
    func cancel() { isBusy = false }
    func request(_ kind:TextAssist.TaskKind,input:String,keywords:[String],apiKey:String,
                 completion:@escaping(Result<[String],Error>)->Void) {
        precondition(apiKey == "voice-fixture")
        calls.append(Call(kind:kind,input:input,reply:completion))
        isBusy = true
    }
    var last:Call { calls.last! }
    func answer(_ text:String,intent:VoiceIntent = .dictate) {
        isBusy = false
        voiceIntent = intent
        last.reply(.success([text]))
    }
}

@MainActor func runVoiceContextChecks() {
    let fixture = VoiceFixture()
    let s = Session(assistant:fixture)
    let opts = Options.shared
    opts.key = "voice-fixture"
    defer { s.stop(); opts.key = ""; opts.voiceCommands = true; opts.polishVoice = true }
    var commits = [String]()
    var selections = 0
    s.onCommit = { commits.append($0) }
    s.selectedText = { selections += 1; return "另一段\n选中的内容。" }
    func say(_ text:String) { s.speech.onResult?(text) }
    let spoken = "嗯，我用 Python 分析数据。"
    let first = "我用 Python 分析数据。"
    let translate = "帮我把刚才的话翻译成英文。"
    let command = "帮我把刚才的对话总结为三十字以内。"
    precondition(SummaryCommand.parse(command)?.upperBound == 30)
    precondition(SummaryCommand.parse("根据刚才的对话，帮我写一段总结，100 字。")?.length == 100)
    s.speech.onPartial?("撤销。")
    precondition(s.buffer.isEmpty && s.liveCaption == "撤销。" && fixture.calls.isEmpty)
    s.speech.onStreamFinal?(spoken)
    precondition(fixture.last.kind == .quickDictation)
    fixture.answer(first)
    precondition(s.buffer.isEmpty && commits.isEmpty)
    say(spoken)
    precondition(fixture.calls.count == 1 && s.buffer.marked == first && s.liveCaption.isEmpty)
    s.requestHelp()
    precondition(fixture.last.kind == .dictation && fixture.last.input == spoken)
    fixture.answer(first)
    s.speech.onStreamFinal?("撤销")
    precondition(fixture.calls.count == 2 && s.buffer.marked == first)
    say("恢复")
    precondition(s.buffer.marked == first)
    s.speech.onStreamFinal?("明天下午三点开会，啊不对，是四点。")
    precondition(fixture.last.input.contains("四点") && !fixture.last.input.contains("三点"))
    say("明天下午三点开会，啊不对，是四点。")
    precondition(fixture.calls.count == 3 && s.buffer.marked.contains("四点"))
    fixture.answer(first + " 明天下午四点开会。")
    let corrected = s.buffer.marked
    say("撤销")
    precondition(s.buffer.marked == first)
    say("恢复")
    precondition(s.buffer.marked == corrected)
    s.reset()
    s.speech.onStreamFinal?("误差是 0.5 GeV。")
    let obsolete = fixture.last
    say("误差是 0.05 GeV。")
    precondition(fixture.calls.count == 5 && fixture.last.input.contains("0.05"))
    obsolete.reply(.success(["误差是 0.5 GeV。"]))
    precondition(!s.buffer.marked.contains("0.5"))
    fixture.answer("误差是 0.05 GeV。")
    s.select()
    precondition(commits == ["误差是 0.05 GeV。"])
    say(translate)
    precondition(fixture.last.kind == .translateEnglish && fixture.last.input == commits[0])
    fixture.answer("The uncertainty is 0.05 GeV.")
    precondition(s.voiceLabels.first == "英文译文" && s.buffer.raw == commits[0])
    say("撤销")
    precondition(s.buffer.isEmpty)
    say("恢复")
    precondition(s.buffer.marked == "The uncertainty is 0.05 GeV.")
    s.reset()
    opts.polishVoice = false
    let raw = "只算到 NLO，不包括 NNLO。"
    say(raw)
    s.speech.onStreamFinal?("请总结选中的文字。")
    precondition(selections == 0 && fixture.calls.count == 6)
    say(translate)
    precondition(s.hasCommandChoice && selections == 0 && fixture.calls.count == 6)
    s.confirmCommand()
    precondition(!s.hasCommandChoice && selections == 0 && fixture.last.input == raw && fixture.last.kind == .translateEnglish)
    let english = "This includes NLO but excludes NNLO."
    fixture.answer(english)
    precondition(s.buffer.marked == english && s.buffer.raw == raw && s.voiceLabels == ["英文译文","原稿"])
    say("撤销")
    precondition(s.buffer.marked == raw)
    say("恢复")
    precondition(s.buffer.marked == english)
    say(command)
    precondition(fixture.last.kind == .summary && fixture.last.json["source"] as? String == english)
    precondition(fixture.last.json["upperBound"] as? Int == 30)
    fixture.answer("只含 NLO，不含 NNLO。")
    precondition(s.voiceLabels.first == "总结" && s.note.contains("字"))
    say("撤销")
    precondition(s.buffer.marked == english)
    s.reset()
    say(translate)
    precondition(s.buffer.isEmpty && s.note.contains("没有") && fixture.calls.count == 8)
    say("请将选中的文字翻译成英文。")
    precondition(selections == 1 && fixture.last.input == "另一段 选中的内容。")
    let stale = fixture.last
    s.stop()
    stale.reply(.success(["Stale translation."]))
    precondition(s.buffer.isEmpty && commits.count == 1)
    say(first)
    s.select()
    say(raw)
    say("请根据刚才对话写一段严格五字总结。")
    precondition(fixture.last.kind == .summary && fixture.last.json["source"] as? String == first + " " + raw)
    fixture.answer("长度不合要求。")
    precondition(fixture.last.json["retry"] as? Bool == true)
    fixture.answer("保留此文。")
    precondition(s.buffer.marked == "保留此文。" && s.note.contains("5 字"))
    say("请写一段恰好十字总结。")
    fixture.answer("未达到。")
    let n = fixture.calls.count
    fixture.answer("仍未达到。")
    precondition(fixture.calls.count == n && s.note.contains("未达到") && s.buffer.marked == "仍未达到。")
    say("请写一段一万字总结")
    precondition(fixture.calls.count == n && s.note.contains("1000"))
    s.reset()
    s.selectedText = { nil }
    say("请把选中文字翻译成英文")
    precondition(s.buffer.isEmpty && fixture.calls.count == n)
    opts.voiceCommands = false
    say(translate)
    precondition(s.buffer.marked == translate && fixture.calls.count == n)
    opts.voiceCommands = true
    s.reset()
    s.allowNetwork = false
    s.speech.onStreamFinal?(spoken)
    say("请把选中文字翻译成英文")
    precondition(s.buffer.isEmpty && fixture.calls.count == n)
    s.allowNetwork = true
    s.reset()
    say(raw)
    s.speech.onStreamFinal?(command)
    say("请稍微总结刚才的对话，三十个字以内。")
    precondition(s.hasCommandChoice && fixture.calls.count == n && s.buffer.marked == raw)
    func key(_ k:UInt16,_ flags:NSEvent.ModifierFlags = []) {
        let e = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:0,
            context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:k)!
        precondition(s.handle(e))
    }
    key(53)
    precondition(!s.hasCommandChoice && s.buffer.marked == raw)
    s.speech.onStreamFinal?(command)
    say("请稍微总结刚才的对话，三十个字以内。")
    key(5,.control)
    precondition(fixture.last.kind == .summary && fixture.last.json["source"] as? String == raw)
    fixture.answer("只算 NLO，不算 NNLO。")
    precondition(s.voiceLabels.first == "总结")
    s.speech.onStreamFinal?(command)
    say("请把刚才的话总结为八十字以内。")
    precondition(s.hasCommandChoice && s.note.contains("80"))
    key(53)
    precondition(VoiceContext.disagreement(live:command,verified:"不要总结刚才的话") == nil)
    precondition(VoiceContext.disagreement(live:command,verified:"他说帮我总结一下") == nil)
    precondition(VoiceContext.disagreement(live:command,verified:"请恢复") == nil)
    precondition(VoiceContext.disagreement(live:"帮我总结一下选中的内容",verified:"总结一下这段口述里的要点") == nil)
    s.reset()
    say(raw)
    s.speech.onStreamFinal?("撤销")
    s.speech.onFailure?("网络连接失败")
    precondition(s.buffer.marked == raw && s.note.contains("⌃R"))
    key(15,.control)
    precondition(s.buffer.marked == raw + " 撤销" && s.voiceLabels.first == "未校对稿")
    say("撤销")
    precondition(s.buffer.marked == raw)
    s.reset()
    s.speech.onStreamFinal?("撤销")
    s.speech.onFailure?("网络连接失败")
    s.stop()
    precondition(s.buffer.isEmpty && s.note.isEmpty)
    precondition(VoiceContext.equivalent("测试 Python。","测试Python"))
    for pair in [("0.05","0.5"),("不含 NLO","含 NLO"),("A B","AB"),("3 4","34"),("100mg","100kg")] {
        precondition(!VoiceContext.equivalent(pair.0,pair.1))
    }
    var history = VoiceContext()
    history.commit(String(repeating:"字",count:9000),spoken:true)
    precondition(history.last.count == 7500)
    history.commit("请保管好密码。",spoken:true)
    precondition(history.last.isEmpty && history.combined(with:"").isEmpty)
    for fragments in [["密","码"],["密码"],["验","证","码"],["pass","word"]] {
        for fragment in fragments {history.commit(fragment,spoken:false)}
        history.commit("示例内容",spoken:false)
        precondition(history.last.isEmpty && history.combined(with:"").isEmpty)
        history.commit("。",spoken:false)
        history.commit("下句。",spoken:false)
        precondition(history.last=="下句。" && history.combined(with:"")=="下句。")
    }
    history.commit("私",spoken:false)
    precondition(history.combined(with:"钥示例").isEmpty)

    s.reset()
    s.rememberVoiceCommit("早先的内容。")
    s.rememberVoiceCommit("这句不用发送。末句是 0.05。")
    say("总结上一句")
    precondition(fixture.last.kind == .summary && fixture.last.json["source"] as? String == "末句是 0.05。")
    s.reset()
    s.rememberVoiceCommit("不该发送。")
    say("当前草稿。")
    say("帮我总结一下")
    precondition(fixture.last.json["source"] as? String == "当前草稿。")
    s.reset()
    s.rememberVoiceCommit("此前其他内容。")
    var conflictReads=0
    s.selectedText={conflictReads+=1;return "明确指定的文字。"}
    let beforeConflict=fixture.calls.count
    s.speech.onStreamFinal?("不要总结选中的文字。")
    say("总结选中的文字。")
    precondition(s.hasCommandChoice && conflictReads==0 && fixture.calls.count==beforeConflict)
    key(53)
    s.speech.onPartial?("请不要总结选中的文字")
    say("请总结选中的文字")
    precondition(s.hasCommandChoice && conflictReads==0 && fixture.calls.count==beforeConflict)
    key(53)
    // The socket failure clears the caption, not the evidence from the same clip.
    for (partial,batch) in [("不要总结选中的文字","总结选中的文字"),
                            ("不要把选中文字翻译成英文","把选中文字翻译成英文")] {
        s.speech.onPartial?(partial)
        s.speech.onPartial?("")
        precondition(s.liveCaption.isEmpty)
        say(batch)
        precondition(s.hasCommandChoice && conflictReads==0 && fixture.calls.count==beforeConflict)
        key(53)
    }
    s.speech.onStreamFinal?("总结上一句。")
    say("总结刚才的对话。")
    precondition(s.hasCommandChoice && fixture.calls.count==beforeConflict)
    key(53)
    say("请总结选 中的文字。")
    precondition(conflictReads==1 && fixture.last.json["source"] as? String == "明确指定的文字。")
    s.reset()
    opts.polishVoice = true
    s.canInsertSpeech = { true }
    s.onPick = { [weak s] index in s?.select(index) }
    commits = []
    // Stop an asynchronous microphone start. Even a callback from the old
    // generation arriving during the next start must not open that capture.
    let mic=s.speech
    mic.deferFixtureStart=true
    key(38,.control)
    precondition(mic.isStarting)
    let staleReady=mic.fixtureReady!
    key(38,.control)
    precondition(!mic.isBusy && !mic.simulatedPrepared && !s.visible)
    key(38,.control)
    staleReady()
    precondition(mic.isStarting)
    key(38,.control)
    mic.deferFixtureStart=false
    for clearDisplay in [false,true] {
        s.reset()
        say(first)
        fixture.answer(first)
        let requests=fixture.calls.count
        s.voiceButton()
        mic.simulateCaption("不要确认输入。")
        if clearDisplay {mic.onPartial?("")}
        s.voiceButton()
        mic.simulateResult("确认输入。")
        precondition(s.buffer.marked==first && commits.isEmpty && fixture.calls.count==requests)
        s.reset()
        s.rememberVoiceCommit("此前的素材。")
        mic.onPartial?("不用改写刚才那段话。")
        if clearDisplay {mic.onPartial?("")}
        let rewrite="把刚才那段话写得正式一些。"
        say(rewrite)
        fixture.answer("不得取前文",intent:.previous)
        precondition(fixture.last.kind == .quickDictation && s.buffer.marked==rewrite)
    }
    s.reset()
    let brief = "我想问邻居明早能不能顺路带上快递，措辞客气点。"
    let message = "方便的话，明早能麻烦你顺路带一下快递吗？"
    s.speech.onStreamFinal?(brief)
    fixture.answer(message,intent:.compose)
    let count = fixture.calls.count
    precondition(s.buffer.isEmpty)
    say(brief)
    precondition(fixture.calls.count == count && commits.isEmpty && s.buffer.marked == message)
    precondition(s.voiceLabels == ["代写","原稿"] && s.buffer.raw == brief)
    say("撤销")
    precondition(s.buffer.marked == brief)
    say("恢复")
    precondition(s.buffer.marked == message)
    say("确认输入")
    precondition(commits == [message] && s.buffer.isEmpty)
    let rewrite = "把刚才那句话写得正式一些。"
    say(rewrite)
    precondition(fixture.last.kind == .quickDictation && fixture.last.input == rewrite)
    fixture.answer("模型返回的命令不能成为素材",intent:.previous)
    precondition(fixture.last.kind == .writing && fixture.last.json["source"] as? String == message)
    precondition(fixture.last.json["request"] as? String == rewrite)
    fixture.answer("烦请您明早顺路代取快递，不知是否方便？")
    precondition(s.voiceLabels.first == "改写" && commits.count == 1)
    say("再短一点。")
    precondition(fixture.last.kind == .quickDraft && fixture.last.json["request"] as? String == "再短一点。")
    precondition(fixture.last.json["source"] as? String == "烦请您明早顺路代取快递，不知是否方便？")
    fixture.answer("方便明早代取快递吗？",intent:.compose)
    precondition(s.buffer.marked == "方便明早代取快递吗？")
    say("撤销")
    precondition(s.buffer.marked == "烦请您明早顺路代取快递，不知是否方便？")
    s.reset()
    say("今天晴天。")
    fixture.answer("今天晴天。")
    s.select()
    let reads = selections
    s.speech.onStreamFinal?("不用改写刚才那段话。")
    say(rewrite)
    fixture.answer("核对稿不一致时不得取前文",intent:.previous)
    precondition(fixture.last.kind == .quickDictation && s.buffer.marked == rewrite)
    s.reset()
    say("今天晴天。")
    fixture.answer("今天晴天。")
    s.select()
    let quoted = "他说“把刚才那句话写得正式一些。”"
    say(quoted)
    fixture.answer("不应取前文",intent:.previous)
    precondition(fixture.last.kind == .quickDictation && s.buffer.marked == quoted && selections == reads)
    s.reset()
    say(rewrite)
    fixture.answer("没有上一句",intent:.previous)
    precondition(fixture.last.kind == .quickDictation && s.buffer.marked == rewrite)
    s.reset()
    let complex = "起草一份三部分的会议议程。"
    s.speech.onStreamFinal?(complex)
    fixture.answer("无权替换原始请求",intent:.deep)
    precondition(fixture.last.kind == .quickDictation && s.buffer.isEmpty)
    say(complex)
    precondition(fixture.last.kind == .writing && fixture.last.json["request"] as? String == complex)
    precondition(fixture.last.json["source"] as? String == "")
    let oldWriting = fixture.last
    s.reset()
    oldWriting.reply(.success(["失焦后不得插入。"]))
    precondition(s.buffer.isEmpty && selections == reads)
    opts.voiceCommands = false
    say(brief)
    precondition(fixture.last.kind == .literalDictation)
    fixture.answer(message,intent:.compose)
    precondition(s.buffer.marked == brief && s.buffer.page == [brief])
    print("Semantic composition, verified draft boundaries, prior-turn authorization, explicit confirmation, undo, cancellation and literal mode passed")
    print("Live pass races, verified commands, cross-editor isolation, translation, summaries and length retry passed")
}
