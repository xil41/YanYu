import Foundation

enum LongVoiceAction { case stop, cancel, confirm, toggleRaw, resume, undo }

/// A document lives only while its original editor remains active. Keep
/// tentative captions, verified words and generated prose in separate buffers.
@MainActor final class LongVoiceDraft {
    enum Phase {case recording, finishing, editing, review}
    struct Snapshot {
        let text:String
        let raw:String
        let literal:Bool
        let genre:String
        let review:Bool
        let gaps:[Int]
    }
    private(set) var id=UUID()
    private(set) var revision=0
    private(set) var phase:Phase = .recording
    private(set) var raw=""
    private(set) var tail=""
    private(set) var draft=""
    private(set) var literal=false
    private(set) var showingRaw=false
    private(set) var genre="other"
    private var saved=[Snapshot]()
    private var original=""
    private var section=""
    private var sealed=""
    private var guidance=""
    private var issue=""
    private var notice=""
    private var streamNotice=""
    private var heldSegment=""
    private var evidence=VoiceEvidence()
    private var sealedLiteral=false
    private var checkedPreview=""
    private var baseIsDraft=false
    private var initialSource=""
    private var previewSource=""
    private var inFlight=false
    private var pending:DispatchWorkItem?
    private var beat:DispatchWorkItem?
    private var epoch=0
    private var started=ProcessInfo.processInfo.systemUptime
    private var lastRequest:TimeInterval=0
    private var finalParts=[String]()
    private var built=[String]()
    private var fallback=false
    private var audioVerified=true
    private(set) var needsReview=false
    private(set) var referenceMismatch=false
    private var gaps=[Int]()
    private var uncertainPreview=false
    private var clock:TimeInterval { ProcessInfo.processInfo.systemUptime }
    private let assistant:any TextProviding
    private let options=Options.shared
    private let valid:()->Bool
    private let changed:()->Void
    private let forceLiteral:Bool
    private(set) var stopped=false

    init(assistant:any TextProviding,verbatim:Bool,valid:@escaping ()->Bool,changed:@escaping ()->Void){
        self.assistant=assistant
        self.valid=valid
        self.changed=changed
        forceLiteral=verbatim
        literal=verbatim
    }
    var interim:Bool { !showingRaw && !forceLiteral && (draft.isEmpty || uncertainPreview) && phase != .review && (!tail.isEmpty || !raw.isEmpty) }
    var text:String {
        if showingRaw || forceLiteral || interim {return transcript}
        return draft
    }
    var transcript:String { Self.join(initialSource,Self.join(raw,tail)) }
    var isContinuation:Bool {!original.isEmpty}
    var canConfirm:Bool { phase == .review && !text.isEmpty && !stopped && (gaps.isEmpty || !raw.isEmpty || !original.isEmpty) }
    var canUndo:Bool {phase == .review && !saved.isEmpty}
    var status:String {
        let task:String
        switch genre {
        case "prompt":task="提示词"
        case "article":task="稿件"
        case "email":task="邮件"
        case "message":task="消息"
        case "notes":task="笔记"
        default:task="整理"
        }
        let tag=literal ? "逐字" : task
        switch phase {
        case .recording:
            let elapsed=max(0,Int(clock-started))
            let timer=String(format:"%02d:%02d",elapsed/60,elapsed%60)
            if !heldSegment.isEmpty {return timer+" · "+heldSegment}
            if !gaps.isEmpty {return timer+" · 第"+String(gaps.last!)+"段缺失 · 可继续说"}
            if needsReview {return timer+" · 有未校对字幕 · 可继续说"}
            if !streamNotice.isEmpty {return timer+" · "+streamNotice}
            if !issue.isEmpty {return timer+" · "+issue}
            if forceLiteral {return timer+" · 逐字听写中"}
            return timer+" · "+(inFlight ? tag+"更新中…" : draft.isEmpty ? "正在听…" : tag+" · 可继续说")
        case .finishing:return heldSegment.isEmpty ? "已停录 · 等待片段校对…" : "已停录 · "+heldSegment
        case .editing:return "已停录 · 正在统稿"+(finalParts.count>1 ? " \(built.count+1)/\(finalParts.count)" : "…")
        case .review:
            if !audioVerified && !issue.isEmpty {return issue}
            if !gaps.isEmpty {return "缺 "+String(gaps.count)+" 段 · 请对照原文补充"}
            if needsReview {return "含未校对字幕 · 请核对原文"}
            if !notice.isEmpty{return notice}
            if !issue.isEmpty{return issue}
            if text.isEmpty{return "未识别到内容，可继续说"}
            return (showingRaw ? "原始转写" : tag)+" · "+String(text.count)+" 字 · 请确认"
        }
    }

    private static func join(_ a:String,_ b:String)->String {
        guard let l=a.last,let r=b.first else{return a+b}
        let space=l.isASCII && r.isASCII && (l.isLetter || l.isNumber) && (r.isLetter || r.isNumber)
        return a+(space ? " ":"")+b
    }
    private static func clean(_ s:String)->String {
        String(s.unicodeScalars.filter{ $0.value==10 || (!CharacterSet.controlCharacters.contains($0) &&
            ![0x202a,0x202b,0x202c,0x202d,0x202e,0x2066,0x2067,0x2068,0x2069].contains($0.value)) })
    }
    private func publish() {
        guard !stopped else{return}
        revision &+= 1
        changed()
    }
    func runClock(){
        beat?.cancel()
        let ticket=id
        let job=DispatchWorkItem{[weak self] in
            guard let self,!self.stopped,self.id==ticket,self.phase == .recording,self.valid() else{return}
            self.changed()
            self.runClock()
        }
        beat=job
        DispatchQueue.main.asyncAfter(deadline:.now()+1,execute:job)
    }
    private func cancelJobs() {
        epoch &+= 1
        pending?.cancel();pending=nil
        beat?.cancel();beat=nil
        inFlight=false
        assistant.cancel()
    }
    func clear() {
        stopped=true
        cancelJobs()
        saved.removeAll()
        evidence=VoiceEvidence()
        finalParts.removeAll();built.removeAll()
        section="";original="";sealed="";raw="";draft="";tail="";guidance="";previewSource="";initialSource="";checkedPreview=""
    }
    func caption(_ words:String) {
        guard !stopped,phase == .recording || phase == .finishing else{return}
        let next=Self.clean(words)
        guard tail != next else{return}
        tail=next
        schedule()
        publish()
    }
    private func joinSegment(_ a:String,_ b:String)->String {
        guard let l=a.last,let r=b.first,l.isASCII,r.isASCII,l.isLetter,r.isLetter else{return Self.join(a,b)}
        let start=String(a.suffix(65).reversed().prefix{$0.isASCII && $0.isLetter}.reversed())
        let end=String(b.prefix(65).prefix{$0.isASCII && $0.isLetter})
        let term=start+end
        guard term.count<=64,options.keywords.contains(where:{$0==term}) else{return Self.join(a,b)}
        return a+b
    }
    func compare(live:String,verified:String) {
        guard !forceLiteral,!stopped else{return}
        // Only compare observations of the same interval. A live caption
        // may contain a negation or different source missing from the file.
        if !live.isEmpty && !VoiceContext.equivalent(live,verified) {referenceMismatch=true}
        evidence.compare(live:live,checked:verified,keywords:options.keywords)
    }
    func missingSegment(_ number:Int) {
        guard !stopped,phase == .recording || phase == .finishing else{return}
        gaps.append(number)
        needsReview=true
        // Flag a gap without inserting artificial speech into the text. Do not
        // manufacture spoken words or authorize reading another document.
        publish()
    }
    func segment(_ words:String,verified:Bool=true) {
        guard !stopped,phase == .recording || phase == .finishing else{return}
        let words=Self.clean(words)
        if !words.isEmpty {
            if !verified {needsReview=true}
            section=joinSegment(section,words)
            raw=joinSegment(raw,words)
            tail=""
            // When verification conflicts with a draft, display the corrected
            // speech until the next edit. A still-pending later chunk is not
            // evidence of a contradiction at the earlier boundary.
            if !checkedPreview.isEmpty && !checkedPreview.hasPrefix(section) &&
               !Self.extends(section,checkedPreview) {
                checkedPreview=""
                previewSource=""
                draft=""
                literal=forceLiteral
            }
        }
        if phase == .recording {schedule()}
        publish()
    }
    func signal(_ msg:String) {
        if msg.contains("已暂存") {heldSegment=msg}
        if msg.hasSuffix("段已恢复") || msg.contains("无法校对") || msg.contains("无法转写") {
            heldSegment=""
        }
        if msg.hasPrefix("长篇听写") {streamNotice=""}
        if msg.contains("下一段重连") || msg.contains("改用分段校对") {
            streamNotice=msg.contains("下一段重连") ? "字幕中断 · 下段重连" : "实时字幕不可用 · 分段校对"
        } else if msg.contains("失败") || msg.contains("中断") || msg.contains("无法") || msg.contains("麦克风") {issue=msg}
        else if issue.contains("麦克风") {issue=""}
        changed()
    }
    // A missing full stop can be harmless, but a replacement digit or
    // a longer word after the old full stop changes the spoken intent.
    private static func extends(_ next:String,_ sample:String)->Bool {
        if next==sample {return true}
        if next.hasPrefix(sample) {
            if let end=sample.last, let first=next.dropFirst(sample.count).first {
                if end.isNumber && (first.isNumber || first=="." || first=="%") {return false}
                if end.isASCII && end.isLetter && first.isASCII && first.isLetter {return false}
            }
            return true
        }
        let marks=CharacterSet(charactersIn:"。！？!?，, ").union(.whitespacesAndNewlines)
        let a=sample.trimmingCharacters(in:marks)
        return !a.isEmpty && next.trimmingCharacters(in:marks)==a
    }
    private var window:String { Self.join(section,tail) }
    // Coalesce caption packets. The deadline starts at the first change, so
    // uninterrupted speech cannot starve the editor by resetting a debounce.
    private func schedule() {
        guard !forceLiteral,!stopped,phase == .recording,!inFlight,pending==nil,!window.isEmpty else{return}
        let e=epoch
        let job=DispatchWorkItem { [weak self] in
            guard let self,self.epoch==e,!self.stopped else{return}
            self.pending=nil
            self.preview()
        }
        pending=job
        let delay=max(lastRequest==0 ? 0.34:0.12,lastRequest+2.4-clock)
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:job)
    }
    private func preview(){
        guard !forceLiteral,!stopped,phase == .recording,!inFlight,valid() else{return}
        let words=window
        guard words != previewSource,!words.isEmpty else{return}
        // End a preview window only at an audio-verified paragraph boundary.
        // The final pass still receives the entire source across windows.
        if section.count>900 && !draft.isEmpty && !checkedPreview.isEmpty &&
            section.hasPrefix(checkedPreview) {
            sealed=draft
            sealedLiteral=literal
            section=String(section.dropFirst(checkedPreview.count))
            previewSource=""
            checkedPreview=""
            if guidance.isEmpty {guidance=String(raw.prefix(240))}
        }
        let current=window
        guard !current.isEmpty else{return}
        if current.count>1800 && section.count>700 {
            // Keep every verified word visible if a long request stalled.
            // Only the new tail goes to the next model pass.
            let rest=String(section.suffix(700))
            sealed=Self.join(sealed.isEmpty ? original:sealed,String(section.dropLast(rest.count)))
            if guidance.isEmpty {guidance=String(raw.prefix(240))}
            section=rest
            checkedPreview=""
            issue="前段保留原话 · 停录后统稿"
        }
        let sample=String(window.suffix(1800))
        let base=sealed.isEmpty ? String(original.suffix(1200)) : ""
        let frozen=sealed.isEmpty ? String(original.dropLast(base.count)) : sealed
        previewSource=sample
        lastRequest=clock
        let e=epoch
        let payload=VoiceIntent.payload(request:sample,source:base,guidance:guidance.isEmpty ? nil:guidance,locked:sealedLiteral)
        inFlight=true
        publish()
        guard !stopped,epoch==e,valid() else{return}
        assistant.request(.semanticPreview,input:payload,keywords:options.keywords,apiKey:options.key){[weak self] result in
            guard let self,!self.stopped,self.epoch==e,self.phase == .recording else{return}
            self.inFlight=false
            guard self.valid(),!self.stopped,self.epoch==e else{return}
            // A growing transcript can display an earlier, still-valid prefix.
            // A recognition revision that contradicts it cannot.
            let latest=String(self.window.suffix(1800))
            if Self.extends(latest,sample) {
                if case .success(let items)=result,let result=items.first,!result.isEmpty {
                    let mode=self.assistant.semanticMode
                    if mode != .verbatim || sample.contains(result) || (!base.isEmpty && base.contains(result)) {
                        self.uncertainPreview = mode == .review
                        self.literal = mode == .verbatim
                        self.genre=self.assistant.semanticGenre
                        self.checkedPreview=sample
                        let result=Self.clean(result)
                        let includePrior=mode != .semantic && sample.contains(result)
                        self.draft=frozen+Self.join(includePrior ? base : "",result)
                        self.issue=mode == .review ? "意图待确认" : ""
                    }
                } else {self.issue="实时整理暂不可用，保留原话"}
            }
            self.publish()
            if latest != sample {self.schedule()}
        }
    }
    func finishCapture() {
        guard phase == .recording,!stopped else{return}
        cancelJobs()
        phase = .finishing
        showingRaw=false
        publish()
    }
    func keepUncertainCommand() {
        complete(error:"指令不明确，未引用选区或前文，请核对原话")
    }
    func complete(error:String?=nil,source:String="") {
        guard !stopped,phase == .recording || phase == .finishing else{return}
        finishCapture()
        guard valid(),!stopped else{return}
        if let error {
            audioVerified=false
            needsReview=true
            issue=error
            if !tail.isEmpty {raw=Self.join(raw,tail)}
        } else {issue=""}
        tail=""
        if forceLiteral || raw.isEmpty || !audioVerified {
            draft=Self.join(original,raw)
            if !audioVerified && issue.isEmpty {notice="校对不完整 · 请核对已保留原话"}
            phase = .review
            publish()
            return
        }
        // Exact, user-defined boundaries are already sufficient for a
        // literal copy. No third inference can recover omitted ASR words.
        if original.isEmpty,source.isEmpty,let body=TextAssistWire.delimitedQuotation(raw) {
            literal=true
            genre="other"
            draft=Self.clean(body)
            phase = .review
            publish()
            return
        }
        if !source.isEmpty && !needsReview {original=source; baseIsDraft=false}
        finalParts=Self.chunks(raw)
        built=[]
        fallback=false
        phase = .editing
        // A live style guess must never lock the verified interpretation.
        literal=false
        finalizePart()
    }
    static func chunks(_ source:String,limit:Int=12000)->[String] {
        precondition(limit>0)
        var remaining=source[...],parts=[String]()
        while !remaining.isEmpty {
            let prefix=remaining.prefix(limit)
            var end=prefix.endIndex
            if end != remaining.endIndex,
               let cut=prefix.suffix(limit/4).lastIndex(where:{"。？！.!?\n".contains($0)}) {
                end=remaining.index(after:cut)
            }
            parts.append(String(remaining[..<end]));remaining=remaining[end...]
        }
        return parts
    }
    private func finalizePart(){
        guard !stopped,phase == .editing,valid() else{return}
        let i=built.count
        if i==finalParts.count {
            let full=built.joined(separator:literal ? "":"\n\n")
            draft=original.count>16000 ? String(original.dropLast(16000))+full : full
            finalParts.removeAll();built.removeAll()
            phase = .review
            if fallback {notice="部分内容保留原话，请核对"}
            publish()
            return
        }
        let words=finalParts[i]
        let prior=i==0 ? String(original.suffix(16000)):""
        var hint=i==0 ? nil : String(raw.prefix(320))+"\n…\n"+String(raw.suffix(320))
        if !gaps.isEmpty {hint=(hint ?? "")+" 部分音频缺失。只整理确实听到的内容，不能臆测缺失部分，不补写任何未听到的安排。"}
        let suggestions=evidence.guidance(in:words)
        if !suggestions.isEmpty {hint=(hint ?? "")+" "+suggestions}
        let request=VoiceIntent.payload(request:words,source:prior,guidance:hint,locked:literal)
        let e=epoch
        publish()
        guard !stopped,epoch==e,valid() else{return}
        assistant.request(.semanticFinal,input:request,keywords:options.keywords,apiKey:options.key) { [weak self] result in
            guard let self,!self.stopped,self.phase == .editing,self.epoch==e,
                self.built.count==i,self.valid() else{return}
            if case .success(let items)=result,let text=items.first,!text.isEmpty,
               self.assistant.semanticMode != .review,
               self.assistant.semanticMode != .verbatim || words.contains(text) || (!prior.isEmpty && prior.contains(text)) {
                self.genre=self.assistant.semanticGenre
                self.literal=self.assistant.semanticMode == .verbatim
                let old=self.literal && self.baseIsDraft && words.contains(text) ? prior:""
                let chosen=self.literal ? text : self.evidence.reconcile(text,raw:self.raw)
                self.built.append(Self.join(old,Self.clean(chosen)))
            } else {
                self.fallback=true
                self.built.append(Self.join(self.baseIsDraft ? prior:"",words))
            }
            self.finalizePart()
        }
    }
    func toggleRaw(){
        guard !stopped,!transcript.isEmpty else{return}
        showingRaw.toggle()
        publish()
    }
    func resume(){
        guard !stopped,phase == .review else{return}
        heldSegment=""
        cancelJobs()
        let previousTranscript=transcript
        if !text.isEmpty {
            saved.append(Snapshot(text:text,raw:previousTranscript,literal:literal,genre:genre,review:needsReview,gaps:gaps))
            if saved.count>8 {saved.removeFirst()}
        }
        original=text
        baseIsDraft=true
        initialSource=previousTranscript
        evidence=VoiceEvidence()
        draft=original
        checkedPreview=""
        sealedLiteral=false
        id=UUID()
        showingRaw=false
        phase = .recording
        started=clock
        section="";sealed="";raw="";tail="";previewSource="";issue="";notice="";guidance=""
        lastRequest=0
        audioVerified=true
        referenceMismatch=false
        uncertainPreview=false
        streamNotice=""
        runClock()
        publish()
    }
    func undo(){
        guard canUndo,let prior=saved.popLast() else{return}
        draft=prior.text;raw=prior.raw;literal=prior.literal;genre=prior.genre;needsReview=prior.review;gaps=prior.gaps;audioVerified=true
        original="";initialSource="";baseIsDraft=false;issue="";notice="已撤回本轮修改";showingRaw=false
        publish()
    }
    #if OFFLINE_CHECKS
    func flushPreview(){pending?.cancel();pending=nil;preview()}
    #endif
}
