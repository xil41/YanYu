import AppKit

/// Read-only by design. The editor keeps focus, including while scrolling.
@MainActor final class LongVoiceView: Bubble {
    struct State {
        var id: UUID?
        var revision: Int
        var text, tail, status: String
        var hasRaw, raw, literal, recording, ready, undo: Bool
        var canResume=false
        var interim=false
        var away=false
        var reviewing=false
    }
    private final class Readout: NSTextView {
        override var acceptsFirstResponder: Bool { false }
        override var needsPanelToBecomeKey: Bool { false }
    }
    private final class Control: NSButton {
        var stamp: (() -> Int)?
        var pressed: Int?
        override var needsPanelToBecomeKey: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            pressed = stamp?()
            defer { pressed = nil }
            super.mouseDown(with: event)
        }
    }

    private let title = label("",size:13,bold:true)
    private let icon = NSImageView()
    private let status = label("",size:12,color:.secondaryLabelColor)
    private let tail = label("",size:12,color:.secondaryLabelColor)
    private let source = label("原声",size:11,color:.tertiaryLabelColor)
    private let rule = NSBox()
    private let stop = Control(), cancel = Control(), confirm = Control()
    private let toggle = Control(), resume = Control(), undo = Control()
    private let scroll = NSScrollView()
    private let body = Readout(frame:.zero)
    private weak var owner: Session?
    private var state: State?
    private var stamp = 0
    private var recordingStamp = 0
    private var positions = [Bool: CGFloat]()
    private var controls:[Control] { [stop,cancel,confirm,toggle,resume,undo] }

    override init(frame:NSRect) {
        super.init(frame:frame)
        rule.boxType = .separator
        status.lineBreakMode = .byTruncatingTail
        tail.lineBreakMode = .byTruncatingHead
        body.isEditable=false
        body.isSelectable=false
        body.isRichText=false
        body.allowsUndo=false
        body.drawsBackground=false
        body.isVerticallyResizable=false
        body.isHorizontallyResizable=false
        body.textContainerInset = .zero
        body.textContainer?.lineFragmentPadding=0
        body.textContainer?.widthTracksTextView=false
        body.textContainer?.heightTracksTextView=false
        body.setAccessibilityLabel("听写正文")
        scroll.hasVerticalScroller=true
        scroll.hasHorizontalScroller=false
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers=true
        scroll.drawsBackground=false
        scroll.borderType = .noBorder
        scroll.automaticallyAdjustsContentInsets=false
        scroll.documentView=body
        for child in [icon,title,status,scroll,source,tail,rule] as [NSView] { addSubview(child) }
        for b in controls {
            b.refusesFirstResponder=true
            b.focusRingType = .none
            b.bezelStyle = .rounded
            b.target=self
            b.action = #selector(run(_:))
            if b === stop || b === cancel {
                b.stamp={ [weak self] in self?.recordingStamp ?? -1 }
            } else {
                b.stamp={ [weak self] in self?.stamp ?? -1 }
            }
            addSubview(b)
        }
        stop.title="停止录音"
        stop.bezelColor = .systemRed
        confirm.title="确认输入"
        confirm.bezelColor = .controlAccentColor
        cancel.title="取消"
        cancel.isBordered=false
        cancel.font = .systemFont(ofSize:13)
        cancel.toolTip="放弃这次听写"
        resume.title="继续说"
        glyph(undo,name:"arrow.uturn.backward",help:"撤销上次修改",pt:13)
        toggle.toolTip="在整理稿和原始转写之间切换"
        for b in [stop,confirm,resume,toggle] {b.font = .systemFont(ofSize:13,weight:.medium)}
    }
    required init?(coder:NSCoder) { fatalError() }

    func clear() {
        owner=nil
        state=nil
        stamp &+= 1
        recordingStamp &+= 1
        positions.removeAll()
        body.string=""
        title.stringValue=""
        status.stringValue=""
        tail.stringValue=""
        status.toolTip=nil
        for b in controls {b.isHidden=true}
    }

    @objc private func run(_ sender:Control) {
        guard !isHidden, !sender.isHidden, sender.isEnabled, let state, let id=state.id,
              let s=owner, s.longVoiceVisible, s.longVoiceID==id, s.keepsLongVoice || s.canAccept(),
              s.longVoiceID==id, s.longVoiceVisible else {return}
        // A caption can arrive while the mouse is held down. Stop and cancel
        // still belong to this recording, but never accept an unseen revision.
        if let down=sender.pressed, down != sender.stamp?() {return}
        if sender===stop { if s.longVoiceRecording {s.longVoiceAction(.stop)}; return }
        if sender===cancel {s.longVoiceAction(.cancel); return}
        guard s.longVoiceRevision==state.revision, s.longVoiceShowingRaw==state.raw,
              s.longVoiceText==state.text, s.longVoiceCanConfirm==state.ready,
              s.longVoiceRecording==state.recording else {return}
        if sender===toggle {s.longVoiceAction(.toggleRaw)}
        if sender===resume, s.longVoiceCanResume {s.longVoiceAction(.resume)}
        if sender===undo, s.longVoiceCanUndo {s.longVoiceAction(.undo)}
        if sender===confirm, state.ready, !state.recording, !state.text.isEmpty {s.longVoiceAction(.confirm)}
    }

    func render(_ session:Session, limit:NSSize) -> NSSize {
        if owner !== session {clear();owner=session}
        let raw=session.longVoiceRaw, live=session.longVoiceTail
        let value=State(id:session.longVoiceID,revision:session.longVoiceRevision,text:session.longVoiceText,
                        tail:live.isEmpty ? String(raw.suffix(128)):live,status:session.longVoiceStatus,hasRaw:!raw.isEmpty,
                        raw:session.longVoiceShowingRaw,literal:session.longVoiceLiteral,
                        recording:session.longVoiceRecording,ready:session.longVoiceCanConfirm,undo:session.longVoiceCanUndo,
                        canResume:session.longVoiceCanResume,interim:session.longVoiceInterim,
                        away:session.longVoiceAway,reviewing:session.longVoiceReview)
        return display(value,limit:limit)
    }

    // Keep a stable viewport during partials. Follow the newest paragraph only
    // if the reader had not scrolled back. Each comparison view has its own offset.
    @discardableResult func display(_ value:State,limit:NSSize) -> NSSize {
        let previous=state
        let fresh = previous == nil || previous?.id != value.id
        let switched = previous?.raw != value.raw
        let changed = previous?.text != value.text
        let mode = previous?.recording != value.recording || previous?.ready != value.ready ||
            previous?.canResume != value.canResume || previous?.away != value.away || previous?.reviewing != value.reviewing
        let shape=NSSize(width:min(limit.width,428),height:min(limit.height,248))
        let resized=fresh || shape != frame.size
        if fresh {positions.removeAll()}
        let clip=scroll.contentView
        let y=clip.bounds.minY
        let follow=y+clip.bounds.height >= body.frame.height-6
        if !fresh, switched, let before=previous {positions[before.raw]=y}
        if fresh || mode || switched || changed || previous?.revision != value.revision {stamp &+= 1}
        if fresh || previous?.recording != value.recording {recordingStamp &+= 1}
        state=value
        let width=shape.width,height=shape.height
        let compact=width<345, shallow=height<190
        let margin:CGFloat=compact ? 10 : 14
        let header:CGFloat=shallow ? 34 : 39
        let footer:CGFloat=shallow ? 39 : 45
        let showTail=height>=164
        let tailHeight:CGFloat=showTail ? 24:0
        let lineHeight:CGFloat=compact ? 20 : 22
        if resized {
            setFrameSize(shape)
            icon.frame=NSRect(x:margin,y:(header-18)/2,width:18,height:18)
            title.frame=NSRect(x:margin+24,y:(header-18)/2,width:59,height:18)
            cancel.frame=NSRect(x:width-margin-38,y:(header-28)/2,width:42,height:28)
            let left=title.frame.maxX+5
            status.frame=NSRect(x:left,y:(header-17)/2,width:max(0,cancel.frame.minX-left-4),height:17)
            // Keep whole lines at both ends of a following transcript.
            let room=height-header-footer-tailHeight-7
            let rows=max(1,floor(room/lineHeight))
            scroll.frame=NSRect(x:margin,y:header,width:width-2*margin,height:rows*lineHeight)
            source.frame=NSRect(x:margin,y:height-footer-21,width:27,height:16)
            tail.frame=NSRect(x:margin+34,y:height-footer-22,width:width-2*margin-34,height:17)
            rule.frame=NSRect(x:margin,y:height-footer,width:width-2*margin,height:1)
            let bottom=height-footer+(footer-30)/2
            let primary:CGFloat=compact ? 84:98
            confirm.frame=NSRect(x:width-margin-primary,y:bottom,width:primary,height:30)
            stop.frame=confirm.frame
            let secondary:CGFloat=compact ? 68:78
            resume.frame=NSRect(x:confirm.frame.minX-secondary-4,y:bottom,width:secondary,height:30)
            toggle.frame=NSRect(x:margin-3,y:bottom,width:compact ? 63:90,height:30)
            undo.frame=NSRect(x:toggle.frame.maxX+3,y:bottom,width:26,height:30)
            needsDisplay=true
        }
        if fresh || mode || switched || previous?.literal != value.literal || previous?.interim != value.interim || resized {
            title.stringValue=value.raw ? "原始转写" : value.interim ? "实时原话" : value.literal ? "逐字记录" : "语义成稿"
            let symbol=value.recording ? "waveform" : value.ready ? "checkmark.circle.fill" : "sparkles"
            icon.image=NSImage(systemSymbolName:symbol,accessibilityDescription:nil)?
                .withSymbolConfiguration(.init(pointSize:14,weight:.semibold))
            icon.contentTintColor=value.recording ? .systemRed : value.ready ? .systemGreen : .controlAccentColor
            toggle.title=value.raw ? (compact ? "返回" : "返回成稿") : (compact ? "原文" : "原文对照")
        }
        if fresh || mode || previous?.status != value.status {
            let phase=value.recording ? (value.away ? "后台录音" : "录音中") : value.ready ? "待确认" : (value.canResume || value.reviewing) ? "已停录" : "整理中"
            let suffix=" · 请确认"
            let detail=value.status.hasSuffix(suffix) ? String(value.status.dropLast(suffix.count)) : value.status
            status.stringValue=detail.hasPrefix(phase) ? detail :
                phase + (detail.isEmpty ? "" : " · " + detail)
            status.toolTip=status.stringValue
        }
        if fresh || previous?.tail != value.tail {
            let line=String(value.tail.suffix(160)).components(separatedBy:.newlines).joined(separator:" ")
            tail.stringValue=line.isEmpty ? "等待语音…" : line
        }
        source.isHidden = !showTail
        tail.isHidden = !showTail
        cancel.isHidden=false
        stop.isHidden = !value.recording
        confirm.title=value.away && value.reviewing ? "回原输入框" : "确认输入"
        confirm.isHidden=value.recording
        confirm.isEnabled=value.ready && !value.recording && !value.text.isEmpty
        resume.isHidden=value.recording || !value.canResume || width<248
        toggle.isHidden = !value.hasRaw
        undo.isHidden = !value.undo || (width<278 && !resume.isHidden)
        if fresh || switched || changed || resized || (mode && (value.text.isEmpty || value.ready)) {
            let placeholder=value.recording ? "说话后，文字会显示在这里。" :
                (value.canResume || value.reviewing) ? "未识别到内容，可继续说。" : "正在整理听写内容…"
            let contents=value.text.isEmpty ? placeholder : value.text
            let style=NSMutableParagraphStyle()
            style.minimumLineHeight=lineHeight
            style.maximumLineHeight=lineHeight
            style.lineBreakMode = .byWordWrapping
            let attributed=NSAttributedString(string:contents,attributes:[
                .font:NSFont.systemFont(ofSize:compact ? 14:15),
                .foregroundColor:value.text.isEmpty ? NSColor.secondaryLabelColor:NSColor.labelColor,
                .paragraphStyle:style])
            body.textStorage?.setAttributedString(attributed)
            let contentWidth=max(5,scroll.contentSize.width-8)
            body.textContainer?.containerSize=NSSize(width:contentWidth,height:.greatestFiniteMagnitude)
            if let layout=body.layoutManager, let container=body.textContainer {
                layout.ensureLayout(for:container)
                let used=layout.usedRect(for:container).maxY
                let h=max(clip.bounds.height,ceil(used/lineHeight)*lineHeight)
                body.setFrameSize(NSSize(width:contentWidth,height:h))
                let bottom=max(0,h-clip.bounds.height)
                let target:CGFloat
                if fresh {target=value.recording ? bottom:0}
                else if switched {target=positions[value.raw] ?? 0}
                else if value.ready && previous?.ready != true && follow {target=0}
                else {target=follow && (value.recording || previous?.recording==true) ? bottom:y}
                clip.scroll(to:NSPoint(x:0,y:min(max(0,target),bottom)))
                scroll.reflectScrolledClipView(clip)
            }
        }
        return shape
    }
}
