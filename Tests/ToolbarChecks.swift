import AppKit

// The only text provider in this test. Holding the reply lets us check the
// waiting state without a network request, a timer or a real project key.
@MainActor private final class ToolbarReply: TextProviding {
    private var finish: ((Result<[String], Error>) -> Void)?
    var isBusy: Bool { finish != nil }
    func request(_ kind: TextAssist.TaskKind, input: String, keywords: [String], apiKey: String,
                 completion: @escaping (Result<[String], Error>) -> Void) {
        precondition(kind == .pinyin && input == "nihaoshijie" && apiKey == "offline-toolbar")
        finish = completion
    }
    func cancel() { finish = nil }
    func respond(_ values: [String]) {
        guard let reply = finish else { preconditionFailure("Missing test request") }
        finish = nil
        reply(.success(values))
    }
}

@MainActor func runToolbarChecks() {
    runFocusRecoveryChecks()
    let host = NSView(frame:NSRect(x:0,y:0,width:420,height:196))
    let bar = Choices(frame:.zero), reply = ToolbarReply(), options = Options.shared
    host.addSubview(bar)
    let session = Session(assistant:reply)
    precondition(!options.online)
    defer { options.key = ""; session.stop(); bar.clear() }
    var pressed = [CandidateTool]()
    session.onTool = { pressed.append($0) }
    session.onCommit = { _ in preconditionFailure("Toolbar checks must not insert text") }

    func visible(_ root:NSView) -> [NSView] {
        var result = [NSView]()
        for child in root.subviews where !child.isHidden {
            result.append(child)
            if !(child is NSControl) { result += visible(child) }
        }
        return result
    }
    func type(_ raw:String) {
        session.reset()
        for c in raw { session.buffer.type(c) }
    }
    @discardableResult func render(_ limit:CGFloat = 420) -> CandidateToolbar {
        let size = bar.fill(session,limit:limit)
        precondition(size.width <= limit && size == bar.bounds.size)
        precondition(session.buffer.expanded ? size.height <= 196 : size.height == 36)
        let views = visible(bar)
        let tools = views.compactMap { $0 as? CandidateToolbar }
        precondition(tools.count == 1)
        let toolbar = tools[0]
        let controls = views.filter { $0 is NSButton || $0 is CandidateSlot || $0 is NSTextField }
        for button in [toolbar.microphone, toolbar.assist, toolbar.settings] {
            precondition(controls.contains(where:{ $0 === button }) && button.image != nil)
            precondition(button.accessibilityRole() == .button && button.accessibilityLabel()?.isEmpty == false,"AX role=\(String(describing:button.accessibilityRole())) label=\(String(describing:button.accessibilityLabel()))")
            precondition(button.toolTip?.isEmpty == false)
            let box = bar.convert(button.bounds,from:button)
            precondition(!box.isEmpty && bar.bounds.contains(box))
            // A grid covering the toolbar can intercept a real mouse click even
            // if performClick and the controls' individual frames look right.
            if button.isEnabled {
                let point = host.convert(NSPoint(x:box.midX,y:box.midY),from:bar)
                let hit = host.hitTest(point)
                precondition(hit === button || hit?.isDescendant(of:button) == true)
            }
            for other in controls where other !== button {
                precondition(box.intersection(bar.convert(other.bounds,from:other)).isEmpty,
                             "Toolbar overlaps \(other) at \(size)")
            }
        }
        if !session.buffer.isEmpty && session.liveCaption.isEmpty {
            let selection = session.buffer.selectedText
            precondition(controls.compactMap { $0 as? CandidateSlot }.contains { $0.full == selection })
        }
        return toolbar
    }
    func checkPreview() {
        _ = bar.fill(session,limit:420,preview:true)
        precondition(!visible(bar).contains { $0 is CandidateToolbar })
    }

    type("shi")
    let tools = render()
    for button in [tools.microphone, tools.assist, tools.settings] { button.performClick(nil) }
    precondition(pressed == [.microphone, .assist, .settings])
    precondition(session.buffer.raw == "shi" && !session.speech.isBusy && !reply.isBusy)
    checkPreview()
    for keys in ["shi","kuaciyujing","wojianyiniyongcomputerusebashijuedougaogaohao"] {
        type(keys)
        for width in [CGFloat(300),344,420] { precondition(render(width) === tools) }
        session.expandCandidates(true)
        precondition(session.buffer.expanded)
        for width in [CGFloat(300),344,420] { precondition(render(width) === tools) }
        session.message("请先确认或取消拼音。")
        render()
        precondition(visible(bar).compactMap { $0 as? NSTextField }.contains { $0.stringValue == session.note })
        checkPreview()
        session.gridMove(1)
        render()
        session.expandCandidates(false)
        render()
    }
    session.onTool = nil
    _ = bar.fill(session,limit:420)
    precondition(!visible(bar).contains { $0 is CandidateToolbar })
    session.onTool = { pressed.append($0) }
    session.message(String(repeating:"操作提示",count:12))
    render(300)

    // The model can agree with the existing first choice. Both badge and AX
    // label must update even when the underlying text and slot are unchanged.
    type("nihao")
    for generated in [false,true,false] {
        session.buffer.addSuggestions(["你好"],fromGPT:generated ? ["你好"] : [])
        render()
        let first = visible(bar).compactMap { $0 as? CandidateSlot }.first { $0.full == "你好" }
        precondition(first?.accessibilityLabel()?.contains("GPT") == generated)
    }

    // Only a simulated response is supplied. No audio device is opened.
    options.key = "offline-toolbar"
    type("nihaoshijie")
    session.onTool = { [weak session] action in
        precondition(action == .assist)
        session?.requestHelp()
    }
    session.expandCandidates(true)
    precondition(session.buffer.expanded)
    render().assist.performClick(nil)
    precondition(reply.isBusy && !session.buffer.expanded && !session.buffer.choosingWords)
    render()
    precondition(!tools.assist.isEnabled && tools.assist.accessibilityLabel()?.contains("正在") == true)
    let alternative = "拟好十届"
    reply.respond([alternative])
    precondition(session.buffer.isGPTCandidate(alternative) && !session.buffer.isGPTCandidate("你好世界"))
    for expanded in [false,true] {
        if expanded { session.expandCandidates(true) }
        render()
        let cells = visible(bar).compactMap { $0 as? CandidateSlot }
        precondition(cells.contains { $0.full == alternative && $0.accessibilityLabel()?.contains("GPT") == true })
    }
    session.reset()
    precondition(!session.buffer.isGPTCandidate(alternative))
    session.buffer.setTranscript("我在复查这段推导。")
    render()
    session.speech.onPartial?(String(repeating:"实时字幕 QCD ",count:8))
    precondition(!session.liveCaption.isEmpty)
    render(300)
    checkPreview()
    render()
    tools.update(mic:.idle,thinking:false)
    let idle = tools.assist.accessibilityLabel()
    tools.update(mic:.recording,thinking:false)
    precondition(tools.microphone.accessibilityLabel()?.contains("停止") == true)
    precondition(tools.microphone.contentTintColor == .systemRed)
    tools.update(mic:.busy,thinking:false)
    precondition(!tools.microphone.isEnabled)
    tools.update(mic:.limit,thinking:false)
    precondition(tools.microphone.isEnabled && tools.microphone.accessibilityLabel()?.contains("上传") == true)
    tools.update(mic:.retry,thinking:false)
    precondition(tools.microphone.accessibilityLabel()?.contains("重") == true)
    tools.update(mic:.idle,thinking:true)
    precondition(tools.assist.accessibilityLabel() != idle)
    tools.update(mic:.idle,thinking:false)
    precondition(tools.assist.accessibilityLabel() == idle)
    precondition(!session.speech.isBusy && !reply.isBusy)
    bar.clear()
    precondition(tools.isHidden && tools.session == nil)
    tools.settings.performClick(nil)
    precondition(pressed == [.microphone, .assist, .settings])
    print("Candidate toolbar layout, reuse, preview, actions, GPT labels and speech states passed")
}
