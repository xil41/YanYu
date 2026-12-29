import AppKit

/// AppKit geometry and scrolling only. No speech session, audio, network or editor.
@MainActor func runLongVoiceViewChecks() {
    let view=LongVoiceView(frame:.zero)
    var sample=LongVoiceView.State(id:UUID(),revision:1,
        text:String(repeating:"请保留原有的符号和单位，下一段讨论 Python、LaTeX 以及数值精度。\n",count:75),
        tail:"刚才讲的 LaTeX，啊不对，是 Python。",status:"02:37",hasRaw:true,
        raw:false,literal:false,recording:true,ready:false,undo:true)
    func check(_ width:CGFloat,_ height:CGFloat) {
        let result=view.display(sample,limit:NSSize(width:width,height:height))
        precondition(result.width<=width && result.height<=height && result==view.bounds.size)
        let shown=view.subviews.filter{!$0.isHidden}
        for control in shown {
            precondition(view.bounds.contains(control.frame),"Out of bounds: \(control.frame)")
            for other in shown where other !== control {
                precondition(control.frame.intersection(other.frame).isEmpty,"Overlap \(control.frame) and \(other.frame)")
            }
        }
        let buttons=shown.compactMap{$0 as? NSButton}
        precondition(buttons.allSatisfy{$0.refusesFirstResponder && !$0.needsPanelToBecomeKey})
        precondition(buttons.contains{$0.title=="取消"})
        precondition(buttons.contains{$0.title=="停止录音"} == sample.recording)
        precondition(buttons.contains{$0.title=="继续说"} == (sample.canResume && !sample.recording))
        precondition(buttons.contains{$0.title=="确认输入" && $0.isEnabled} == (sample.ready && !sample.recording && !sample.text.isEmpty))
    }
    for dark in [false,true] {
        view.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
        for w:CGFloat in [256,280,300,360,428,1200] {
            sample.recording=true;sample.ready=false;sample.canResume=false
            check(w,160)
            sample.away=true
            check(w,160)
            sample.recording=false
            sample.reviewing=true
            check(w,200)
            precondition(view.subviews.compactMap{$0 as? NSButton}.contains{$0.title=="回原输入框" && !$0.isEnabled})
            sample.away=false
            sample.reviewing=false
            check(w,200)
            sample.ready=true;sample.canResume=true
            check(w,248)
        }
    }
    let scroll=view.subviews.compactMap{$0 as? NSScrollView}.first!
    let body=scroll.documentView as! NSTextView
    precondition(!body.isEditable && !body.isSelectable && !body.acceptsFirstResponder)
    precondition(body.string==sample.text && body.frame.height>scroll.frame.height*2)
    let clip=scroll.contentView
    clip.scroll(to:NSPoint(x:0,y:92))
    let start=clip.bounds.minY
    precondition(start>0)
    sample.text+="新增一段。"
    sample.revision+=1
    check(428,248)
    precondition(abs(clip.bounds.minY-start)<1)
    sample.raw=true;check(428,248)
    precondition(clip.bounds.minY<1)
    sample.raw=false;check(428,248)
    precondition(abs(clip.bounds.minY-start)<1)
    sample.id=UUID()
    check(428,248)
    precondition(clip.bounds.minY<1)
    sample.id=UUID();sample.recording=true;sample.ready=false
    check(428,248)
    sample.text+=String(repeating:"后续段落。\n",count:10)
    check(428,248)
    precondition(abs(clip.bounds.maxY-body.frame.height)<2)
    precondition(clip.bounds.minY.truncatingRemainder(dividingBy:22)<1)
    sample.recording=false;sample.ready=true;sample.canResume=true
    check(428,248)
    precondition(clip.bounds.minY<1)
    sample.text="";sample.recording=false;sample.ready=false;sample.canResume=true
    check(428,248)
    view.clear()
    precondition(body.string.isEmpty && view.subviews.compactMap{$0 as? NSButton}.allSatisfy(\.isHidden))
    print("Long dictation layout, review controls, read-only scrolling, follow and clearing passed")
}
