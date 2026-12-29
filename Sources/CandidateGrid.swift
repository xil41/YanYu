import AppKit

/// Created only when the user opens the five-page view.
@MainActor final class CandidateGrid:NSView {
    private weak var session:Session?
    private let title=label("",size:14,bold:true), counter=label("",size:11,color:.secondaryLabelColor)
    private let previous=CandidateSymbolButton(),next=CandidateSymbolButton(),close=CandidateSymbolButton()
    private let divider=NSBox()
    private var slots=[CandidateSlot]()
    private var pages=[NSButton]()
    private var row = 0
    private struct Style:Equatable {
        let value:String, active:Bool, selected:Bool, gpt:Bool
        let field:CGFloat
    }
    private var current=[Style?](repeating:nil,count:25)
    private let numberFont=NSFont.monospacedDigitSystemFont(ofSize:10,weight:.medium)
    private let wordFont=NSFont.systemFont(ofSize:14)
    private let compactFont=NSFont.systemFont(ofSize:12)
    private func place(_ view:NSView,_ box:NSRect) {
        if view.frame != box {view.frame=box}
    }
    private func highlight(_ line:Int)->NSRect {
        NSRect(x:4,y:36+CGFloat(line)*31,width:bounds.width-8,height:31)
    }
    override var isFlipped:Bool {true}
    override init(frame:NSRect) {
        super.init(frame:frame)
        title.lineBreakMode = .byTruncatingMiddle
        counter.alignment = .center
        divider.boxType = .separator
        for v in [title,counter,divider] {addSubview(v)}
        for (button,icon,name) in [(previous,"chevron.left","前五页"),(next,"chevron.right","后五页"),(close,"chevron.up","收起候选  Esc")] {
            glyph(button,name:icon,help:name,pt:11)
            button.target=self
            button.action = #selector(jump(_:))
            addSubview(button)
        }
        for j in 0..<5 {
            let page=NSButton()
            page.font = .monospacedDigitSystemFont(ofSize:11,weight:.medium)
            page.isBordered=false
            page.focusRingType = .none
            page.target=self
            page.tag=j
            page.action = #selector(changeRow(_:))
            addSubview(page)
            pages.append(page)
            for i in 0..<5 {
                let cell=CandidateSlot(index:5*j+i)
                cell.pressed={ [weak self] k in
                    guard let s=self?.session,let chosen=s.buffer.selectInGrid(k) else{return}
                    if let pick=s.onPick {pick(chosen)} else {s.select(chosen)}
                }
                addSubview(cell)
                slots.append(cell)
            }
        }
    }
    required init?(coder:NSCoder){fatalError()}
    @objc private func changeRow(_ sender:NSButton) {
        guard let session else{return}
        session.gridMove(sender.tag-row)
    }
    @objc private func jump(_ sender:NSButton) {
        if sender===close {session?.expandCandidates(false)}
        else {session?.gridMove(sender===previous ? -5:5)}
    }
    override func draw(_ dirtyRect:NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect:highlight(row),
                     xRadius:6,yRadius:6).fill()
    }
    func clear() {
        session=nil
        title.stringValue="";title.toolTip=nil
        for i in slots.indices where current[i] != nil {
            slots[i].clear()
            current[i]=nil
        }
        isHidden=true
    }
    func render(_ s:Session,limit:CGFloat,tools:CGFloat=0)->NSSize {
        session=s
        let c=s.buffer, words=c.grid
        let oldRow=row
        row=c.pageNumber-c.gridStart
        let lines=(words.count+4)/5
        let wide=words.contains{$0.utf8.count>6}
        let w=min(limit,wide ? 420:344)
        let size=NSSize(width:w,height:CGFloat(41+31*lines))
        let resized=frame.size != size
        if resized {frame=NSRect(origin:.zero,size:size)}
        let field=floor((w-36)/5)
        let edge=w-tools
        place(title,NSRect(x:12,y:8,width:max(10,edge-132),height:21))
        let heading=s.note.isEmpty ? c.selectedText : s.note
        if title.stringValue != heading {
            title.stringValue=heading
            title.toolTip=heading
        }
        place(previous,NSRect(x:edge-116,y:5,width:22,height:25))
        place(counter,NSRect(x:edge-94,y:10,width:42,height:17))
        place(next,NSRect(x:edge-52,y:5,width:22,height:25))
        place(close,NSRect(x:edge-29,y:5,width:22,height:25))
        let hasPrevious=c.gridStart>0,hasNext=c.gridStart+lines<c.numberOfPages
        if previous.isEnabled != hasPrevious {previous.isEnabled=hasPrevious}
        if next.isEnabled != hasNext {next.isEnabled=hasNext}
        let label=c.pageLabel
        if counter.stringValue != label {counter.stringValue=label}
        place(divider,NSRect(x:8,y:33,width:w-16,height:1))
        for (j,page) in pages.enumerated() {
            if page.isHidden != (j>=lines) {page.isHidden=j>=lines}
            if j>=lines {continue}
            let number=String(c.gridStart+j+1)
            if page.title != number {
                page.title=number
                page.setAccessibilityLabel("第 \(number) 页")
            }
            let tint:NSColor=j==row ? .controlAccentColor:.secondaryLabelColor
            if page.contentTintColor != tint {page.contentTintColor=tint}
            place(page,NSRect(x:4,y:36+CGFloat(j)*31,width:24,height:30))
        }
        for (i,slot) in slots.enumerated() {
            guard i<words.count else {
                if current[i] != nil {slot.clear();current[i]=nil}
                continue
            }
            let col=i%5, active=i/5==row, selected=active && col==c.selected
            let value=words[i],gpt=c.isGPTCandidate(words[i])
            let style=Style(value:value,active:active,selected:selected,gpt:gpt,field:field)
            if current[i]==style {continue}
            current[i]=style
            let text=NSMutableAttributedString(string:"")
            if active {
                text.append(NSAttributedString(string:"\(col+1)  ",attributes:[
                    .font:numberFont,
                    .foregroundColor:selected ? NSColor.white : NSColor.secondaryLabelColor]))
            }
            if gpt { text.append(modelBadge(selected)) }
            // The title shows the full selection. A differing suffix is more
            // informative than repeating a common sentence prefix in each cell.
            let length=value.count
            let four = !gpt && length==4 && field>=76 && !value.utf8.contains(where:{$0<128})
            let short = length>(gpt && active && field<74 ? 2:3) && !four ? "…" + String(value.suffix(2)) : value
            text.append(NSAttributedString(string:short,attributes:[
                .font:four ? compactFont:wordFont,.foregroundColor:selected ? NSColor.white:NSColor.labelColor]))
            slot.update(text,full:value,selected:selected,gpt:gpt)
            place(slot,NSRect(x:29+field*CGFloat(col),y:38+CGFloat(i/5)*31,width:field-1,height:27))
            if slot.isHidden {slot.isHidden=false}
        }
        if resized || isHidden {
            needsDisplay=true
        } else if oldRow != row {
            setNeedsDisplay(highlight(oldRow))
            setNeedsDisplay(highlight(row))
        }
        if isHidden {isHidden=false}
        return size
    }
}
