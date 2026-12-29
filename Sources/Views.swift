import AppKit
import CoreText

@MainActor func label(_ title:String, size:CGFloat = 13, bold:Bool = false, color:NSColor = .labelColor) -> NSTextField {
    let v = NSTextField(labelWithString:title)
    v.textColor = color
    v.font = .systemFont(ofSize:size, weight:bold ? .semibold : .regular)
    v.lineBreakMode = .byTruncatingTail
    return v
}

@MainActor class Bubble: NSView {
    override var isFlipped:Bool { true }
    override var isOpaque: Bool { false }
    private var outline:NSBezierPath?
    private var outlineBounds=NSRect.zero
    override func draw(_ dirtyRect:NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using:.copy)
        if outline == nil || outlineBounds != bounds {
            outlineBounds=bounds
            let path=NSBezierPath(roundedRect:bounds.insetBy(dx:0.5,dy:0.5),xRadius:10,yRadius:10)
            path.lineWidth=0.65
            outline=path
        }
        NSColor.controlBackgroundColor.setFill()
        outline?.fill()
        NSColor.separatorColor.withAlphaComponent(0.28).setStroke()
        outline?.stroke()
    }
}

@MainActor func glyph(_ b:NSButton, name:String, help:String, pt:CGFloat = 13) {
    b.title = ""
    b.isBordered = false
    b.imagePosition = .imageOnly
    b.image = NSImage(systemSymbolName:name,accessibilityDescription:help)?
        .withSymbolConfiguration(.init(pointSize:pt,weight:.medium))
    b.toolTip = help
    b.setAccessibilityLabel(help)
    b.contentTintColor = .secondaryLabelColor
    b.focusRingType = .none
}

@MainActor private let badgeLabels:[NSAttributedString] = [false,true].map { highlighted in
    NSAttributedString(string:"✦ ",attributes:[
        .font:NSFont.systemFont(ofSize:10,weight:.medium),
        .foregroundColor:highlighted ? NSColor.white : NSColor.controlAccentColor,
        .baselineOffset:1])
}
@MainActor func modelBadge(_ highlighted:Bool) -> NSAttributedString {
    badgeLabels[highlighted ? 1:0]
}

// An optional, short-lived shaped line for a numbered, plain Han candidate.
// TextKit retains responsibility for mixed content, badges, speech, ellipses,
// selection grids and any row which cannot fit completely in the slot.
@MainActor final class CandidateHanLine {
    struct Metrics: Equatable {
        let width:Double, ascent:CGFloat, descent:CGFloat, leading:CGFloat
    }
    let metrics:Metrics
    private let line:CTLine
    private let appearance:NSAppearance

    init?(_ title:NSAttributedString, word:String, selected:Bool, appearance:NSAppearance) {
        let n=word.utf16.count
        guard (1...12).contains(n),title.length==n+3,
              word.unicodeScalars.allSatisfy({ (0x4e00...0x9fff).contains($0.value) }) else {return nil}
        self.appearance=appearance
        var shaped:CTLine?
        appearance.performAsCurrentDrawingAppearance {
            shaped=CTLineCreateWithAttributedString(title as CFAttributedString)
        }
        guard let shaped else { return nil }
        line=shaped
        var a:CGFloat=0,d:CGFloat=0,l:CGFloat=0
        let w=CTLineGetTypographicBounds(line,&a,&d,&l)
        guard w>0 && a>0 else{return nil}
        metrics=Metrics(width:w,ascent:a,descent:d,leading:l)
    }

    func isCurrent(_ appearance:NSAppearance) -> Bool {
        self.appearance===appearance
    }

    func paint(origin:NSPoint, size:NSSize, appearance:NSAppearance)->Bool {
        guard self.appearance===appearance, abs(metrics.width-Double(size.width))<=1.0,
              let ctx=NSGraphicsContext.current?.cgContext, ctx.ctm.b==0,ctx.ctm.c==0,
              ((ctx.ctm.a==2 && ctx.ctm.d == -2) ||
               (ctx.ctm.a==1 && ctx.ctm.d == 1 && NSGraphicsContext.current?.isFlipped==true))
        else {return false}
        let originalMatrix=ctx.textMatrix, originalPosition=ctx.textPosition
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x:origin.x,y:origin.y+ceil(metrics.ascent))
        ctx.scaleBy(x:1,y:-1)
        ctx.textPosition = .zero
        CTLineDraw(line,ctx)
        ctx.restoreGState()
        ctx.textMatrix=originalMatrix
        ctx.textPosition=originalPosition
        return true
    }
}

// A fixed hit target per slot. AppKit doesn't need to allocate and lay out
// a new button title, bezel and backing layer for each candidate on every key.
@MainActor final class CandidateSlot: NSView {
    let index:Int
    private var downText:String?
    private var content:NSAttributedString?
    private var prepared:CandidateHanLine?
    private var titleSize:NSSize = .zero
    private var selectionRect=NSRect.zero
    private var selectionShape:NSBezierPath?
    private var selected = false
    private var model = false
    private(set) var full = ""
    var pressed:((Int)->Void)?
    override var isFlipped:Bool { true }
    init(index:Int) {
        self.index=index
        super.init(frame:.zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        isHidden=true
    }
    required init?(coder:NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func mouseDown(with event:NSEvent) { downText=full }
    override func mouseUp(with event:NSEvent) {
        defer { downText=nil }
        if downText == full && bounds.contains(convert(event.locationInWindow,from:nil)) {
            _ = accessibilityPerformPress()
        }
    }
    override func accessibilityPerformPress() -> Bool {
        guard !isHidden, !full.isEmpty, let pressed else { return false }
        pressed(index)
        return true
    }
    func update(_ text:NSAttributedString, full:String, selected:Bool, gpt:Bool=false, size:NSSize?=nil, prepared:CandidateHanLine?=nil) {
        if content === text && self.selected == selected && self.full == full && model == gpt {return}
        self.selected=selected
        content=text
        self.prepared=prepared
        titleSize=size ?? text.size()
        if self.full != full || model != gpt {
            self.full=full
            model=gpt
            let caption = gpt ? full + " · GPT 候选" : full
            toolTip=caption
            setAccessibilityLabel(caption)
        }
        needsDisplay=true

    }
    func clear() {
        downText=nil
        guard content != nil || !isHidden else {return}
        content=nil
        prepared=nil
        full=""
        toolTip=nil
        setAccessibilityLabel("")
        isHidden=true
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let content else { return }
        if selected {
            NSColor.controlAccentColor.setFill()
            if selectionShape == nil || selectionRect != bounds {
                selectionRect=bounds
                selectionShape=NSBezierPath(roundedRect:bounds,xRadius:6,yRadius:6)
            }
            selectionShape?.fill()
        }
        let y = floor((bounds.height-titleSize.height)/2)
        if titleSize.width <= bounds.width-14 {
            let origin=NSPoint(x:floor((bounds.width-titleSize.width)/2),y:y)
            if let prepared,prepared.paint(origin:origin,size:titleSize,appearance:effectiveAppearance) {return}
            content.draw(at:origin)
        } else {
            content.draw(with:NSRect(x:8,y:y,width:bounds.width-16,height:ceil(titleSize.height)+1),
                         options:[.usesLineFragmentOrigin,.truncatesLastVisibleLine])
        }
    }
}


@MainActor final class Choices: Bubble {
    private let normalFont = NSFont.systemFont(ofSize:15,weight:.regular)
    // Permanent cache contains only non-user labels. Full titles live for
    // the current composition only, in the five bounded layouts below.
    private static let markers:[NSAttributedString] = {
        let font = NSFont.monospacedDigitSystemFont(ofSize:11,weight:.regular)
        return (0..<11).map { index in
            let marker = index == 10 ? "⇥" : String(index%5+1)
            let color:NSColor = (5..<10).contains(index) ? .white.withAlphaComponent(0.84) : .secondaryLabelColor
            return NSAttributedString(string:marker+"  ",attributes:[.font:font,.foregroundColor:color])
        }
    }()
    private let status = label("",size:13,color:.secondaryLabelColor)
    private var rows = [CandidateSlot]()
    private let left = CandidateSymbolButton()
    private let right = CandidateSymbolButton()
    private let expand = CandidateSymbolButton()
    private let pageCount = label("",size:10,color:.secondaryLabelColor)
    private var grid:CandidateGrid?
    private var toolbar:CandidateToolbar?
    func updateActivity(_ session:Session) {
        guard current === session, let toolbar, !toolbar.isHidden else {return}
        toolbar.reflect(session)
    }
    private func placeTools(_ session:Session, width:CGFloat, reserve:CGFloat, top:CGFloat=3) {
        guard reserve>0 else {return}
        let v:CandidateToolbar
        if let toolbar {v=toolbar}
        else {
            v=CandidateToolbar()
            toolbar=v
            addSubview(v)
        }
        v.reflect(session)
        let origin=NSPoint(x:width-reserve-4,y:top)
        if v.frame.origin != origin { v.setFrameOrigin(origin) }
        if v.isHidden {v.isHidden=false}
    }
    private var lastScroll:TimeInterval = 0
    override func scrollWheel(with event:NSEvent) {
        guard let current,!current.buffer.voice,!current.buffer.isEmpty,
              event.momentumPhase.isEmpty,abs(event.scrollingDeltaY)>0.2 else{return}
        if event.hasPreciseScrollingDeltas && event.timestamp-lastScroll<0.14 {return}
        lastScroll=event.timestamp
        current.gridMove(event.scrollingDeltaY<0 ? 1:-1)
    }
    @objc private func expandRows(){
        current?.expandCandidates(true)
    }
    private weak var current: Session?
    private var shown = [Int]()
    private struct RowStyle: Equatable {
        let text:String, next:Bool, selected:Bool, full:String, gpt:Bool, plain:Bool
    }
    private struct RowLayout {
        let style:RowStyle
        let title:NSAttributedString
        let size:NSSize
        let line:CandidateHanLine?
    }
    // Same marker, font and shaped metrics must match. Keep no previous text.
    private struct Measurement {
        let metrics:CandidateHanLine.Metrics
        let native:NSSize
    }
    private var sizes=[Measurement?](repeating:nil,count:5*12)
    // Caret movement and retries can leave the whole visible page unchanged.
    // Compare the five existing row styles, without retaining a second text copy.
    private struct PageGeometry:Equatable {
        let limit:CGFloat, tools:CGFloat
        let page:Int, pages:Int, selected:Int, count:Int
        let expandable:Bool
    }
    private var previousPage:PageGeometry?
    private var previousSize=NSSize.zero
    private var rendered = [RowLayout?](repeating:nil,count:5)
    private func layout(_ i:Int, _ style:RowStyle, allowPlain:Bool) -> RowLayout {
        let old=rendered[i]
        if let old,old.style==style,old.line?.isCurrent(effectiveAppearance) != false {return old}
        let marker=Self.markers[style.next ? 10 : i+(style.selected ? 5 : 0)]
        let text=NSMutableAttributedString(attributedString:marker)
        if style.gpt {text.append(modelBadge(style.selected))}
        let visible=style.text.utf8.count <= 90 ? style.text : String(style.text.prefix(90))
        text.append(NSAttributedString(string:visible,attributes:[
            .font:normalFont,.foregroundColor:style.selected ? NSColor.white : NSColor.labelColor]))
        let line = allowPlain
            ? CandidateHanLine(text,word:visible,selected:style.selected,appearance:effectiveAppearance) : nil
        // A selection change affects only foreground colors.
        let size:NSSize
        if let old, old.style.text==style.text, old.style.next==style.next, old.style.gpt==style.gpt {
            size=old.size
        } else if let line {
            let key=12*i+visible.utf16.count-1
            if let old=sizes[key],old.metrics==line.metrics {
                size=old.native
            } else {
                size=text.size()
                sizes[key]=Measurement(metrics:line.metrics,native:size)
            }
        } else {size=text.size()}
        let row=RowLayout(style:style,title:text,size:size,line:line)
        rendered[i]=row
        return row
    }
    private func concealRows() {
        for i in shown {rows[i].isHidden=true}
        shown.removeAll(keepingCapacity:true)
    }
    private func show(_ view:NSView,_ visible:Bool) {
        if view.isHidden == visible {view.isHidden = !visible}
    }
    func clear() {
        current = nil
        previousPage=nil
        if let toolbar, !toolbar.isHidden {toolbar.clear()}
        if let grid, !grid.isHidden {grid.clear()}
        shown.removeAll(keepingCapacity:true)
        // A normal conversion has no status text. Avoid sending
        // redundant text layout and tooltip invalidations on every Space.
        if !status.stringValue.isEmpty {status.stringValue = ""}
        if status.toolTip != nil {status.toolTip = nil}
        for (i,b) in rows.enumerated() where rendered[i] != nil {
            rendered[i] = nil
            b.clear()
        }
    }
    static let height:CGFloat = 36
    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(status)
        pageCount.font = .monospacedDigitSystemFont(ofSize:10,weight:.medium)
        pageCount.alignment = .center
        addSubview(pageCount)
        glyph(expand,name:"chevron.down",help:"展开五页候选  ↓",pt:11)
        expand.target=self
        expand.action = #selector(expandRows)
        addSubview(expand)
        for idx in 0..<5 {
            let b = CandidateSlot(index:idx)
            b.pressed = { [weak self] i in self?.pick(i) }
            rows.append(b)
            addSubview(b)
        }
        for (b,name,help) in [(left,"chevron.left","上一页"),(right,"chevron.right","下一页")] {
            glyph(b,name:name,help:help,pt:10)
            b.target = self
            b.action = #selector(page(_:))
            addSubview(b)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    private func pick(_ index:Int) {
        if let onPick = current?.onPick { onPick(index) } else { current?.select(index) }
    }
    @objc private func page(_ sender:NSButton) {
        guard let current, let first = shown.first, let last = shown.last else { return }
        let buffer = current.buffer
        if sender === right && last + 1 < buffer.page.count { current.step(last + 1 - buffer.selected) }
        else if sender === left && first > 0 { current.step(first - 1 - buffer.selected) }
        else { current.flip(sender === left ? -1 : 1) }
    }
    // Draw only whole candidates that fit, keeping the current selection visible.
    // Keyboard numbering remains stable even while scrolling to later candidates.
    func fill(_ session: Session, limit outer:CGFloat, preview:Bool = false) -> NSSize {
        let prior=current === session ? previousPage:nil
        previousPage=nil
        current = session
        let tools:CGFloat = session.onTool != nil && !preview && outer>=260 ? CandidateToolbar.width : 0
        if tools==0, let toolbar, !toolbar.isHidden {toolbar.clear()}
        let limit=outer-tools
        let comp = session.buffer
        if comp.expanded && !comp.voice && !comp.isEmpty && session.liveCaption.isEmpty && !session.speech.isBusy {
            concealRows()
            for v in [left,right,expand,pageCount,status] where !v.isHidden {v.isHidden=true}
            if grid==nil {
                let v=CandidateGrid(frame:.zero)
                addSubview(v,positioned:.below,relativeTo:nil)
                grid=v
            }
            let size=grid!.render(session,limit:outer,tools:tools)
            placeTools(session,width:size.width,reserve:tools,top:2)
            if frame.size != size { setFrameSize(size); needsDisplay=true }
            return size
        }
        if let grid,!grid.isHidden {grid.clear()}
        // Streaming never changes candidate selection or measures the old draft.
        // Only a short, noninteractive line is refreshed as words arrive.
        if !session.liveCaption.isEmpty || session.speech.isBusy || session.hasCommandChoice {
            concealRows()
            for v in [left,right,expand,pageCount] where !v.isHidden {v.isHidden=true}
            show(status,true)
            if status.lineBreakMode != .byTruncatingMiddle {status.lineBreakMode = .byTruncatingMiddle}
            let line = session.line
            if status.stringValue != line { status.stringValue = line }
            if status.toolTip != nil {status.toolTip = nil}
            let width = min(limit, ceil(status.intrinsicContentSize.width) + 39)
            let box = NSRect(x:12,y:9,width:width-24,height:19)
            if status.frame != box { status.frame = box }
            let size = NSSize(width:width+tools,height:Self.height)
            placeTools(session,width:size.width,reserve:tools)
            if frame.size != size { setFrameSize(size); needsDisplay = true }
            return size
        }
        if status.lineBreakMode != .byTruncatingTail {status.lineBreakMode = .byTruncatingTail}
        let next = !session.hint.isEmpty
        let values = next ? [session.hint] : comp.page
        var entries = values
        if preview && comp.voice && !next {
            entries = session.voiceLabels
        }
        let selected = next ? 0 : comp.selected
        let ready = comp.voice && tools>0 && !session.thinking
        let note = ready && (session.note.isEmpty || session.note.hasPrefix("整理稿与")) ? "空格确认" : session.note
        let showNote = !entries.isEmpty && !note.isEmpty && !note.hasPrefix("已补充")
            && !note.hasPrefix("GPT 候选") && !note.hasPrefix("整理稿与")
        let paging = !next && (entries.count > 1 || comp.hasPreviousPage || comp.hasNextPage)
        let expandable = !next && comp.canBrowseWords
        let showCount = !next && comp.numberOfPages>1
        if !preview && !next && !comp.voice && note.isEmpty && !entries.isEmpty {
            let page=PageGeometry(limit:limit,tools:tools,page:comp.pageNumber,pages:comp.numberOfPages,
                                  selected:selected,count:entries.count,expandable:expandable)
            previousPage=page
            if prior==page && frame.size==previousSize && entries.indices.allSatisfy({ i in
                guard let old=rendered[i] else {return false}
                return old.style.full==entries[i] && old.style.gpt==comp.isGPTCandidate(entries[i])
            }) {
                placeTools(session,width:frame.width,reserve:tools)
                return frame.size
            }
        }
        let strip:CGFloat=(paging ? 38:0)+(showCount ? 36:0)+(expandable ? 22:0)
        let free=max(1,limit-strip-10)
        let noticeWidth:CGFloat = showNote
            ? min(max(0,free-58),limit*0.50,ceil((note as NSString).size(withAttributes:[.font:status.font ?? NSFont.systemFont(ofSize:13)]).width)+16) : 0
        let available = free-noticeWidth
        var x:CGFloat = 5
        show(status,entries.isEmpty || noticeWidth>8)
        show(left,paging)
        show(right,paging)
        show(expand,expandable)
        show(pageCount,showCount)
        shown.removeAll(keepingCapacity:true)
        var measuredThrough = -1
        if entries.isEmpty {
            let line=session.line
            if status.stringValue != line {status.stringValue=line}
            if status.toolTip != line {status.toolTip=line}
            let w = min(limit-24,ceil(status.intrinsicContentSize.width)+3)
            let box=NSRect(x:12,y:9,width:w,height:19)
            if status.frame != box {status.frame=box}
            x = w + 19
        } else {
            if noticeWidth<=8 && !status.stringValue.isEmpty { status.stringValue = ""; status.toolTip = nil }
            // Preserve the greedy packing and original page numbers. First
            // ensure the selection fits, then stop at the first overflow.
            func width(_ i:Int)->CGFloat {
                if i<=measuredThrough {return min(available,ceil(rendered[i]!.size.width)+17)}
                let full=values[i]
                let style=RowStyle(text:entries[i],next:next,selected:i==selected && !next,
                                   full:full,gpt:next ? session.hintIsModel : comp.isGPTCandidate(full),
                                   plain:!preview && !next && !comp.voice)
                let row=layout(i,style,allowPlain:style.plain && !style.gpt && style.text==full)
                measuredThrough=i
                return min(available,ceil(row.size.width)+17)
            }
            var start=0
            var used:CGFloat=0
            for i in 0...selected {used+=width(i)}
            while start<selected && used>available {used-=width(start);start+=1}
            for i in start..<entries.count {
                if i>start && x+17>available+5 {break}
                let w=width(i)
                guard x+w<=available+5,let row=rendered[i] else {break}
                shown.append(i)
                let b=rows[i]
                b.update(row.title,full:row.style.full,selected:row.style.selected,gpt:row.style.gpt,size:row.size,prepared:row.line)
                let box = NSRect(x:x,y:4,width:w,height:28)
                if b.frame != box { b.frame = box }
                if b.isHidden { b.isHidden = false }
                x += w
            }
            if paging {
                let prev = start > 0 || comp.hasPreviousPage
                let more = (shown.last ?? 0) < entries.count - 1 || comp.hasNextPage
                if left.isEnabled != prev { left.isEnabled = prev }
                if right.isEnabled != more { right.isEnabled = more }
                let square=NSRect(x:x+1,y:5,width:18,height:26)
                if left.frame != square {left.frame=square}
                x+=19
                if showCount {
                    let value=comp.pageLabel
                    if pageCount.stringValue != value {pageCount.stringValue=value}
                    let box=NSRect(x:x,y:10,width:36,height:16)
                    if pageCount.frame != box {pageCount.frame=box}
                    x+=36
                }
                let other=NSRect(x:x,y:5,width:18,height:26)
                if right.frame != other {right.frame=other}
                x+=19
            }
            if expandable {
                let box=NSRect(x:x,y:5,width:22,height:26)
                if expand.frame != box {expand.frame=box}
                x+=22
            }
        }
        for i in rows.indices where !shown.contains(i) {
            if i>measuredThrough { rendered[i]=nil }
            if !rows[i].isHidden || !rows[i].full.isEmpty { rows[i].clear() }
        }
        if noticeWidth>8 {
            if status.stringValue != note {status.stringValue=note}
            if status.toolTip != note {status.toolTip=note}
            let box=NSRect(x:x+4,y:9,width:noticeWidth-8,height:19)
            if status.frame != box {status.frame=box}
            x += noticeWidth
        }
        let size = NSSize(width:x+5+tools,height:Self.height)
        previousSize=size
        placeTools(session,width:size.width,reserve:tools)
        if frame.size != size { setFrameSize(size); needsDisplay = true }
        return size
    }
}

@MainActor private final class CandidateWindow: NSPanel {
    override var canBecomeKey: Bool { contentView is LongVoiceView ? false : super.canBecomeKey }
    override var canBecomeMain: Bool { false }
}

@MainActor final class CandidatePanel {
    private let window = CandidateWindow(contentRect:NSRect(x:0,y:0,width:200,height:36),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:true)
    private var longVoice: LongVoiceView?
    private var voiceAnchor: NSPoint?
    private var voiceID: UUID?
    let choices = Choices(frame:NSRect(x:0,y:0,width:200,height:36))
    init() {
        window.contentView = choices
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient]
        window.isReleasedWhenClosed = false
    }
    func render(_ session:Session, at rect:NSRect,preview:Bool = false) {
        let long = session.longVoiceVisible
        guard session.visible || long else { hide(); return }
        // A client may have no caret rectangle. In that case do not have
        // streaming updates chase the pointer while the reader scrolls.
        if long && (voiceAnchor == nil || voiceID != session.longVoiceID) {
            voiceID=session.longVoiceID
            voiceAnchor=rect == .zero ? NSEvent.mouseLocation : rect.origin
        }
        let anchor = long ? (voiceAnchor ?? rect.origin) : (rect == .zero ? NSEvent.mouseLocation : rect.origin)
        guard let screen = NSScreen.screens.first(where:{$0.frame.contains(anchor)}) ?? NSScreen.main else {return}
        let area = screen.visibleFrame.insetBy(dx:6,dy:6)
        let size: NSSize
        if long {
            if longVoice == nil {
                choices.clear()
                let reader=LongVoiceView(frame:.zero)
                longVoice=reader
                window.contentView=reader
            }
            size=longVoice!.render(session,limit:area.size)
        } else {
            dismissReader()
            size=choices.fill(session,limit:min(420,area.width),preview:preview)
        }
        let x = max(area.minX,min(area.maxX-size.width,anchor.x))
        let y = anchor.y-size.height-4 >= area.minY ? anchor.y-size.height-4 : min(area.maxY-size.height,anchor.y+rect.height+4)
        let frame = NSRect(origin:NSPoint(x:x,y:min(area.maxY-size.height,max(area.minY,y))),size:size)
        // Avoid synchronously forcing two full layout/display passes. AppKit
        // presents the invalidated content on this same event-loop iteration.
        if window.frame != frame { window.setFrame(frame,display:false) }
        if !window.isVisible { window.orderFrontRegardless() }
    }
    func hide() {
        if window.isVisible { window.orderOut(nil) }
        dismissReader()
        choices.clear()
    }
    private func dismissReader() {
        guard let reader=longVoice else {return}
        reader.clear()
        window.contentView=choices
        longVoice=nil
        voiceID=nil
        voiceAnchor=nil
    }
}
