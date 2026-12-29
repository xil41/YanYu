import AppKit

@MainActor private final class FloatingDraft: NSWindow {
    override var canBecomeKey:Bool { true }
    override var canBecomeMain:Bool { true }
}

@MainActor private final class Draft: NSTextView {
    weak var session: Session?
    var changed:()->Void = {}
    var routeVoice: (NSEvent) -> Bool? = { _ in nil }
    var beforeKey: (NSEvent) -> Void = { _ in }
    override func didChangeText() { super.didChangeText(); changed() }
    override func keyDown(with event: NSEvent) {
        if let handled=routeVoice(event) {
            if !handled {super.keyDown(with:event)}
            return
        }
        beforeKey(event)
        if session?.handle(event) == true { return }
        super.keyDown(with:event)
    }
    override func mouseDown(with event:NSEvent) {
        session?.finishEditing()
        super.mouseDown(with:event)
    }
    override func paste(_ sender: Any?) {
        session?.finishEditing()
        super.paste(sender)
    }
}

@MainActor final class Preview: NSObject, NSWindowDelegate {
    private let window = FloatingDraft(contentRect:NSRect(x:0,y:0,width:240,height:40),
                                  styleMask:[.borderless],backing:.buffered,defer:false)
    private let editor = Draft()
    private let scroller = NSScrollView()
    private let session = Session()
    private var dictation:WindowDictation?
    private var existingPanel: CandidatePanel?
    private var panel: CandidatePanel {
        if let existingPanel { return existingPanel }
        let created = CandidatePanel()
        existingPanel = created
        return created
    }
    private var lastGlyph = ""
    private func reflectPanel(at rect:NSRect) {
        guard session.visible else { existingPanel?.hide(); return }
        panel.render(session,at:rect,preview:protectedSelection == nil)
    }
    private let microphone = NSButton()
    private let help = NSButton()
    private let mode = NSButton()
    private let settings = NSButton()
    private let close = NSButton()
    private let divider = NSBox()
    private let font = NSFont.systemFont(ofSize:16)
    private var applying = false
    private var testing = false
    private var protectedSelection: NSRange?
    // Menu changes can bypass Draft.keyDown and mouseDown. A continuation may
    // only extend the insertion point left by our last committed text.
    private var continuationCaret: Int?
    private var continuationMatches: Bool {
        guard let caret = continuationCaret, protectedSelection == nil,
              !editor.hasMarkedText(), editor.selectedRanges.count == 1 else { return false }
        return editor.selectedRange() == NSRange(location:caret,length:0)
    }
    private var lastMarked = ""
    private var lastCaret = 0
    private var laidOut = false
    private let noRange = NSRange(location:NSNotFound,length:0)

    func present(test:Bool = false) {
        testing = test
        window.title = "砚语"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        let view = Bubble(frame:NSRect(origin:.zero,size:window.frame.size))
        window.contentView = view
        let buttons:[(NSButton,Selector)] = [
            (close,#selector(closeWindow)),(mode,#selector(toggleMode)),(help,#selector(request)),
            (settings,#selector(settingsDialog)),(microphone,#selector(toggleVoice))
        ]
        for (b,action) in buttons {
            b.isBordered = false
            b.focusRingType = .none
            b.target = self
            b.action = action
            view.addSubview(b)
        }
        glyph(close,name:"xmark",help:"关闭砚语",pt:10)
        glyph(help,name:"sparkles",help:"拼音整句或 Astra 深度整理口述稿  ⌃J")
        glyph(settings,name:"ellipsis.circle",help:"设置")
        mode.font = .systemFont(ofSize:13,weight:.medium)
        mode.toolTip = "切换中英文  ⌃/"
        divider.boxType = .separator
        view.addSubview(divider)
        scroller.frame = NSRect(x:27,y:8,width:96,height:24)
        scroller.drawsBackground = false
        scroller.hasVerticalScroller = false
        scroller.hasHorizontalScroller = false
        scroller.contentView.drawsBackground = false
        editor.drawsBackground = false
        editor.isRichText = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.allowsUndo = true
        editor.font = font
        editor.markedTextAttributes = [.font:font,.foregroundColor:NSColor.labelColor,
            .backgroundColor:NSColor.clear,.underlineStyle:NSUnderlineStyle.single.rawValue,
            .underlineColor:NSColor.secondaryLabelColor]
        editor.textContainerInset = NSSize(width:0,height:0)
        editor.textContainer?.lineFragmentPadding = 1
        editor.frame = NSRect(origin:.zero,size:scroller.contentSize)
        editor.minSize = NSSize(width:0,height:24)
        editor.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.session = session
        editor.routeVoice = { [weak self] event in self?.dictation?.route(event) }
        session.beginIndependentVoice = { [weak self] in self?.beginVoice() }
        editor.changed = { [weak self] in
            guard let self, !self.applying else { return }
            self.continuationCaret = nil
            if self.protectedSelection != nil { self.session.reset() }
            self.fit()
        }
        editor.beforeKey = { [weak self] event in
            guard let self else { return }
            if !self.selectionMatches { self.session.reset() }
            let m=event.modifierFlags.intersection([.shift,.control,.option,.command])
            if (event.keyCode == 9 && m == [.control,.shift]) || (event.keyCode == 38 && m == [.control]) {
                self.protectSelection()
            }
        }
        scroller.documentView = editor
        view.addSubview(scroller)
        session.onUpdate = { [weak self] in self?.update() }
        session.onCommit = { [weak self] text in
            guard let self, self.selectionMatches, self.testing || self.window.isKeyWindow else { return }
            self.applying = true
            self.editor.insertText(text,replacementRange:self.protectedSelection ?? self.noRange)
            self.protectedSelection = nil
            let newRange = self.editor.selectedRange()
            self.continuationCaret = newRange.length == 0 && newRange.location != NSNotFound ? newRange.location : nil
            self.laidOut = false
            self.applying = false
        }
        session.canAccept = { [weak self] in
            guard let self else { return false }
            return self.window.isKeyWindow && self.window.firstResponder === self.editor && self.selectionMatches
        }
        session.canContinueText = { [weak self] in self?.continuationMatches ?? false }
        session.selectedText = { [weak self] in self?.selectedText() }
        session.canInsertSpeech = { [weak self] in
            guard let self else { return false }
            return !self.testing && self.protectedSelection == nil && self.editor.selectedRange().length == 0
        }
        session.onPick = { [weak self] index in
            guard let self, self.session.canAccept() else { return }
            self.session.select(index)
        }
        window.center()
        window.initialFirstResponder = editor
        window.makeFirstResponder(editor)
        update()
        #if OFFLINE_CHECKS
        if test { checkDraft(); return }
        #endif
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    func windowDidMove(_ notification:Notification) {
        if !testing && !applying && window.isKeyWindow { reflectPanel(at:window.frame) }
    }
    func windowDidResignKey(_ notification:Notification) {
        continuationCaret = nil
        dictation?.focusChanged()
        session.reset()
    }
    func windowDidBecomeKey(_ notification:Notification) {dictation?.focusChanged()}
    func windowWillClose(_ notification:Notification) {
        dictation?.cancel()
        session.stop()
        Options.shared.key = ""
        NSApp.terminate(nil)
    }
    @objc private func closeWindow() { window.close() }
    @objc private func settingsDialog() {
        session.finishEditing()
        showSettings(session)
        window.makeFirstResponder(editor)
        update()
    }
    @objc private func toggleMode() { session.toggle(); window.makeFirstResponder(editor) }
    @objc private func request() { session.requestHelp(); window.makeFirstResponder(editor) }
    @objc private func toggleVoice() {
        window.makeFirstResponder(editor)
        if let dictation {dictation.stopOrResume();return}
        if !selectionMatches { session.reset() }
        protectSelection()
        session.voiceButton()
    }

    private func beginVoice() {
        guard dictation==nil, !editor.hasMarkedText(), editor.selectedRanges.count==1 else{return}
        let range=editor.selectedRange()
        guard range.location != NSNotFound else{return}
        let origin: () -> Bool = { [weak self] in
            guard let self,self.window.isKeyWindow,self.window.firstResponder===self.editor,
                  !self.editor.hasMarkedText(),self.editor.selectedRanges.count==1,
                  self.session.buffer.isEmpty else{return false}
            return self.editor.selectedRange()==range
        }
        guard origin() else{return}
        let voice=Session()
        let reader=CandidatePanel()
        let live=WindowDictation(session:voice,destination:origin,
            insert:{ [weak self] text in
                guard let self,origin() else{return false}
                self.applying=true
                self.editor.insertText(text,replacementRange:range)
                self.protectedSelection=nil
                self.laidOut=false
                self.applying=false
                return true
            },present:{ [weak self] s in
                guard let self else{return}
                if !self.testing { reader.render(s,at:self.window.frame) }
                self.update()
            },dismiss:{ [weak self] in
                reader.hide()
                self?.dictation=nil
                self?.update()
            })
        voice.selectedText={ [weak self] in origin() ? self?.selectedText() : nil }
        voice.inheritVoiceContext(from:session)
        voice.onVerifiedVoiceCommit={ [weak self] in self?.session.rememberVoiceCommit($0) }
        dictation=live
        live.start()
    }

    private var selectionMatches: Bool {
        protectedSelection == nil || editor.selectedRange() == protectedSelection
    }
    private func protectSelection() {
        guard !editor.hasMarkedText(), editor.selectedRange().length > 0 else { return }
        protectedSelection = editor.selectedRange()
    }
    private func selectedText() -> String? {
        guard session.canAccept(), selectionMatches, session.allowNetwork, Options.shared.voiceCommands,
              !editor.hasMarkedText(), let range = protectedSelection,
              editor.selectedRanges.count == 1, let storage = editor.textStorage,
              range.location >= 0, (1...8192).contains(range.length),
              range.location <= storage.length - range.length else { return nil }
        return (storage.string as NSString).substring(with:range)
    }

    // Fit the actual font metrics. Change width in small steps, then wrap to four
    // visible lines. The upper-left anchor stays fixed unless clamped to screen.
    private func fit() {
        guard !applying, let lm = editor.layoutManager, let container = editor.textContainer else { return }
        applying = true
        defer { applying = false }
        laidOut = true
        let old = window.frame
        let area = (window.screen ?? NSScreen.main)?.visibleFrame.insetBy(dx:6,dy:6)
            ?? NSRect(x:0,y:0,width:1100,height:760)
        let maxWidth = min(520, max(240, floor(area.width*0.52)))
        let input = editor.string
        let measured = input.utf16.count > 400 ? maxWidth :
            ceil((input as NSString).boundingRect(with:NSSize(width:10000,height:10000),
                options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:font]).width)
        let width = min(maxWidth,max(240,ceil((measured+158)/12)*12))
        let textWidth = width - 146
        editor.setFrameSize(NSSize(width:textWidth,height:editor.frame.height))
        container.containerSize = NSSize(width:textWidth,height:.greatestFiniteMagnitude)
        lm.ensureLayout(for:container)
        let line = ceil(lm.defaultLineHeight(for:font))
        let used = ceil(max(lm.usedRect(for:container).maxY,lm.extraLineFragmentRect.maxY))
        let bodyHeight = min(line*4,max(line,used))
        let h = max(40,bodyHeight+19)
        let x = min(max(old.minX,area.minX),area.maxX-width)
        let top = max(min(area.maxY,old.maxY),area.minY+h)
        let rect = NSRect(x:x,y:top-h,width:width,height:h)
        if rect != old { window.setFrame(rect,display:true) }
        let inner = bodyHeight < used ? bodyHeight : bodyHeight+2
        scroller.frame = NSRect(x:29,y:floor((h-inner)/2),width:textWidth,height:inner)
        editor.minSize = NSSize(width:0,height:inner)
        editor.setFrameSize(NSSize(width:textWidth,height:max(inner,used)))
        editor.scrollRangeToVisible(editor.selectedRange())
        let baseline = h - 33
        close.frame = NSRect(x:4,y:baseline,width:23,height:26)
        divider.frame = NSRect(x:width-112,y:h-28,width:1,height:16)
        for (i,b) in [mode,microphone,help,settings].enumerated() {
            b.frame = NSRect(x:width-108+CGFloat(i)*25,y:baseline,width:25,height:26)
        }
        if !testing { reflectPanel(at:rect) }
    }
    private func update() {
        guard !applying else {return}
        applying = true
        let b = session.buffer
        // Keep selected text intact until an explicit pick. Live captions only
        // repaint the panel, never the text storage, layout manager or undo stack.
        if session.liveCaption.isEmpty && !session.speech.isBusy {
            if dictation == nil && b.isEmpty && !session.visible { protectedSelection = nil }
            if !b.isEmpty && !(b.voice && protectedSelection != nil) {
                if !b.voice { protectedSelection = nil }
                let text = b.marked, caret = b.caret
                if text != lastMarked || caret != lastCaret || !editor.hasMarkedText() {
                    editor.setMarkedText(text, selectedRange:NSRange(location:caret,length:0),replacementRange:noRange)
                    lastMarked = text
                    lastCaret = caret
                    laidOut = false
                }
            } else if editor.hasMarkedText() {
                editor.insertText("",replacementRange:editor.markedRange())
                laidOut = false
            }
            if b.isEmpty { lastMarked = ""; lastCaret = 0 }
        }
        applying = false
        let s = dictation?.session.speech ?? session.speech
        settings.isEnabled=dictation==nil
        let symbol = s.isRecording ? "stop.circle.fill" : s.canRetry ? "arrow.clockwise" : s.isBusy ? "ellipsis" : "mic"
        if !session.liveCaption.isEmpty && lastGlyph == symbol && laidOut {
            if !testing { reflectPanel(at:window.frame) }
            return
        }
        mode.title = session.english ? "英" : "中"
        if lastGlyph != symbol {
            lastGlyph = symbol
            glyph(microphone,name:symbol,help:s.isRecording ? "停止并转写  ⌃⇧V" : s.canRetry ? "重新转写，可能再次计费" : "录音  ⌃⇧V")
            if s.isRecording { microphone.contentTintColor = .systemRed }
        }
        let opts = Options.shared
        settings.contentTintColor = opts.online ? .controlAccentColor : .secondaryLabelColor
        settings.toolTip = opts.online ? "已配置 OpenAI，查看数据发送选项" : "本地模式 · 设置"
        if !laidOut { fit() }
        else if !testing { reflectPanel(at:window.frame) }
    }

    // In-process smoke tests. No system-wide keystrokes or installed input source.
    #if OFFLINE_CHECKS
    private func checkDraft() {
        precondition(!Options.shared.online)
        func press(_ s:String, _ code:UInt16 = 0) {
            let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
                windowNumber:0,context:nil,characters:s,charactersIgnoringModifiers:s,isARepeat:false,keyCode:code)!
            editor.keyDown(with:event)
        }
        let baseSize = window.frame.size
        precondition(baseSize.width == 240 && baseSize.height <= 44)
        if CommandLine.arguments.contains("--profile-ui") {
            let samples = try! String(contentsOfFile:"Tests/Benchmark/pinyin.tsv",encoding:.utf8)
              .split(separator:"\n").map{String($0.split(separator:"\t")[1])}
            var series = [UInt64]()
            func cpu()->Double {
                var ru = rusage()
                getrusage(RUSAGE_SELF,&ru)
                return Double(ru.ru_utime.tv_sec+ru.ru_stime.tv_sec) + Double(ru.ru_utime.tv_usec+ru.ru_stime.tv_usec)/1e6
            }
            let t = cpu()
            for raw in samples {
                for c in raw {
                    autoreleasepool {
                        let now = DispatchTime.now().uptimeNanoseconds
                        press(String(c))
                        _ = panel.choices.fill(session,limit:420,preview:true)
                        series.append(DispatchTime.now().uptimeNanoseconds-now)
                    }
                }
                press("\u{1B}",53)
            }
            let cost = cpu()-t
            precondition(series.count == 719 && editor.string.isEmpty)
            series.sort()
            var ru = rusage()
            getrusage(RUSAGE_SELF,&ru)
            print("appkit",series.count,cost,series[series.count/2],series[series.count*95/100],ru.ru_maxrss)
            return
        }
        for c in "nihao" { press(String(c)) }
        precondition(editor.hasMarkedText() && editor.string == "nihao")
        press(" ",49)
        precondition(!editor.hasMarkedText() && editor.string == "你好")
        press(",",43)
        for c in "shijie" { press(String(c)) }
        press(".",47)
        precondition(editor.string == "你好，世界。" && session.canContinueText())
        let insertion = editor.selectedRange()
        editor.selectAll(nil)
        precondition(!session.canContinueText())
        editor.setSelectedRange(NSRange(location:0,length:0))
        precondition(!session.canContinueText())
        editor.setSelectedRange(insertion)
        precondition(session.canContinueText())
        press("x")
        press("\u{1B}",53)
        precondition(editor.string == "你好，世界。" && !editor.hasMarkedText())
        session.buffer.setTranscript("复查 QCD。")
        update()
        session.buffer.addSuggestions(["请复查 QCD。"])
        update()
        press("\r",36)
        precondition(editor.string.hasSuffix("复查 QCD。") && !editor.string.contains("请"))
        session.voiceButton()
        precondition(!session.speech.isBusy && !session.note.isEmpty)
        session.reset()
        editor.string = ""
        for c in "woyongPythonxiedaima" { press(String(c)) }
        precondition(session.buffer.page.first == "我用 Python 写代码")
        let middle = window.frame.size
        precondition(middle.width > baseSize.width && middle.height <= 44)
        func snapshot(_ name:String) {
            let bar = panel.choices
            let size = bar.fill(session,limit:420,preview:true)
            let box = window.frame.size
            precondition((session.buffer.expanded ? size.height<=196 : size.height==36) && size.width <= 420)
            guard CommandLine.arguments.contains("--render-check"), let view = window.contentView else { return }
            let canvas = NSSize(width:max(box.width,size.width)+28,height:box.height+size.height+32)
            let image = NSImage(size:canvas)
            func renderView(_ v:NSView, at origin:NSPoint) {
                let bitmap = v.bitmapImageRepForCachingDisplay(in:v.bounds)!
                v.cacheDisplay(in:v.bounds,to:bitmap)
                NSGraphicsContext.saveGraphicsState()
                let target = NSRect(origin:origin,size:v.bounds.size)
                let path = NSBezierPath(roundedRect:target.insetBy(dx:0.5,dy:0.5),xRadius:10,yRadius:10)
                let shadow = NSShadow()
                shadow.shadowBlurRadius = 4
                shadow.shadowOffset = NSSize(width:0,height:-1)
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.12)
                shadow.set()
                NSColor.controlBackgroundColor.setFill()
                path.fill()
                NSGraphicsContext.restoreGraphicsState()
                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                bitmap.draw(in:target)
                NSGraphicsContext.restoreGraphicsState()
            }
            image.lockFocus()
            NSColor(calibratedWhite:0.94,alpha:1).setFill()
            NSRect(origin:.zero,size:canvas).fill()
            renderView(view,at:NSPoint(x:14,y:18+size.height))
            renderView(bar,at:NSPoint(x:14,y:14))
            image.unlockFocus()
            let rep = NSBitmapImageRep(data:image.tiffRepresentation!)!
            try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/"+name+".png"))
        }
        snapshot("mixed")
        press("\u{1B}",53)
        for c in "wojianyiniyongcomputerusebashijuedougaogaohao" { press(String(c)) }
        precondition(session.buffer.page.first == "我建议你用 computer use 把视觉都搞搞好")
        snapshot("mixed-long")
        press("\u{1B}",53)
        for c in "wojianyiniyongcomputer" { press(String(c)) }
        press(" ",49)
        precondition(editor.hasMarkedText() && editor.string == "wojianyiniyongcomputer ")
        for c in "usebashijuedougaogaohao" { press(String(c)) }
        precondition(editor.hasMarkedText() && editor.string == "wojianyiniyongcomputer usebashijuedougaogaohao")
        precondition(session.buffer.page.first == "我建议你用 computer use 把视觉都搞搞好")
        snapshot("mixed-space")
        press(" ",49)
        precondition(!editor.hasMarkedText() && editor.string == "我建议你用 computer use 把视觉都搞搞好")
        editor.string = ""
        editor.setSelectedRange(NSRange(location:0,length:0))
        fit()
        precondition(window.frame.size == baseSize)
        for c in "shi" { press(String(c)) }
        snapshot("short")
        press("\u{f701}",125)
        precondition(session.buffer.expanded && session.buffer.grid.count==25)
        press("\u{f701}",125)
        precondition(session.buffer.pageNumber==1)
        snapshot("expanded")
        press("\u{1B}",53)
        press("\u{1B}",53)
        for c in "kuaciyujing" {press(String(c))}
        snapshot("context")
        press("\u{f701}",125)
        snapshot("context-expanded")
        press("\u{1B}",53)
        press("2",19)
        precondition(session.buffer.marked=="跨词yujing")
        snapshot("context-tail")
        press("\u{1B}",53)
        session.buffer.setTranscript("用 NLO，不对，NNLO 计算。")
        session.buffer.addSuggestions(["用 NNLO 计算。","使用 NNLO 计算。"])
        session.buffer.navigate(2)
        update()
        precondition(session.voiceLabels.count == 3)
        _ = panel.choices.fill(session,limit:420,preview:true)
        session.reset()
        session.canAccept = { true }
        Options.shared.key = "offline-preview"
        Options.shared.polishVoice = false
        session.speech.onResult?("明天下午三点开会，啊不对，是四点。")
        precondition(editor.string == "明天下午四点开会。")
        snapshot("voice")
        session.speech.onResult?("撤销")
        precondition(editor.string.contains("三点"))
        session.speech.onResult?("恢复")
        precondition(editor.string == "明天下午四点开会。")
        let oldMark = editor.markedRange(), oldSize = window.frame.size
        session.speech.onPartial?("临时字幕 QCD，不应写入草稿。")
        precondition(session.liveCaption.contains("QCD"))
        precondition(editor.string == "明天下午四点开会。" && editor.markedRange() == oldMark)
        precondition(oldSize == window.frame.size)
        let bar = panel.choices
        let size = bar.fill(session,limit:420,preview:true)
        precondition(size.width <= 420 && size.height == 36)
        precondition(!bar.subviews.contains { ($0 is NSButton || $0 is CandidateSlot) && !$0.isHidden })
        precondition(bar.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == session.line })
        session.speech.onStreamFinal?("帮我把刚才的对话总结为三十字以内。")
        session.speech.onResult?("请稍微总结刚才的对话，三十个字以内。")
        precondition(session.hasCommandChoice && session.note.contains("30"))
        precondition(editor.string == "明天下午四点开会。")
        _ = bar.fill(session,limit:420,preview:true)
        precondition(!bar.subviews.contains { ($0 is NSButton || $0 is CandidateSlot) && !$0.isHidden })
        snapshot("confirm")
        press("\u{1B}",53)
        precondition(!session.hasCommandChoice && editor.string == "明天下午四点开会。")
        session.reset()
        // Exercise selection commands without a real microphone, network or clipboard.
        let original = "前文【原文🧪】后文"
        let selection = (original as NSString).range(of:"原文🧪")
        editor.string = original
        editor.setSelectedRange(selection)
        for action in 0...3 {
            protectSelection()
            precondition(session.selectedText() == "原文🧪")
            session.buffer.setTranscript("原文🧪")
            session.buffer.addSuggestions(["English🧪"])
            session.message("英文译文　空格确认")
            precondition(!editor.hasMarkedText() && editor.string == original && editor.selectedRange() == selection)
            _ = bar.fill(session,limit:420,preview:false)
            precondition(bar.subviews.compactMap { $0 as? CandidateSlot }.contains {
                !$0.isHidden && $0.full == "English🧪"
            })
            switch action {
            case 0: press("\u{1B}",53)
            case 1: windowDidResignKey(Notification(name:NSWindow.didResignKeyNotification))
            case 2: session.finishEditing()
            default: press(" ",49)
            }
            if action != 3 { precondition(editor.string == original && editor.selectedRange() == selection) }
        }
        precondition(editor.string == "前文【English🧪】后文")
        session.reset()
        editor.string = ""
        editor.setSelectedRange(NSRange(location:0,length:0))
        Options.shared.key = ""
        Options.shared.polishVoice = true
        session.buffer.setTranscript(String(repeating:"检查推导，保留 QCD 和 NNLO。",count:40))
        update()
        let long = window.frame.size
        precondition(long.width <= 520 && long.height > middle.height && long.height <= 119)
        snapshot("long")
        session.reset()
        precondition(window.frame.size == baseSize)
        for c in "nihao" { press(String(c)) }
        _ = bar.fill(session,limit:420,preview:true)
        let button = bar.subviews.compactMap { $0 as? CandidateSlot }.first { !$0.isHidden && $0.full == "你好" }
        precondition(button?.accessibilityRole() == .button && button?.accessibilityLabel() == "你好")
        precondition(button?.accessibilityPerformPress() == true)
        precondition(editor.string == "你好" && !editor.hasMarkedText())
        bar.clear()
        precondition(button?.accessibilityPerformPress() == false && editor.string == "你好")
        precondition(Session.safeLine("a\tb\u{7f}c\u{2028}中") == "a b c 中")
        precondition(Session.safeLine("computer use") == "computer use")
        print("Draft sizes",baseSize,middle,long)
        print("AppKit draft, marked text, commit, cancellation, offline microphone guard OK")
    }
    #endif
}

@MainActor func installMenu() {
    let menu = NSMenu()
    let app = NSMenu()
    app.addItem(withTitle:"退出砚语",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
    let mainItem = NSMenuItem(); mainItem.submenu = app; menu.addItem(mainItem)
    let edit = NSMenu(title:"编辑")
    for (name, action, key) in [("撤销","undo:","z"),("重做","redo:","Z"),("剪切","cut:","x"),
                                ("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
        edit.addItem(withTitle:name,action:NSSelectorFromString(action),keyEquivalent:key)
    }
    let editItem = NSMenuItem(); editItem.submenu = edit; menu.addItem(editItem)
    NSApp.mainMenu = menu
}
