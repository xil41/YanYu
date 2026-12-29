import AppKit

@MainActor private final class TestFormatter: TextProviding {
    var isBusy = false
    var requests:[(String,(Result<[String],Error>)->Void)] = []
    func request(_ kind:TextAssist.TaskKind,input:String,keywords:[String],apiKey:String,
                 completion:@escaping(Result<[String],Error>)->Void) {
        precondition((kind.isQuick || kind == .dictation) && apiKey == "offline-formatting-test")
        requests.append((input,completion))
        isBusy = true
    }
    func cancel() { isBusy = false }
    func reply(_ text:String) { isBusy = false; requests.last!.1(.success([text])) }
}

/// Inject the ASR output and mock the formatter, keeping real history, selection
/// and session code. These tests evaluate neither model's recognition quality.
@MainActor func runDictationChecks() {
    let cloud = TestFormatter(), prefs = Options.shared
    let s = Session(assistant:cloud)
    var commits = [String]()
    s.onCommit = { commits.append($0) }
    prefs.key = "offline-formatting-test"
    prefs.polishVoice = false
    defer { s.stop(); prefs.key = ""; prefs.polishVoice = true }
    func say(_ text:String) { s.speech.onResult?(text) }
    func press(_ ch:String, _ key:UInt16, _ flags:NSEvent.ModifierFlags = []) {
        let e = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:0,
                                context:nil,characters:ch,charactersIgnoringModifiers:ch,isARepeat:false,keyCode:key)!
        precondition(s.handle(e))
    }
    say("第一版，啊不对。")
    precondition(s.buffer.isEmpty)
    say("撤销")
    precondition(s.buffer.marked == "第一版")
    s.reset()
    say("我们周三下午开会。")
    say("啊不对，改成周四。")
    precondition(s.buffer.marked == "我们周四下午开会。" && s.buffer.raw.contains("周三"))
    say("撤销")
    precondition(s.buffer.marked == "我们周三下午开会。")
    say("恢复")
    precondition(s.buffer.marked == "我们周四下午开会。")
    say("请带上 PPT。")
    say("删除上一句。")
    precondition(s.buffer.marked == "我们周四下午开会。")
    say("清空草稿。")
    precondition(s.buffer.isEmpty)
    say("撤销。")
    precondition(s.buffer.marked == "我们周四下午开会。")
    press("z",6,[.control,.shift])
    precondition(s.buffer.isEmpty)
    press("z",6,.control)
    precondition(s.buffer.marked == "我们周四下午开会。")
    precondition(commits.isEmpty && cloud.requests.isEmpty)
    press(" ",49)
    precondition(commits == ["我们周四下午开会。"])
    say("撤销")
    precondition(s.buffer.isEmpty && commits.count == 1)
    s.reset()

    prefs.polishVoice = true
    // Same transcript and candidate as the fixed audio trial, plus controls.
    let spoken="下周二下午三点开会，啊不对，是四点，会议室不变。"
    let fixed="下周二下午四点开会，会议室不变。"
    var corrected=DictationDraft()
    _=corrected.apply(spoken,selected:"")
    corrected.polish(fixed)
    precondition(corrected.current?.active==fixed && corrected.current?.requiresConfirmation==true)
    _=corrected.undo()
    precondition(corrected.current?.active==spoken)
    precondition(!SpokenEdits.confirmsRepair(spoken,proposal:"下周二下午四点开会，会议室改变。"))
    precondition(!SpokenEdits.confirmsRepair(spoken,proposal:"下周二下午五点开会，会议室不变。"))
    precondition(!SpokenEdits.confirmsRepair("三点到五点开会，啊不对，是四点，地点不变。",proposal:"三点到四点开会，地点不变。"))
    precondition(SpokenEdits.confirmsRepair("周一见，啊不对，周二，记得带伞。",proposal:"周二见，记得带伞。"))
    say("用 NLO，不对，NNLO 计算")
    precondition(cloud.requests.count == 1 && cloud.requests[0].0 == "用 NNLO 计算。")
    cloud.reply("用 NNLO 计算。")
    precondition(s.buffer.marked == "用 NNLO 计算。" && s.voiceLabels.count == s.buffer.page.count)
    press("\r",36)
    precondition(commits.last == "用 NLO，不对，NNLO 计算")
    say("嗯，先用 Python，那个，然后复核积分。")
    cloud.reply("先用 Python，然后复核积分。")
    precondition(s.buffer.marked == "先用 Python，然后复核积分。" && s.voiceLabels == ["整理稿","原稿"])
    s.reset()
    say("不要把 0.05 GeV 改成 0.5 GeV。")
    cloud.reply("把 0.05 GeV 改成 0.5 GeV。")
    precondition(s.buffer.marked.hasPrefix("不要") && s.note.contains("核对"))
    precondition(s.buffer.page.count == 2 && s.voiceLabels.count == 2)
    s.reset()
    say("会议定在三点，啊不对，是四点。")
    cloud.reply("会议改为 4 PM。")
    precondition(s.buffer.page.count == 3 && s.voiceLabels.count == 3)
    precondition(s.buffer.marked == "会议定在四点。")
    press("\u{1b}",53)
    say("上一句必须完整保留。")
    let old = cloud.requests.last!
    say("再确认单位。")
    old.1(.success(["过时答复。"]))
    precondition(!s.buffer.marked.contains("过时") && s.buffer.marked.contains("再确认单位"))
    cloud.requests.last!.1(.failure(TextAssistFailure.network))
    precondition(s.buffer.marked.contains("再确认单位"))
    let count = cloud.requests.count
    say("啊不对")
    precondition(s.buffer.marked == "上一句必须完整保留。" && cloud.requests.count == count)
    s.requestHelp()
    let late = cloud.requests.last!
    s.stop()
    late.1(.success(["不得跨输入框写入。"]))
    precondition(s.buffer.isEmpty && commits.count == 2)
    s.allowNetwork = false
    say("禁止处理")
    precondition(s.buffer.isEmpty)
    precondition(DictationDraft.needsReview("误差 0.05 GeV。","误差 0.5 GeV。"))
    precondition(DictationDraft.needsReview("保留 NLO。","保留 NNLO。"))
    precondition(!DictationDraft.needsReview("嗯，用 LaTeX 排版。","用 LaTeX 排版。"))
    precondition(DictationDraft.needsReview("负 2 MeV","2 MeV"))
    precondition(DictationDraft.needsReview("三点开会。","四点开会。"))
    precondition(DictationDraft.needsReview("周三开会。","周四开会。"))
    for (original, edited) in [
        ("预算是三万元。","预算是四万元。"), ("下午三点半。","下午三点。"),
        ("费用 3 万元。","费用 3 亿元。"), ("请汇三百美元。","请汇三百欧元。"),
        ("需要十五件。","需要五十件。"), ("请等半小时。","请等一小时。")
    ] {
        precondition(DictationDraft.needsReview(original,edited))
        var item = DictationDraft()
        _ = item.apply(original, selected:"")
        item.polish(edited)
        precondition(item.current?.requiresConfirmation == true && item.current?.active == original)
    }
    precondition(!DictationDraft.needsReview("嗯，三点半见。","三点半见。"))
    print("Offline speech corrections, drafts, undo/redo, model fallback and focus checks passed")
}
