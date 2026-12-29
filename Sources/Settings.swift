import AppKit

@MainActor struct CorrectionSettings {
    let model: CorrectionModel
    let typos: TypoHistory

    var choices: [String] {
        if model.enabled {
            return ["已学习 \(model.count) 条（本机）", "清空纠错和错键记录", "关闭并删除纠错和错键记录"]
        }
        if model.needsRepair { return ["纠错文件无效", "删除无效纠错和错键记录"] }
        if typos.needsRepair { return ["关闭（有残留错键记录）", "删除残留错键记录"] }
        return ["关闭", "开启本机纠错学习"]
    }

    func apply(_ choice: Int) -> Bool {
        if choice <= 0 { return !model.enabled || typos.isPersistent || typos.setEnabled(true) }
        if model.needsRepair || (model.enabled && choice == 2) {
            return model.setEnabled(false) && typos.setEnabled(false)
        }
        if !model.enabled {
            if typos.needsRepair { return typos.setEnabled(false) }
            return model.setEnabled(true) && typos.setEnabled(true)
        }
        let cleared = model.clear()
        if typos.needsRepair && !typos.setEnabled(false) { return false }
        let stats = typos.isPersistent ? typos.clear() : typos.setEnabled(true)
        return cleared && stats
    }
}

// The content and footer share the same measured width. NSAlert reserves a
// separate icon column and can silently clip a wide accessory on recent macOS.
@MainActor private class FormPage: NSView {
    override var isFlipped:Bool { true }
    func place(_ view:NSView, _ x:CGFloat, _ y:CGFloat, _ width:CGFloat, _ height:CGFloat) {
        view.frame = NSRect(x:x,y:y,width:width,height:height)
        addSubview(view)
    }
    @discardableResult func caption(_ text:String, x:CGFloat, y:CGFloat, width:CGFloat) -> CGFloat {
        let line = NSTextField(wrappingLabelWithString:text)
        line.font = .systemFont(ofSize:12)
        line.textColor = .secondaryLabelColor
        line.preferredMaxLayoutWidth = width
        let size = line.cell!.cellSize(forBounds:NSRect(x:0,y:0,width:width,height:1000))
        let h = ceil(size.height) + 2
        place(line,x,y,width,h)
        return h
    }
    func heading(_ title:String, detail:String = "", y:CGFloat) {
        let heading = label(title,size:13,bold:true)
        let available = bounds.width
        let width = ceil(heading.intrinsicContentSize.width)+5
        place(heading,0,y,width,20)
        if !detail.isEmpty {
            let hint = label(detail,size:12,color:.secondaryLabelColor)
            hint.alignment = .right
            place(hint,width+6,y+1,available-width-6,19)
        }
    }
    func separator(_ y:CGFloat, inset:CGFloat = 0) {
        let rule = NSBox()
        rule.boxType = .separator
        place(rule,inset,y,bounds.width-2*inset,1)
    }
}

@MainActor private final class FormBox: FormPage {
    // A newly visible, large rounded path in draw(_:) can start a transient
    // graphics allocation. Keep the same shape as a static layer decoration.
    var editable = false { didSet { updateDecoration() } }
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer = true
        updateDecoration()
    }
    required init?(coder:NSCoder) { fatalError() }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateDecoration()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDecoration()
    }
    private func updateDecoration() {
        guard let layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.cornerRadius = editable ? 8 : 12
            layer.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(editable ? 1 : 0.7).cgColor
            layer.borderColor = NSColor.labelColor.withAlphaComponent(editable ? 0.19 : 0.11).cgColor
            layer.borderWidth = 1
        }
    }

    func options(_ rows:[(NSSwitch,String,String)]) -> CGFloat {
        var y:CGFloat = 0
        for (toggle,title,hint) in rows {
            if y > 0 { separator(y,inset:14) }
            let textWidth = bounds.width-78
            place(label(title),14,y+9,textWidth,19)
            let h = caption(hint,x:14,y:y+29,width:textWidth)
            let row = max(55,h+38)
            toggle.controlSize = .small
            toggle.setAccessibilityLabel(title)
            toggle.toolTip = hint
            let size = toggle.intrinsicContentSize
            place(toggle,bounds.width-size.width-15,y+floor((row-size.height)/2),size.width,size.height)
            y += row
        }
        setFrameSize(NSSize(width:bounds.width,height:y))
        return y
    }
}

// Wrapped, scrollable plain text. Long keyword lists never expand the window.
@MainActor private final class TermList: NSTextView {
    override func keyDown(with event:NSEvent) {
        if event.keyCode == 48 {
            if event.modifierFlags.contains(.shift) { window?.selectPreviousKeyView(nil) }
            else { window?.selectNextKeyView(nil) }
        } else if event.keyCode == 53 { window?.performClose(nil) }
        else { super.keyDown(with:event) }
    }
}
@MainActor private final class SettingsPanel: NSPanel {
    // An IMK server may have no Edit menu. Forward only standard editing actions
    // to this panel's active field editor. NSSecureTextField enforces copy policy.
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command,.option,.control,.shift]) == .command,
           let field = firstResponder as? NSTextView {
            switch event.charactersIgnoringModifiers {
            case "v": field.paste(nil); return true
            case "a": field.selectAll(nil); return true
            case "c","x":
                if field.delegate is NSSecureTextField { return true }
                if event.charactersIgnoringModifiers == "c" { field.copy(nil) } else { field.cut(nil) }
                return true
            default: break
            }
        }
        return super.performKeyEquivalent(with:event)
    }
}

@MainActor final class SettingsDialog: NSObject, NSWindowDelegate {
    private let opts = Options.shared
    private let panel = SettingsPanel(contentRect:.zero,styleMask:[.titled,.closable],backing:.buffered,defer:false)
    private let key = NSSecureTextField()
    private let terms = TermList()
    private let aliases = NSTextField()
    private let corrections = NSPopUpButton(frame:.zero,pullsDown:false)
    private let memory = NSPopUpButton(frame:.zero,pullsDown:false)
    private let longForm = NSSwitch(), autoStop = NSSwitch(), handsFree = NSSwitch()
    private let live = NSSwitch(), polish = NSSwitch(), commands = NSSwitch()
    private let abbrev = NSSwitch(), auto = NSSwitch(), next = NSSwitch(), previous = NSSwitch()
    private let tabs = NSSegmentedControl(labels:["语音输入","拼音输入"],trackingMode:.selectOne,target:nil,action:nil)
    private let voice = FormPage(), pinyin = FormPage()
    private let disconnect = NSButton(title:"关闭联网并清除密钥",target:nil,action:nil)
    private let cancel = NSButton(title:"取消",target:nil,action:nil)
    private let apply = NSButton(title:"应用",target:nil,action:nil)
    private let scroll = NSScrollView()
    private let form = FormPage()
    private var accepted = false
    private var cleared = false

    init(visibleArea:NSSize? = nil) {
        super.init()
        let screen = visibleArea ?? NSScreen.main?.visibleFrame.size ?? NSSize(width:1000,height:760)
        let width = min(468,max(368,floor(screen.width)-32))
        let margin:CGFloat = 20
        let inner = width-2*margin
        panel.title = "砚语设置"
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isMovableByWindowBackground = true
        panel.tabbingMode = .disallowed
        key.stringValue = opts.key
        key.placeholderString = "留空即可离线使用拼音"
        key.setAccessibilityLabel("OpenAI 项目密钥")
        key.bezelStyle = .roundedBezel
        aliases.stringValue = opts.custom
        aliases.placeholderString = "如 lzcl=量子场论, mx=模型"
        aliases.setAccessibilityLabel("自定义短语")
        aliases.bezelStyle = .roundedBezel
        for (toggle,on) in [(longForm,opts.longVoice),(autoStop,opts.autoStop),(handsFree,opts.handsFree),(live,opts.realtime),(commands,opts.voiceCommands),(polish,opts.polishVoice),
                            (auto,opts.autoPinyin),(abbrev,opts.abbreviatedPinyin),(previous,opts.sharePinyinContext),(next,opts.next)] { toggle.state = on ? .on : .off }
        let personal = opts.lexicon
        let choices = personal.isEnabled
            ? ["本机短词记忆已开启（\(personal.count) 条）","撤销上一次学习","清空已记短词","关闭并删除已记短词"]
            : ["仅记本次选词（不写入磁盘）","开启本机短词记忆"]
        let learning = CorrectionSettings(model:opts.corrections, typos:opts.typos)
        corrections.addItems(withTitles:learning.choices)
        corrections.setAccessibilityLabel("GPT 纠错学习")
        memory.addItems(withTitles:choices)
        memory.autoenablesItems = false
        memory.setAccessibilityLabel("选词记忆")
        if personal.isEnabled { memory.item(at:1)?.isEnabled = personal.canUndo }

        form.setFrameSize(NSSize(width:inner,height:1))
        form.heading("OpenAI 项目密钥",detail:"仅本次运行有效",y:1)
        form.place(key,0,26,inner,28)
        var y = 60 + form.caption("录音和文字发送至 OpenAI，按量计费，赠额耗尽后可能扣除已购余额。",x:0,y:60,width:inner)
        tabs.target = self
        tabs.action = #selector(switchPage)
        tabs.segmentStyle = .rounded
        tabs.selectedSegment = 0
        tabs.setWidth(110,forSegment:0)
        tabs.setWidth(110,forSegment:1)
        let w = ceil(tabs.intrinsicContentSize.width)+4
        form.place(tabs,floor((inner-w)/2),y+13,w,30)
        y += 56

        let voiceHeight = voicePage(inner)
        let pinyinHeight = pinyinPage(inner)
        let pageHeight = max(voiceHeight,pinyinHeight)
        form.place(voice,0,y,inner,pageHeight)
        form.place(pinyin,0,y,inner,pageHeight)
        pinyin.isHidden = true
        form.setFrameSize(NSSize(width:inner,height:y+pageHeight+15))

        let bodyHeight = min(form.frame.height,max(205,screen.height-150))
        let height = bodyHeight+14+60
        let root = FormPage(frame:NSRect(x:0,y:0,width:width,height:height))
        panel.setContentSize(root.frame.size)
        panel.contentView = root
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = bodyHeight < form.frame.height
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        scroll.contentView.drawsBackground = false
        let wrapper = FormPage(frame:NSRect(x:0,y:0,width:width,height:form.frame.height))
        wrapper.place(form,margin,0,inner,form.frame.height)
        root.place(scroll,0,14,width,bodyHeight)
        scroll.documentView = wrapper
        let footer = height-60
        root.separator(footer)
        for b in [disconnect,cancel,apply] {
            b.bezelStyle = .rounded
            b.target = self
            b.action = #selector(finish(_:))
        }
        apply.keyEquivalent = "\r"
        cancel.keyEquivalent = "\u{1b}"
        root.place(disconnect,margin-6,footer+13,ceil(disconnect.intrinsicContentSize.width)+10,34)
        root.place(cancel,width-margin-151,footer+13,75,34)
        root.place(apply,width-margin-72,footer+13,78,34)
        panel.initialFirstResponder = key
        panel.recalculateKeyViewLoop()
        panel.center()
    }

    private func voicePage(_ width:CGFloat) -> CGFloat {
        voice.setFrameSize(NSSize(width:width,height:1))
        let group = FormBox(frame:voice.bounds)
        voice.addSubview(group)
        var y = group.options([
            (longForm,"长篇语义输入","⌃J 起停，最长 30 分钟。切窗仍录音并联网，回原输入框确认。关闭可用快速听写。"),
            (live,"实时字幕","边说边传。长篇分段校对，快速听写停录后整段校对，转写分别计费。"),
            (polish,"AI 成稿","边说边整理，停录后统稿，按量计费。可明说“逐字记录”，关闭后保留原始转写。"),
            (commands,"引用前文或选区","按明确要求引用本次前文。只有明说“选中”才读取选区。"),
            (autoStop,"快速听写 · 静音自动停录","约 2 秒。可发送临时字幕判断是否说完。"),
            (handsFree,"快速听写 · 语音自动上屏","只在快速听写下允许自动输入。")
        ]) + 12
        longForm.target=self
        longForm.action = #selector(changeVoiceMode)
        changeVoiceMode()
        voice.heading("语音与转换术语",detail:"逗号分隔，最多 32 个",y:y)
        y += 25
        let box = FormBox()
        box.editable = true
        voice.place(box,0,y,width,64)
        let list = NSScrollView()
        list.hasVerticalScroller = true
        list.scrollerStyle = .overlay
        list.autohidesScrollers = true
        list.hasHorizontalScroller = false
        list.drawsBackground = false
        box.place(list,8,8,width-16,48)
        terms.frame = NSRect(origin:.zero,size:list.contentSize)
        terms.isRichText = false
        terms.drawsBackground = false
        terms.font = .systemFont(ofSize:13)
        terms.isContinuousSpellCheckingEnabled = false
        terms.isGrammarCheckingEnabled = false
        terms.isAutomaticSpellingCorrectionEnabled = false
        terms.isAutomaticTextReplacementEnabled = false
        terms.isAutomaticQuoteSubstitutionEnabled = false
        terms.isAutomaticDashSubstitutionEnabled = false
        terms.isHorizontallyResizable = false
        terms.isVerticallyResizable = true
        terms.autoresizingMask = [.width]
        terms.minSize = NSSize(width:0,height:48)
        terms.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        terms.textContainer?.widthTracksTextView = true
        terms.textContainer?.lineFragmentPadding = 2
        terms.setAccessibilityLabel("语音与转换术语")
        terms.string = opts.terms
        list.documentView = terms
        return y+64
    }

    @objc private func changeVoiceMode() {
        let quick=longForm.state != .on
        autoStop.isEnabled=quick
        handsFree.isEnabled=quick
    }

    private func pinyinPage(_ width:CGFloat) -> CGFloat {
        pinyin.setFrameSize(NSSize(width:width,height:1))
        let group = FormBox(frame:pinyin.bounds)
        pinyin.addSubview(group)
        var y = group.options([
            (auto,"GPT 智能首选","输入中可多次发送拼音前缀、当前整串与术语，按量计费。"),
            (abbrev,"GPT 简拼与混拼校对","需开启智能首选。符合条件的缩写可能是标识符，每段至多追加一次，按量计费。"),
            (previous,"拼音参考已上屏的前文","仅同框已上屏的最近 40 字。4–7 键全拼有前文时可额外校对一次。"),
            (next,"下一句联想","句末发送本次输入的最近 240 字，切换焦点后清空。")
        ])+12
        pinyin.heading("GPT 纠错学习",y:y)
        pinyin.place(corrections,0,y+22,width,28)
        y += 52
        y += pinyin.caption("空格后可补一次校对。本机保存错键统计及最多 320 条短词和语境特征。简混拼纠错仅本次运行有效。",x:0,y:y,width:width)+9
        pinyin.heading("选词记忆",y:y)
        pinyin.place(memory,0,y+23,width,28)
        y += 55
        y += pinyin.caption("仅主动改选的词典短词及拼音可存入本机，最多 256 条，明文保存。",x:0,y:y,width:width)+10
        pinyin.heading("自定义短语",detail:"逗号分隔",y:y)
        pinyin.place(aliases,0,y+24,width,28)
        return y+52
    }

    @objc private func switchPage() {
        panel.makeFirstResponder(nil)
        voice.isHidden = tabs.selectedSegment != 0
        pinyin.isHidden = !voice.isHidden
        panel.recalculateKeyViewLoop()
    }
    @objc private func finish(_ button:NSButton) {
        accepted = button === apply
        cleared = button === disconnect
        panel.makeFirstResponder(nil)
        NSApp.stopModal()
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        NSApp.stopModal()
        return false
    }
    #if OFFLINE_CHECKS
    // No user preferences, microphone or API are involved in this layout test.
    static func checkLayouts() {
        precondition(!Options.shared.online)
        for appearance in [NSAppearance.Name.aqua,.darkAqua] {
            for size in [NSSize(width:1440,height:820),NSSize(width:400,height:455)] {
                let dialog = SettingsDialog(visibleArea:size)
                dialog.panel.appearance = NSAppearance(named:appearance)
                dialog.checkPages(small:size.width < 500, dark:appearance == .darkAqua)
            }
        }
        print("Settings bounds, text wrapping, tabs and footer OK in both appearances")
    }
    private func checkPages(small:Bool,dark:Bool) {
        let root = panel.contentView!
        root.layoutSubtreeIfNeeded()
        precondition(scroll.hasVerticalScroller == small)
        precondition(disconnect.frame.maxX <= cancel.frame.minX && cancel.frame.maxX < apply.frame.minX)
        precondition(apply.frame.maxX < root.bounds.maxX-10 && disconnect.frame.minX > 10)
        for page in 0...1 {
            tabs.selectedSegment = page
            switchPage()
            root.layoutSubtreeIfNeeded()
            precondition(voice.isHidden == (page == 1) && pinyin.isHidden == (page == 0))
            for item:NSView in [key, memory, corrections, aliases, terms, longForm, autoStop, handsFree, live, polish, commands, auto, abbrev, previous, next] {
                let rect = item.convert(item.bounds,to:root)
                precondition(rect.minX >= 16 && rect.maxX <= root.bounds.maxX-16)
            }
            func check(_ container:NSView) {
                for sub in container.subviews {
                    if let caption = sub as? NSTextField, !caption.isEditable {
                        let height = caption.cell!.cellSize(forBounds:NSRect(x:0,y:0,width:caption.bounds.width,height:1000)).height
                        precondition(height <= caption.bounds.height+1)
                        if caption.lineBreakMode == .byTruncatingTail {
                            precondition(caption.intrinsicContentSize.width <= caption.bounds.width+1)
                        }
                    }
                    if sub is FormPage { check(sub) }
                }
            }
            check(form)
            if !small && CommandLine.arguments.contains("--render-check") {
                let bitmap = root.bitmapImageRepForCachingDisplay(in:root.bounds)!
                root.cacheDisplay(in:root.bounds,to:bitmap)
                let name = "settings-" + (page == 0 ? "voice" : "pinyin") + (dark ? "-dark" : "")
                let image = NSImage(size:root.bounds.size)
                image.lockFocus()
                panel.effectiveAppearance.performAsCurrentDrawingAppearance {
                    (dark ? NSColor(calibratedWhite:0.15,alpha:1) : NSColor(calibratedWhite:0.975,alpha:1)).setFill()
                    root.bounds.fill()
                    bitmap.draw(in:root.bounds,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:false,hints:nil)
                }
                image.unlockFocus()
                let rep = NSBitmapImageRep(data:image.tiffRepresentation!)!
                try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/"+name+".png"))
            }
        }
        let saved = terms.string
        terms.string = String(repeating:"ExampleTerm, ",count:32)
        terms.layoutManager!.ensureLayout(for:terms.textContainer!)
        precondition(terms.layoutManager!.usedRect(for:terms.textContainer!).height > 50)
        terms.string = saved
    }
    #endif

    func run(_ session:Session) {
        NSApp.activate(ignoringOtherApps:true)
        panel.makeKeyAndOrderFront(nil)
        NSApp.runModal(for:panel)
        panel.orderOut(nil)
        defer { key.stringValue = "" }
        if accepted {
            let personal = opts.lexicon
            var ok = true
            if memory.indexOfSelectedItem != 0 {
                if !personal.isEnabled { ok = personal.setEnabled(true) }
                else if memory.indexOfSelectedItem == 1 { ok = personal.undoLastLearning() }
                else if memory.indexOfSelectedItem == 2 { ok = personal.clear() }
                else { ok = personal.setEnabled(false) }
            }
            let learning = CorrectionSettings(model:opts.corrections, typos:opts.typos)
            ok = learning.apply(corrections.indexOfSelectedItem) && ok
            if !ok {
                let error = NSAlert()
                error.messageText = "本机记忆未能更新"
                error.informativeText = "请检查本机词典文件权限。磁盘上的数据可能仍存在。"
                error.runModal()
            }
            opts.key = key.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
            opts.terms = terms.string
            opts.custom = aliases.stringValue
            opts.longVoice = longForm.state == .on
            opts.polishVoice = polish.state == .on
            opts.autoStop = autoStop.state == .on
            opts.handsFree = handsFree.state == .on
            opts.realtime = live.state == .on
            opts.voiceCommands = commands.state == .on
            opts.autoPinyin = auto.state == .on && opts.online
            opts.abbreviatedPinyin = abbrev.state == .on && opts.autoPinyin
            opts.sharePinyinContext = previous.state == .on && opts.online
            opts.next = next.state == .on && opts.online
            session.configure()
        } else if cleared {
            opts.key = ""
            opts.next = false
            opts.abbreviatedPinyin = false
            opts.autoPinyin = false
            opts.sharePinyinContext = false
            session.configure()
        }
    }
}

// The preview and the installed IMK controller use exactly the same panel.
@MainActor func showSettings(_ session:Session) {
    SettingsDialog().run(session)
}
