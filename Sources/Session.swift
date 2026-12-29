import AppKit

@MainActor final class Options {
    static let shared = Options()
    #if OFFLINE_CHECKS
    let typos=TypoHistory()
    let corrections=CorrectionModel()
    let lexicon = PersonalLexicon(directory:URL(fileURLWithPath:".build/no-user-lexicon"))
    #else
    let typos: TypoHistory
    let corrections=CorrectionModel(store:CorrectionStore())
    let lexicon = PersonalLexicon()
    private init() {
        typos = TypoHistory(store: CorrectionStore(filename:"slips-v1.json"), corrections: corrections)
    }
    #endif
    // A scheduled learning action must not outlive its original consent.
    // No credential or copy of its value enters a queued closure.
    private(set) var keyboardRevision:UInt64=0
    var key = "" {didSet {keyboardRevision &+= 1}}
    var next = false
    var longVoice = true
    var polishVoice = true
    var realtime = true
    var autoStop = true
    var handsFree = true
    var voiceCommands = true
    var autoPinyin = false {didSet {keyboardRevision &+= 1}}
    var abbreviatedPinyin = false {didSet {keyboardRevision &+= 1}}
    var sharePinyinContext = false {didSet {keyboardRevision &+= 1}}
    private var parsedAliases: [String:String]?
    private var parsedTerms: [String]?
    var custom = "" { didSet { parsedAliases = nil; keyboardRevision &+= 1 } }
    var terms = "Python, Swift, GitHub, ChatGPT, OpenAI, API" {
        didSet { parsedTerms = nil; keyboardRevision &+= 1 }
    }
    var keywords: [String] {
        if let parsedTerms { return parsedTerms }
        let result = terms.split(whereSeparator: { ",，\n".contains($0) })
            .map { $0.trimmingCharacters(in:.whitespaces) }.filter { !$0.isEmpty }.prefix(32).map { $0 }
        parsedTerms = result
        return result
    }
    var aliases: [String:String] {
        if let parsedAliases { return parsedAliases }
        var list = [String:String]()
        for item in custom.split(whereSeparator: { ",，\n".contains($0) }).prefix(100) {
            let a = item.split(separator:"=",maxSplits:1).map{$0.trimmingCharacters(in:.whitespaces)}
            if a.count == 2, !a[0].isEmpty, a[0].count <= 32, a[0].utf8.allSatisfy({(97...122).contains($0)}),
               !a[1].isEmpty, a[1].count <= 80 { list[a[0]] = a[1] }
        }
        parsedAliases = list
        return list
    }
    var online: Bool { !key.isEmpty }
}

// A separate instance belongs to one editor. Never read foreign document contents.
struct ContinuationContext {
    private(set) var tail = ""
    mutating func forget() { tail = "" }
    mutating func append(_ text: String) {
        tail = String((tail + text).suffix(240))
    }
    var eligible: Bool {
        guard let last = tail.last, "。！？.!?".contains(last), tail.count >= 5 else { return false }
        return !tail.contains("@") && !tail.contains("://") &&
          tail.range(of:#"(?i)(sk-|token|password|密码|验证码|私钥|密钥|[0-9]{6,}|[a-z0-9_+/]{28,})"#,options:.regularExpression) == nil
    }
    // A conservative fallback for familiar speech acts. Only the final clause
    // matters. Never make up a date, a completed task or a promise.
    var localSuggestion:String? {
        guard eligible,let end=tail.last,"。！.!".contains(end),
              let last=tail.split(whereSeparator:{"。！？.!?".contains($0)}).last else{return nil}
        let clause=String(last).trimmingCharacters(in:.whitespaces)
        guard (4...48).contains(clause.count),
              clause.range(of:"不|没|别|取消|假如|如果|可能|也许|据说|听说|他说|她说|怎么|什么|是否|吗|哪|几[点时]",options:.regularExpression)==nil else{return nil}
        func matches(_ pattern:String)->Bool {clause.range(of:pattern,options:.regularExpression) != nil}
        if matches(#"^(我|咱).{0,8}((已|已经|刚)?(到家|到站|落地|抵达|到达|回到|到了?(公司|学校|酒店|宿舍|机场|车站)).{0,6}了|到了)$"#) {
            return "先给你报个平安。"
        }
        if matches(#"(我们|咱们|大家|一起).{0,12}(出发|去|坐车|前往|过去|出游|出门)"#) && !matches(#"了|过了|已经|昨天|刚才"#) {
            return "几点出发比较合适？"
        }
        if matches(#"(附件|文档|文件|材料|报告|初稿|方案|稿子|链接).{0,10}(发|传|附|分享).{0,8}了$"#) {
            return "麻烦确认一下能否打开。"
        }
        if matches(#"(实验|测试|测量|计算|拟合).{0,8}(结果|数据).{0,8}(偏差|差异|差距|波动|异常|出入)"#) {
            return "需要再核对一下输入条件吗？"
        }
        if matches(#"(会议|开会|见面|电话|面试|讨论|约).{0,12}(安排在|约在|定在|改到|点钟|上午|下午|晚上)"#) {
            return "这个时间你方便吗？"
        }
        if matches(#"我.{0,6}(要|需要|得|打算|计划|准备).{0,12}(工作|加班|值班|开会|出差|搬家|上课|出门|去|复习|考试|培训|上班)"#) {
            return "时间上会有冲突吗？"
        }
        return nil
    }
}

@MainActor final class Session {
    private static let engine = PinyinEngine()
    let buffer = Composition(engine:Session.engine,lexicon:Options.shared.lexicon)
    let speech = SpeechSession()
    private var assist: any TextProviding
    private var tutor: (any TextProviding)?
    private var teaching: (id:UInt64,raw:String,local:String,model:CorrectionModel,revision:Int,handoff:UInt64?,history:String,abbreviated:Bool,configuration:UInt64)?
    private var lessonID:UInt64=0
    private let canStartTutor:Bool
    private var teacherAnswer:String?
    private func stopLesson() {
        lessonID &+= 1
        teaching=nil
        tutor?.cancel()
    }
    // canAccept may re-enter the input method. Recheck consent, epoch
    // and personal vocabulary after it returns, on the same main queue.
    private func acceptsLesson(_ id:UInt64,_ config:UInt64,_ model:CorrectionModel,
                               _ rev:Int,_ raw:String)->Bool {
        guard lessonID==id,preferences.keyboardRevision==config,model.enabled,
              model.revision==rev,allowNetwork,buffer.allowLearning,canAccept(),
              lessonID==id,preferences.keyboardRevision==config,preferences.online,
              preferences.autoPinyin,allowNetwork,buffer.allowLearning,
              buffer.corrections === model,model.enabled,model.revision==rev,
              buffer.aliases.isEmpty || !buffer.aliases.keys.contains(where:raw.contains),
              preferences.lexicon.preferred(for:raw)==nil,
              preferences.lexicon.prefix(for:raw)==nil else{return false}
        return true
    }
    private func finishLesson(_ id:UInt64,_ result:Result<[String],Error>) {
        guard let t=teaching,t.id==id else{return}
        teaching=nil
        guard case .success(let answers)=result,let answer=answers.first,
              acceptsLesson(id,t.configuration,t.model,t.revision,t.raw) else{return}
        if t.abbreviated {
            if preferences.abbreviatedPinyin {
                t.model.observeAbbreviated(raw:t.raw,local:t.local,corrected:answer,preceding:t.history)
            }
            return
        }
        t.model.observe(raw:t.raw,local:t.local,corrected:answer,preceding:t.history)
    }
    private let lead:(any TextProviding)?
    private var generation = 0
    private let preferences = Options.shared
    private var context = ContinuationContext()
    private var dictation = DictationDraft()
    private var document:LongVoiceDraft?
    private(set) var confirmingLongVoice=false
    private var writingLongVoice=false
    // Only an independent long dictation owns its capture beyond the IMK
    // client's lifetime. Preview, pinyin and quick dictation stay editor-bound.
    var keepsLongVoice=false
    private(set) var longVoiceAway=false
    private var detachedDuringCapture=false
    var beginIndependentVoice:(()->Void)?
    var commitLongVoice:((String)->Bool)?
    var onVerifiedVoiceCommit:((String)->Void)?
    func setLongVoiceAway(_ value:Bool) {
        guard keepsLongVoice,let draft=document else{return}
        longVoiceAway=value
        // A request spoken outside the original field cannot authorize reading
        // its selection even if focus returns before transcription finishes.
        if value && (draft.phase == .recording || draft.phase == .finishing) {
            detachedDuringCapture=true
        }
    }
    var deferFirstVoice:()->Bool = {false}
    var canStartLongVoice:()->Bool = {true}
    var canCommitLongVoice:()->Bool = {true}
    var longVoiceID:UUID? {document?.id}
    var longVoiceRevision:Int {document?.revision ?? 0}
    var longVoiceVisible:Bool {document != nil}
    var longVoiceText:String {document?.text ?? ""}
    var longVoiceRaw:String {document?.transcript ?? ""}
    var longVoiceTail:String {String((document?.tail ?? "").suffix(128))}
    var longVoiceInterim:Bool {document?.interim==true}
    var longVoiceLiteral:Bool {document?.literal==true}
    var longVoiceStatus:String {
        guard let draft=document else{return ""}
        if longVoiceAway {
            if draft.phase == .review {
                let instruction=draft.canConfirm ? "切回原输入框确认" : "切回原输入框继续"
                return draft.needsReview || !draft.canConfirm ? draft.status+" · "+instruction : instruction
            }
            return draft.status+" · 已切离原输入框"
        }
        if draft.canConfirm && !canCommitLongVoice() {return "无法核对原输入位置，不能写入"}
        return draft.status
    }
    var longVoiceShowingRaw:Bool {document?.showingRaw==true}
    var longVoiceRecording:Bool {document?.phase == .recording && (speech.isStarting || speech.isRecording)}
    var longVoiceReview:Bool {document?.phase == .review}
    private var atLongVoiceOrigin:Bool {
        guard !longVoiceAway,let draft=document else{return false}
        // An IMK query can re-enter and switch clients before returning.
        if keepsLongVoice && !canAccept() {return false}
        guard !longVoiceAway,document === draft,canCommitLongVoice() else{return false}
        return !longVoiceAway && document === draft
    }
    var longVoiceCanResume:Bool {
        longVoiceReview && !speech.isBusy && (!keepsLongVoice || atLongVoiceOrigin)
    }
    var longVoiceCanUndo:Bool {document?.canUndo==true}
    var longVoiceCanConfirm:Bool {
        guard let draft=document,draft.canConfirm,!speech.isBusy,!speech.canRetry,
              (!keepsLongVoice || commitLongVoice != nil),atLongVoiceOrigin else{return false}
        return draft.canConfirm
    }
    #if OFFLINE_CHECKS
    func flushLongPreview(){document?.flushPreview()}
    #endif
    // This bounded history never leaves the active editor unless a verified
    // command refers to it. Live partials never trigger editing or selection reads.
    private var recent = VoiceContext()
    func inheritVoiceContext(from origin:Session) {
        guard document==nil,keepsLongVoice,origin.allowNetwork,preferences.online,preferences.voiceCommands else{return}
        recent=origin.recent
    }
    func rememberVoiceCommit(_ text:String) {
        guard allowNetwork,preferences.online,preferences.voiceCommands else{return}
        recent.commit(text,spoken:true)
        buffer.clearContext()
        context.forget()
    }
    private(set) var liveCaption = ""
    var selectedText: () -> String? = { nil }
    private final class QuickPass {
        let source:String
        let kind:TextAssist.TaskKind
        var verified = false
        var verifiedForHistory = false
        var ready = false
        var intent = FinishIntent.review
        var writing = VoiceIntent.review
        var result:Result<[String],Error>?
        init(_ text:String, kind:TextAssist.TaskKind) { source = text; self.kind = kind }
    }
    private enum FinishIntent { case review, automatic, spoken }
    private var pending:QuickPass?
    private var endpointJob:DispatchWorkItem?
    private var captionEpoch=0
    private var lastProbe:TimeInterval?
    private var previewCaption=""
    private var lastTurn:SpeechTurnState = .uncertain
    private var liveFinal = ""
    // Display clears and truncation must not erase an observed negation.
    // This is veto evidence only, never a recoverable draft or an instruction.
    private var lastPartial = ""
    private var rescue = ""
    private var commandChoice:(instruction:String, ordinary:String)?
    var hasCommandChoice:Bool { commandChoice != nil }
    private func keepUnverified(_ problem:String) {
        let line = liveFinal
        let retryEvidence = speech.canRetry ? lastPartial : ""
        invalidate()
        lastPartial = retryEvidence
        guard readyForVoice, !line.isEmpty, line.count <= 8192 else { message(problem); return }
        rescue = line
        message("⌃R 取回未校对稿　" + problem)
    }
    // An unverified transcript is never executed as an instruction. Explicit
    // recovery remains local and reversible, even after verification failure.
    private func recoverTranscript() {
        guard !rescue.isEmpty, readyForVoice else { return }
        let original = buffer.voice ? buffer.marked + " " : ""
        guard original.count + rescue.count <= 8192 else { message("草稿过长，请先重试整段校对"); return }
        let recovered = original + rescue
        speech.cancel()
        invalidate()
        dictation.transform(recovered,source:recovered,label:"未校对稿")
        showDraft("未校对，请确认原文")
    }
    var voiceLabels: [String] {
        let choices = buffer.page
        if choices.count == 1 { return [dictation.current?.label ?? "确认听写"] }
        return choices.map { value in
            if value == buffer.raw { return "原稿" }
            if let d = dictation.current, value == d.text { return d.label ?? "改口稿" }
            return "整理稿"
        }
    }
    private var timer: DispatchWorkItem?
    private(set) var hint = ""
    private(set) var hintIsModel = false
    // The production adapter requires a revalidated, collapsed insertion
    // point. In particular, a missing anchor is not a recovered session.
    var canContinueText:()->Bool = {true}
    private(set) var note = ""
    private(set) var english = false
    var onPick: ((Int) -> Void)?
    var onTool: ((CandidateTool) -> Void)?
    var onActivity: (() -> Void)?
    var thinking:Bool { assist.isBusy || lead?.isBusy == true }
    // Only an editor that can revalidate a collapsed insertion point opts in.
    var canInsertSpeech: () -> Bool = { false }
    var onCommit: (String) -> Void = { _ in }
    var onUpdate: () -> Void = {}
    var allowNetwork = true {
        didSet {
            buffer.allowLearning = allowNetwork
            if !allowNetwork {
                hint="";hintIsModel=false
                if document != nil {reset()}
                if oldValue {cancelLead();stopLesson();recentPinyin=RecentPinyin()}
                recent = VoiceContext(); context.forget(); buffer.clearContext()
            }
        }
    }
    var canAccept: () -> Bool = { true }
    var line: String {
        if !liveCaption.isEmpty {
            let prefix:String
            if speech.awaitingVerification {prefix="已停录 · 校对中  "}
            else if !speech.automaticStopEnabled {prefix="手动停录  "}
            else if lastTurn == .continuing {prefix="等你继续  "}
            else if lastTurn == .complete {prefix="等待停顿  "}
            else {prefix="听写  "}
            return prefix + (liveCaption.count > 30 ? "…" : "") + String(liveCaption.suffix(30))
        }
        if !note.isEmpty { return note }
        if !hint.isEmpty { return "下一句    Tab 采纳　Esc 忽略" }
        if buffer.voice { return "空格确认　回车保留原稿　⌃J 深度整理" }
        if !buffer.isEmpty { return "↓ 展开　↑↓ 换页　←→ 选词　空格确认" }
        return english ? "英文直输　⌃/ 切换" : "拼音输入　⌃/ 中英切换　⌃J 听写"
    }
    var visible: Bool { longVoiceVisible || !liveCaption.isEmpty || !buffer.isEmpty || !note.isEmpty || !hint.isEmpty }
    init(assistant:(any TextProviding)? = nil, forecaster:(any TextProviding)? = nil,
         tutor:(any TextProviding)? = nil, corrections:CorrectionModel? = nil) {
        canStartTutor = assistant == nil || tutor != nil
        self.tutor=tutor
        buffer.typoHistory=Options.shared.typos
        buffer.corrections=corrections ?? Options.shared.corrections
        lead = forecaster ?? (assistant == nil ? TextAssist() : nil)
        assist = assistant ?? TextAssist()
        buffer.aliases = preferences.aliases
        speech.canContinueVoice = { [weak self] in self?.readyForVoice ?? false }
        speech.onTargetLost = { [weak self] in self?.reset() }
        speech.onTranscriptionPair = { [weak self] live,checked in
            self?.document?.compare(live:live,verified:checked)
        }
        speech.onMissingSegment = { [weak self] number in
            guard let self,self.readyForVoice else{return}
            self.document?.missingSegment(number)
        }
        speech.onUnverifiedSegment = { [weak self] words in
            guard let self,self.readyForVoice else{return}
            self.document?.segment(words,verified:false)
        }
        speech.onSegment = { [weak self] words in
            guard let self,self.readyForVoice else{return}
            self.document?.segment(words)
        }
        speech.onStatus = { [weak self] msg in
            guard let self else{return}
            if let draft=self.document {
                if self.speech.awaitingVerification {draft.finishCapture()}
                draft.signal(msg)
            } else {self.message(msg)}
        }
        speech.onFailure = { [weak self] msg in
            if let draft=self?.document {draft.complete(error:msg)}
            else {self?.keepUnverified(msg)}
        }
        speech.onPartial = { [weak self] text in
            guard let self, self.readyForVoice else { return }
            if let draft=self.document {draft.caption(text);return}
            if !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                self.lastPartial = Self.safeLine(String(text.prefix(8192)))
            }
            self.liveCaption = Self.safeLine(String(text.suffix(180)))
            self.considerPause(text)
            self.onUpdate()
        }
        speech.onStreamFinal = { [weak self] text in if self?.document==nil {self?.prepareQuickPass(text)} }
        speech.onResult = { [weak self] text in
            guard let self else { return }
            guard self.readyForVoice else { self.reset(); return }
            if let draft=self.document {
                if !text.isEmpty {draft.segment(text)}
                self.completeDocument(draft)
            } else {self.receiveSpeech(text)}
        }
    }
    private static let lineSeparators = CharacterSet.controlCharacters.union(.newlines)
    // Do not send control characters or embedded Return to an arbitrary client.
    static func safeLine(_ s: String) -> String {
        if s.utf8.allSatisfy({ (32...126).contains($0) }) || s.rangeOfCharacter(from:lineSeparators) == nil { return s }
        return s.components(separatedBy:lineSeparators).filter { !$0.isEmpty }.joined(separator:" ")
    }
    func message(_ s:String) { note = s; onUpdate() }
    private func invalidate(advancing:Bool=false) {
        leadTimer?.cancel();leadTimer=nil
        if abbreviatedActive {
            abbreviatedActive=false
            activeSpelling=""
            conversionEpoch &+= 1
            assist.cancel()
        }
        if !advancing {cancelLead();lastLetter=0}
        currentLocal=[]
        teacherAnswer=nil
        endorsed=nil
        pinyinSource = .local
        fullReplyReceived=false
        generation &+= 1
        timer?.cancel()
        timer = nil
        if endpointJob != nil || lastProbe != nil || !previewCaption.isEmpty {
            cancelPauseCheck()
            lastProbe=nil
        }
        pending = nil
        liveFinal = ""
        lastPartial = ""
        rescue = ""
        commandChoice = nil
        liveCaption = ""
        if !advancing || activeSpelling.isEmpty { assist.cancel() }
        hint = "";hintIsModel=false
        note = ""
    }
    func reset(forget:Bool = true) {
        document?.clear()
        document=nil
        confirmingLongVoice=false
        longVoiceAway=false
        detachedDuringCapture=false
        stopLesson()
        invalidate()
        speech.cancel()
        dictation = DictationDraft()
        buffer.cancel()
        if forget { buffer.clearContext(); context.forget(); recent = VoiceContext(); recentPinyin=RecentPinyin() }
        onUpdate()
    }
    func stop() {
        reset()
        buffer.resetLearning()
    }
    func configure() {
        reset()
        buffer.aliases = preferences.aliases
        buffer.resetLearning()
    }
    private func showDraft(_ status:String) {
        guard let draft = dictation.current else { buffer.cancel(); message(status); return }
        buffer.setTranscript(draft.verbatim)
        let edited = draft.polished.map { [$0] } ?? []
        let options = draft.review ? [draft.text] + edited : edited + [draft.text]
        let transformed = draft.label != nil && draft.label != "未校对稿"
        buffer.addSuggestions(options,fromGPT:transformed ? options : edited)
        message(status)
    }
    #if VOICE_TRIAL
    func trialRestorePoint() -> () -> Void {
        let snapshot = dictation
        return { [weak self] in
            self?.reset()
            self?.dictation = snapshot
            self?.showDraft("")
        }
    }
    #endif
    private var readyForVoice: Bool {
        allowNetwork && preferences.online && (buffer.isEmpty || buffer.voice) &&
            ((keepsLongVoice && document != nil) || canAccept())
    }
    private func cancelPauseCheck() {
        endpointJob?.cancel()
        endpointJob=nil
        captionEpoch &+= 1
        previewCaption=""
        lastTurn = .uncertain
    }

    // Decide while the microphone is still open. Only the current utterance
    // is eligible. No editor text, earlier draft or live command is executed.
    private func considerPause(_ caption:String) {
        guard speech.automaticStopEnabled, preferences.realtime, preferences.polishVoice,
              speech.isRecording, !speech.atLimit, caption != previewCaption else {return}
        if !previewCaption.isEmpty, abs(previewCaption.utf8.count-caption.utf8.count)<=3,
           VoiceContext.equivalent(previewCaption,caption) {return}
        cancelPauseCheck()
        if pending != nil {
            pending=nil
            assist.cancel()
        }
        speech.setEndpointHint(.unknown)
        guard !caption.isEmpty, caption.utf8.count<=32768, caption.count<=8192 else { return }
        previewCaption=caption
        let epoch=captionEpoch
        let job=DispatchWorkItem { [weak self] in
            guard let self,self.captionEpoch==epoch,self.speech.isRecording,
                  !self.speech.atLimit,self.speech.automaticStopEnabled,
                  self.preferences.realtime,self.preferences.polishVoice,
                  self.readyForVoice,self.captionEpoch==epoch,!self.assist.isBusy else {return}
            self.endpointJob=nil
            self.prepareQuickPass(self.previewCaption,duringCapture:true)
        }
        endpointJob=job
        let end=caption.last.map { "。！？!?".contains($0) } ?? false
        let since = ProcessInfo.processInfo.systemUptime - (lastProbe ?? -10)
        let delay=max(end ? 0.28 : 0.52,1.8-since)
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:job)
    }

    private func quickInput(_ draft:DictationDraft.Revision) -> (kind:TextAssist.TaskKind, input:String) {
        guard preferences.voiceCommands else { return (.literalDictation, draft.text) }
        if let split = draft.continuation {
            return (.quickDraft, VoiceIntent.payload(request:split.request,source:split.source))
        }
        return (.quickDictation,draft.text)
    }

    private func prepareQuickPass(_ text:String, duringCapture:Bool = false) {
        guard readyForVoice, preferences.realtime else { return }
        let line = Self.safeLine(text).trimmingCharacters(in:.whitespaces)
        guard !line.isEmpty else { return }
        if !duringCapture {
            cancelPauseCheck()
            liveFinal = line
            liveCaption = String(line.suffix(180))
        }
        defer { onUpdate() }
        // No command may read a document or modify the draft on this path.
        // Tiny utterances are often undo/redo commands or homophones. Do not
        // send the prior draft based on such a provisional result.
        guard !SpokenConfirmation.mightBeCommand(line), preferences.polishVoice, pending == nil, line.filter({ $0.isLetter || $0.isNumber }).count > 3,
              SummaryCommand.parse(line) == nil, !SummaryCommand.translatesToEnglish(line) else { return }
        var preview = duringCapture ? DictationDraft() : dictation
        let action = preview.apply(line, selected:!duringCapture && buffer.voice ? buffer.marked : "")
        guard action.polish, let draft = preview.current else { return }
        let source = draft.text
        let job = quickInput(draft)
        if duringCapture {
            lastProbe=ProcessInfo.processInfo.systemUptime
            speech.setEndpointHint(.waiting)
        }
        else { liveCaption = String(source.suffix(180)) }
        let pass = QuickPass(source,kind:job.kind)
        pending = pass
        assist.request(job.kind, input:job.input, keywords:preferences.keywords, apiKey:preferences.key) {
            [weak self, weak pass] result in
            guard let self, let pass, self.pending === pass, self.readyForVoice else { return }
            if duringCapture && self.speech.isRecording && !self.speech.atLimit {
                if case .failure = result {
                    self.pending=nil
                    self.speech.setEndpointHint(.unknown)
                    self.onActivity?()
                    return
                }
                self.lastTurn=self.assist.turnState
                switch self.lastTurn {
                case .complete: self.speech.setEndpointHint(.finished)
                case .continuing: self.speech.setEndpointHint(.continuing)
                case .uncertain: self.speech.setEndpointHint(.unknown)
                }
                self.onUpdate()
            }
            pass.ready = self.assist.readyToInsert
            pass.writing = self.assist.voiceIntent
            pass.result = result
            if pass.verified { self.completeQuickPass(pass) }
        }
    }
    private func completeQuickPass(_ pass:QuickPass) {
        guard let result = pass.result, pass === pending, pass.verified else { return }
        pending = nil
        applyPolish(result, intent:pass.intent, ready:pass.ready, writing:pass.writing,
                    verifiedForHistory:pass.verifiedForHistory)
    }
    private func applyPolish(_ result:Result<[String],Error>, intent:FinishIntent = .review,
                             ready:Bool = false, writing:VoiceIntent = .dictate, verifiedForHistory:Bool = false) {
        switch result {
        case .failure(let e): message(e.localizedDescription)
        case .success(let items):
            guard let first = items.first else { message("保留原稿"); return }
            if writing != .dictate {
                guard preferences.voiceCommands, let draft = dictation.current else {
                    showDraft("请核对原稿"); return
                }
                switch writing {
                case .compose: showWriting(first,label:"代写")
                case .previous, .deep:
                    let request = draft.continuation?.request ?? draft.text
                    var source = draft.continuation?.source ?? ""
                    if writing == .previous && source.isEmpty {
                        guard verifiedForHistory, draft.verbatim == request,
                              let explicit = recent.lastForWriting(request) else {
                            showDraft("请明确要改写的上一句话，或直接说出原文"); return
                        }
                        source = explicit
                    }
                    writeWithAstra(request:request, source:source)
                case .review, .dictate: showDraft("请核对原稿")
                }
                return
            }
            dictation.polish(Self.safeLine(first))
            showDraft(dictation.current?.review == true || dictation.current?.label == "改写" ? "请核对改动" : "")
            if intent == .spoken || (intent == .automatic && ready) { confirmSpeech() }
        }
    }
    private func showWriting(_ result:String, label:String) {
        let candidate = Self.safeLine(result).trimmingCharacters(in:.whitespaces)
        guard !candidate.isEmpty, candidate.count <= 8192 else { showDraft("请核对原稿"); return }
        dictation.write(candidate,label:label)
        showDraft(label + (preferences.handsFree ? "　说“确认输入”或按空格采纳" : "　空格采纳") + "　可说“撤销”")
    }

    // Esc, focus changes, a different selection and starting another turn all
    // invalidate this request. Never use the model's candidate as a new command.
    private func writeWithAstra(request:String,source:String) {
        guard readyForVoice, preferences.voiceCommands, preferences.polishVoice else { return }
        let id = generation
        let raw = buffer.raw
        message("Astra 正在撰写…")
        assist.request(.writing,input:VoiceIntent.payload(request:request,source:source),
                       keywords:preferences.keywords,apiKey:preferences.key) { [weak self] result in
            guard let self, self.generation == id, self.readyForVoice, self.buffer.voice, self.buffer.raw == raw,
                  self.preferences.voiceCommands, self.preferences.polishVoice else { return }
            switch result {
            case .success(let items): self.showWriting(items.first ?? "",label:source.isEmpty ? "代写" : "改写")
            case .failure(let error): self.message(error.localizedDescription)
            }
        }
    }
    // A verified instruction or a positive structured decision may confirm
    // only the same safe draft in the same editor. Never synthesize a key.
    private func confirmSpeech(explicit:Bool = false) {
        guard preferences.handsFree, readyForVoice, let draft=dictation.current,
              !speech.isBusy, !speech.canRetry, !hasCommandChoice,
              !draft.requiresConfirmation || (explicit && !draft.review && (draft.label == "改写" || draft.label == "代写")),
              buffer.voice, buffer.selected==0, buffer.pageNumber==0,
              buffer.marked == draft.active, !draft.active.isEmpty,
              canInsertSpeech(), let pick=onPick else { return }
        pick(0)
    }
    private func receiveSpeech(_ text:String) {
        cancelPauseCheck()
        var line = Self.safeLine(text).trimmingCharacters(in:.whitespacesAndNewlines)
        // Verification can beat the final streaming event. A partial can
        // veto disclosure, but cannot itself grant access to the editor.
        let streamed = liveFinal
        let observation = streamed.isEmpty ? lastPartial : streamed
        lastPartial = ""
        liveCaption = ""
        guard !line.isEmpty else { invalidate(); message("没有识别到内容"); return }
        liveFinal = ""
        var intent:FinishIntent = preferences.handsFree ? .automatic : .review
        if preferences.handsFree {
            let liveCommand = SpokenConfirmation.split(observation)
            if let clean=SpokenConfirmation.split(line) {
                let aligned = observation.isEmpty || liveCommand.map {VoiceContext.equivalent($0,clean)} == true
                intent = aligned ? .spoken : .review
                if clean.isEmpty {
                    invalidate()
                    guard aligned else {message("确认指令不一致，请手动核对");return}
                    message(buffer.voice ? "请核对口述稿" : "还没有待确认的口述稿")
                    confirmSpeech(explicit:true)
                    return
                }
                if aligned {line=clean}
            } else if SpokenConfirmation.mightBeCommand(line) || SpokenConfirmation.mightBeCommand(observation) {
                intent = .review
            }
            if !observation.isEmpty && DictationDraft.needsReview(liveCommand ?? observation,line) {
                intent = .review
            }
        }
        if preferences.voiceCommands {
            let summary = SummaryCommand.parse(line)
            let command = summary != nil || SummaryCommand.translatesToEnglish(line)
            let observed = command ? observation : streamed
            if !observed.isEmpty, observed != line,
               let choice = VoiceContext.disagreement(live:observed, verified:line) {
                invalidate()
                commandChoice = (choice.instruction, line)
                message("⌃G " + choice.title + "　↵ 按原话　Esc 取消")
                return
            }
            if command {
                invalidate()
                transform(line,summary:summary)
                return
            }
        }
        ordinarySpeech(line,intent:intent,verifiedForHistory:observation.isEmpty || VoiceContext.equivalent(observation,line))
    }
    func confirmCommand() {
        guard let choice = commandChoice, readyForVoice, preferences.voiceCommands else { return }
        invalidate()
        transform(choice.instruction,summary:SummaryCommand.parse(choice.instruction))
    }
    private func ordinarySpeech(_ line:String, intent:FinishIntent, verifiedForHistory:Bool) {
        let action = dictation.apply(line, selected:buffer.voice ? buffer.marked : "")
        if intent == .review && action.polish {dictation.requireConfirmation()}
        let quick = action.polish && preferences.polishVoice && dictation.current != nil
        if quick, let pass = pending, let draft = dictation.current, pass.kind == quickInput(draft).kind,
           VoiceContext.equivalent(pass.source,draft.text) {
            pass.verified = true
            pass.verifiedForHistory = verifiedForHistory
            pass.intent = intent
            showDraft("Terra 正在快速整理…")
            completeQuickPass(pass)
        } else {
            invalidate()
            showDraft(action.note)
            if quick { requestHelp(quick:true,intent:intent,verifiedForHistory:verifiedForHistory) }
            else if intent == .spoken && action.polish {confirmSpeech()}
        }
    }
    private func transform(_ line:String, summary:SummaryCommand?) {
        guard summary?.length != 0 else { message("总结字数请指定 1 至 1000 字"); return }
        let source:String
        if SummaryCommand.wantsSelection(line) {
            guard let selection = selectedText(), !selection.isEmpty, selection.utf16.count <= 8192 else {
                message("请先选中可读取的文字，最多 8192 个 UTF-16 单元"); return
            }
            source = Self.safeLine(selection).trimmingCharacters(in:.whitespaces)
        } else {
            let draft = buffer.voice ? buffer.marked : ""
            source = recent.source(for:line,draft:draft,summary:summary != nil)
        }
        guard !source.isEmpty else { message("本次输入还没有可用内容，请先口述或明确指定选中文字"); return }
        guard source.count <= (summary == nil ? 10_000 : 16_000) else { message("内容过长，请分段处理"); return }
        runTransform(source:source, summary:summary, retry:false)
    }
    private func runTransform(source:String, summary:SummaryCommand?, retry:Bool) {
        guard readyForVoice, preferences.voiceCommands else { return }
        let id = generation
        let input = summary?.payload(source:source,retry:retry) ?? source
        message(summary == nil ? "Terra 正在翻译…" : retry ? "Astra 正在核对字数…" : "Astra 正在总结…")
        assist.request(summary == nil ? .translateEnglish : .summary, input:input,
                       keywords:preferences.keywords, apiKey:preferences.key) { [weak self] result in
            guard let self, self.generation == id, self.readyForVoice, self.preferences.voiceCommands else { return }
            switch result {
            case .failure(let e): self.message(e.localizedDescription)
            case .success(let values):
                let text = Self.safeLine(values.first ?? "").trimmingCharacters(in:.whitespaces)
                guard !text.isEmpty else { self.message("没有可用结果，已保留原稿"); return }
                if let summary, !retry, !summary.inRange(text) {
                    self.runTransform(source:source, summary:summary, retry:true)
                    return
                }
                self.dictation.transform(text,source:source,label:summary == nil ? "英文译文" : "总结")
                if let summary {
                    let warning = summary.inRange(text) ? "" : "，未达到要求"
                    self.showDraft("总结 \(SummaryCommand.count(text)) 字\(warning)　空格确认")
                } else { self.showDraft("英文译文　空格确认　⌃Z 撤销") }
            }
        }
    }
    private func rewind(_ redo:Bool) {
        speech.cancel()
        invalidate()
        let result = redo ? dictation.redo() : dictation.undo()
        showDraft(result)
    }
    private func completeDocument(_ draft:LongVoiceDraft) {
        // Only verified, explicit requests may refer to earlier work. Live
        // captions never authorize reading any editor text.
        var source=""
        if preferences.voiceCommands && preferences.polishVoice && !draft.isContinuation && !draft.needsReview &&
            (!keepsLongVoice || (atLongVoiceOrigin && !detachedDuringCapture)) {
            let words=draft.raw
            let summary=SummaryCommand.parse(words)
            if words.count<=512 && (summary != nil || SummaryCommand.translatesToEnglish(words)) {
                if draft.referenceMismatch || summary?.length == 0 {
                    draft.keepUncertainCommand()
                    return
                }
                if SummaryCommand.wantsSelection(words) {
                    if let value=selectedText(),value.utf16.count<=8192 {source=Self.safeLine(value)}
                } else {source=recent.source(for:words,draft:"",summary:summary != nil)}
            } else if words.count<=180, let earlier=recent.lastForWriting(words),
                      words.range(of:#"(?i)^(?:(?:请你?|麻烦你?|劳驾)?(?:帮我|替我|给我)?(?:把|将)?(?:刚才|刚刚|上一|前面|之前|方才|上面|前一|以上|上述|上文|前文)(?:我|说的|说过的|讲的|写的|输入的|发的|的|那|这|一|个|句|段|条|稿|内容|话|文字|消息|邮件|草稿){0,10}(?:改写|重写|润色|扩写|精简|缩短|整理成|改成|改为|写成)|(?:请你?|麻烦你?)?(?:帮我|替我|给我)?(?:改写|重写|润色|扩写|精简|缩短|整理)(?:一下)?(?:刚才|刚刚|上一|前面|之前|方才|上面|前一|以上|上述|上文|前文)|(?:please )?(?:rewrite|revise|polish|shorten|edit) (?:the |my )?(?:previous |last |what I just ))"#, options:.regularExpression) != nil,
                      words.range(of:#"不|别|[？?]|吗|怎么|为什么|说了|他想|提到|要求我|能否|是否|\bnot\b"#, options:[.regularExpression,.caseInsensitive]) == nil {
                // A casual reference to a previous paragraph alone is not consent.
                if draft.referenceMismatch {draft.keepUncertainCommand();return}
                source=earlier
            }
        }
        guard document === draft else{return}
        guard readyForVoice else{reset();return}
        if keepsLongVoice && !source.isEmpty && (!atLongVoiceOrigin || detachedDuringCapture) {source=""}
        guard document === draft else{return}
        draft.complete(source:source)
    }
    private func recordDocument(){
        #if OFFLINE_CHECKS
        speech.simulateRecording(autoStop:false,live:preferences.realtime,longForm:true)
        #else
        speech.start(apiKey:preferences.key,keywords:preferences.keywords,live:preferences.realtime,
                     autoStop:false,longForm:true)
        #endif
        onUpdate()
    }
    func longVoiceAction(_ action:LongVoiceAction) {
        guard let draft=document else{return}
        guard action != .cancel,readyForVoice else{reset();return}
        switch action {
        case .stop:
            guard draft.phase == .recording else{return}
            if speech.isStarting {
                speech.cancel()
                if draft.isContinuation {
                    // The prior review is already in the undo stack. No
                    // new samples exist to verify or send to the editor.
                    draft.complete(error:"已取消本轮录音")
                    if document === draft {draft.undo()}
                } else {reset(forget:false)}
                return
            }
            guard speech.isRecording else{return}
            draft.finishCapture()
            speech.finish()
        case .cancel:reset()
        case .confirm:
            guard longVoiceCanConfirm,let pick=onPick,!confirmingLongVoice else{return}
            confirmingLongVoice=true
            defer {confirmingLongVoice=false}
            pick(0)
        case .toggleRaw:draft.toggleRaw()
        case .resume:
            guard longVoiceCanResume,document === draft,!longVoiceAway else{return}
            draft.resume()
            recordDocument()
        case .undo:draft.undo()
        }
    }
    private func insertLongVoice(){
        guard !writingLongVoice,let draft=document else{return}
        writingLongVoice=true
        defer {writingLongVoice=false}
        let revision=draft.revision
        guard longVoiceCanConfirm,readyForVoice,document === draft,draft.revision==revision else{return}
        let text=draft.text
        guard !text.isEmpty else{return}
        let remember=preferences.voiceCommands && !draft.needsReview
        let write=commitLongVoice
        if let write {
            // Target validation and IMK insertion form one editor operation.
            // A lost target leaves the original review available to the user.
            guard write(text),document === draft else{return}
        }
        document=nil
        longVoiceAway=false
        detachedDuringCapture=false
        draft.clear()
        invalidate()
        buffer.cancel()
        if remember {recent.commit(text,spoken:true)}
        buffer.clearContext()
        context.forget()
        // insertText may synchronously deactivate this editor. Reset must win.
        if write == nil { onCommit(text) }
        else if remember { onVerifiedVoiceCommit?(text) }
        onUpdate()
    }
    func voiceButton() {
        if let draft=document {
            if draft.phase == .recording {longVoiceAction(.stop)}
            else if draft.phase == .review {longVoiceAction(.resume)}
            return
        }
        guard allowNetwork else { message("当前应用仅启用本地输入。"); return }
        guard preferences.online else {
            message("语音尚未启用，请在设置中配置本次会话。"); return
        }
        if speech.isStarting {
            speech.cancel()
            invalidate()
            onUpdate()
            return
        }
        if speech.isRecording { speech.finish(); return }
        if speech.isBusy { return }
        if speech.canRetry {
            let fallback = rescue
            let retryEvidence = lastPartial
            invalidate()
            liveFinal = fallback
            lastPartial = retryEvidence
            speech.retry()
            return
        }
        guard buffer.isEmpty || buffer.voice else { message("请先确认或取消拼音。"); return }
        invalidate()
        // Ask before creating a draft, timer or capture session. The system
        // permission sheet can temporarily deactivate this IMK client.
        if buffer.isEmpty && deferFirstVoice() {return}
        if preferences.longVoice && buffer.isEmpty {
            if let beginIndependentVoice {beginIndependentVoice();return}
            guard canStartLongVoice() else {message("无法定位输入位置，请先点入可编辑的文本框。");return}
            let draft=LongVoiceDraft(assistant:assist,verbatim:!preferences.polishVoice,
                valid:{[weak self] in
                    guard let self,self.document != nil else{return false}
                    guard self.readyForVoice else{self.reset();return false}
                    return true
                },
                changed:{[weak self] in self?.onUpdate()})
            document=draft
            draft.runClock()
            recordDocument()
            return
        }
        #if OFFLINE_CHECKS
        speech.simulateRecording(autoStop:preferences.autoStop, live:preferences.realtime)
        #else
        speech.start(apiKey: preferences.key, keywords: preferences.keywords, live: preferences.realtime,
                     autoStop:preferences.autoStop)
        #endif
    }
    enum PinyinSource:String { case local, projected, blended, reused, full, manual }
    private(set) var pinyinSource:PinyinSource = .local
    private(set) var fullReplyReceived=false
    private var currentLocal:[String] = []
    private var endorsed:String?
    private var recentPinyin=RecentPinyin()
    private var forecast=PinyinForecast()
    private var leadTimer:DispatchWorkItem?
    private var leadEpoch:UInt64=0
    private var sentPrefix=""
    private var shortSent=false
    private var lastLetter:TimeInterval=0
    private var spacing=0.10

    // Reuse the conversion connection for a measured head start. Only an
    // unbroken run of appended letters may keep its older query alive.
    private var activeSpelling=""
    private var conversionEpoch:UInt64=0
    private var activeConfiguration:UInt64=0
    private var lastEarlyLength=0
    private var pacedKeys=0
    private func cancelLead() {
        if !activeSpelling.isEmpty {
            activeSpelling=""
            conversionEpoch &+= 1
            assist.cancel()
        }
        pacedKeys=0
        leadTimer?.cancel();leadTimer=nil
        if sentPrefix.isEmpty {
            if lastEarlyLength != 0 { forecast=PinyinForecast() }
            lastEarlyLength=0
            return
        }
        lastEarlyLength=0
        leadEpoch &+= 1
        lead?.cancel()
        sentPrefix=""
        forecast=PinyinForecast()
    }

    // No surrounding-text query. The host adapter clears the context when
    // it cannot verify the insertion point. Never use the voice history here.
    private var pinyinContext:String {
        guard preferences.sharePinyinContext,allowNetwork,preferences.online else{return ""}
        return buffer.exportablePrior
    }
    var allowsLiteralSpace:Bool {
        buffer.isEmpty && buffer.hasContext && !english && !speech.isBusy && !speech.canRetry &&
        !hasCommandChoice && !dictation.hasHistory && allowNetwork
    }
    private var automaticAllowed:Bool {
        allowNetwork && preferences.autoPinyin && preferences.online && buffer.mayConvertWhole && !buffer.literalOverlay
    }

    // The eligibility check has already established a bounded ASCII input.
    // Group the fixed patterns by first byte so an advancing prefix does not
    // require ten Foundation substring searches on every timer and key.
    private static let privatePatterns = Dictionary(grouping:
        ["password","secret","apikey","token","mima","yanzhengma","passcode","verification","passwd","pwd"]
            .map { Array($0.utf8) }, by: { $0[0] })

    static func containsPrivateMarker(_ ascii:String, checkPrefix:Bool)->Bool {
        if ascii.isEmpty {return checkPrefix}
        let bytes = ascii.utf8.allSatisfy({$0<65 || ($0>90 && $0<128)}) ? ascii.utf8 : ascii.lowercased().utf8
        for i in bytes.indices {
            guard let patterns=privatePatterns[bytes[i]] else {continue}
            let part=bytes[i...]
            for pattern in patterns {
                if part.starts(with:pattern) ||
                    (checkPrefix && i==bytes.startIndex && pattern.starts(with:part)) {return true}
            }
        }
        return false
    }

    // Never submit arbitrary ASCII, numbers, identifiers or a term from the user's
    // private dictionary automatically. Manual conversion remains explicit.
    private func eligible(_ raw:String, prefixOnly:Bool=false, short:Bool=false)->Bool {
        if short {
            guard !shortSent,(4...7).contains(raw.utf8.count),!pinyinContext.isEmpty,
                  raw.utf8.allSatisfy({(97...122).contains($0)}),
                  Self.engine.isFullPinyin(Array(raw.utf8)),
                  buffer.selectedText.utf8.allSatisfy({$0>=128}) else{return false}
        }
        guard automaticAllowed, ((short ? 4 : prefixOnly ? 6 : 8)...96).contains(raw.utf8.count),
              raw.utf8.allSatisfy({ (97...122).contains($0) || (65...90).contains($0) || $0 == 39 || $0 == 32 }),
              let head=buffer.pageHead, head.utf8.contains(where:{ $0 >= 128 }),
              !buffer.hasPersonalChoice,!buffer.abbreviatedForAI else {return false}
        // Do not treat arbitrary identifiers as opted-in pinyin. Uppercase
        // spans need to be recognizable terms, embedded in a Chinese phrase.
        if raw.utf8.contains(where:{ (65...90).contains($0) || $0==32 }) {
            let terms=preferences.keywords
            let runs=head.split(whereSeparator:{ !$0.isASCII || !$0.isLetter })
            guard !runs.isEmpty,runs.allSatisfy({ term in
                terms.contains(String(term)) || (term.count >= 3 && term.allSatisfy(\.isLowercase)
                    && EnglishSpacing.isSingleWord(String(term)))
            }) else {return false}
            let caps=raw.utf8.filter{ (65...90).contains($0) }
            guard caps==head.utf8.filter({(65...90).contains($0)}) else {return false}
        }
        return !Self.containsPrivateMarker(raw,checkPrefix:prefixOnly || short)
    }

    private func applyPinyin(_ values:[String],source:PinyinSource,abbreviated:Bool=false){
        let raw=buffer.raw, auto=source != .manual
        if !abbreviated && (source == .full || source == .manual) { teacherAnswer=values.first }
        if auto && !buffer.mayConvertWhole {return}
        let base=currentLocal.isEmpty ? buffer.page : currentLocal
        if source == .manual {currentLocal=base}
        let confirmed = !abbreviated && (source == .full || source == .manual) && buffer.corroborates(values.first,withPrevious:!pinyinContext.isEmpty)
        var ordered=abbreviated
            ? PinyinRanking.abbreviations(raw:raw,local:base.first ?? "",suggestions:values,protected:buffer.protectedReading)
            : PinyinRanking.rank(raw:raw,local:base,suggestions:values,keywords:preferences.keywords,
                                        protected:buffer.protectedReading,automatic:auto,corroborated:confirmed ? values.first:nil)
        guard !ordered.isEmpty else{return}
        if (source == .manual || source == .full), !abbreviated, !buffer.hasPersonalChoice,
           let proposed=ordered.first, let first=base.first, proposed != first,
           proposed.utf8.count>=12, proposed.utf8.allSatisfy({$0>=128}),
           first.utf8.contains(where:{$0<128}), raw.utf8.allSatisfy({(97...122).contains($0)}),
           PinyinForecast.spelling(proposed[...])==raw {
            buffer.resolveEnglishEnd()
        }
        if source == .full && !abbreviated && !confirmed {
            ordered=buffer.fuseVerified(ordered,local:base,context:pinyinContext)
        }
        let forecastCandidates=ordered
        if (source == .projected || source == .blended),ordered.first != base.first {
            ordered=PinyinRanking.forecastOrder(ordered,raw:raw,local:base,context:buffer.localHistory,blended:source == .blended)
        }
        let model = auto && !abbreviated && ordered.first == base.first && forecastCandidates.first==ordered.first
            ? PinyinRanking.rank(raw:raw,local:base,suggestions:values,keywords:preferences.keywords,
                                 protected:false,automatic:false) : forecastCandidates
        buffer.addSuggestions(ordered,fromGPT:model,verifiedWhole:confirmed ? values.first:nil)
        let first=buffer.pageHead
        let fromModel=first != nil && first==ordered.first && model.first==first
        if fromModel {
            if abbreviated && source == .full {teacherAnswer=first}
            pinyinSource=source
            if source == .full || source == .reused { endorsed=first }
        } else {
            pinyinSource = .local
            endorsed=nil
        }
    }

    // A separate bounded request may finish while later letters are arriving.
    // It never gets to write to the editor. Even an exact pronunciation must
    // pass the same user-lexicon and candidate protections as a full response.
    private func startForecast(_ raw:String){
        // One anticipation before the first pause. Further context is
        // handled by the exact converter, which can also verify a prefix.
        guard sentPrefix.isEmpty, lastEarlyLength==0,
              let lead, !lead.isBusy, (6...52).contains(raw.utf8.count),
              raw.utf8.allSatisfy({(97...122).contains($0)}),
              !recentPinyin.covers(raw,prefix:true) else{return}
        let stamp=generation
        let job=DispatchWorkItem { [weak self] in
            guard let self,self.generation==stamp,self.buffer.raw==raw,self.eligible(raw,prefixOnly:true),
                  !lead.isBusy,Self.engine.isFullPinyin(Array(raw.utf8)),self.canAccept(),
                  self.generation==stamp else{return}
            if self.activeSpelling==raw {return}
            self.sentPrefix=raw
            self.leadEpoch &+= 1
            let epoch=self.leadEpoch
            lead.requestPinyin(.anticipation,input:raw,context:self.pinyinContext,keywords:[],apiKey:self.preferences.key) { [weak self] response in
                defer { self?.onActivity?() }
                guard let self,self.leadEpoch==epoch,self.allowNetwork,self.preferences.online,
                      self.preferences.autoPinyin,self.buffer.raw.hasPrefix(raw),case .success(let guesses)=response,
                      self.canAccept(),self.leadEpoch==epoch else{return}
                self.forecast.add(guesses,for:raw)
                let current=self.buffer.raw
                guard !self.fullReplyReceived,self.pinyinSource == .local,self.eligible(current) else{return}
                if self.useForecast(current) {self.onUpdate()}
            }
            self.onActivity?()
        }
        leadTimer=job
        DispatchQueue.main.asyncAfter(deadline:.now() + .milliseconds(8),execute:job)
    }

    @discardableResult private func useForecast(_ raw:String)->Bool {
        // A local correction already learned from confirmed words has
        // stronger evidence than an unconfirmed speculative completion.
        guard buffer.unadapted == nil else{return false}
        if let exact=forecast.matches(raw) {
            applyPinyin(exact,source:.projected)
        } else if let composed=forecast.blend(raw,local:currentLocal) {
            applyPinyin([composed],source:.blended)
        } else {return false}
        return true
    }

    // This opt-in permits one extra whole conversion per marked run. An
    // in-flight request may be handed to learning; it is never sent twice.
    private var abbreviatedSent=false
    private var abbreviatedActive=false
    private var lastAbbreviatedRequest:TimeInterval = -10
    private var abbreviatedEnabled:Bool {
        preferences.abbreviatedPinyin && preferences.autoPinyin && preferences.online && allowNetwork
    }
    private var abbreviatedPaced:Bool {
        ProcessInfo.processInfo.systemUptime-lastAbbreviatedRequest >= 0.75
    }
    // Avoid the Chinese-only route if a lowercased identifier could be
    // embedded between two Chinese segments. Leave the local ranking intact.
    private static let technicalTokens = Dictionary(grouping:
        ["usb","hdmi","wifi","vpn","url","tcp","udp","dns","ssl","tls","sdk",
                      "cpu","gpu","ram","ssd","gpt","sql","xml","css","svg","ppt","pdf",
                      "docx","xlsx","csv","png","jpg","jpeg","gif","mp4","mp3","zip"].map {Array($0.utf8)},by:{$0[0]})
    private static let privateTokens = Dictionary(grouping:
        ["auth","login","pass","token","session","cookie","http","ssh","admin","secret",
                         "sudo","chmod","curl","api","git","json","html","python","localhost","yanzheng",
                         "shenfenzheng","shouji","dianhua","yinhang","kahao","zhanghao","miyue","miyao",
                         "siyue","siyao","yzm","sfz","sjh","zhmm","mima","pin","otp","pwd"].map {Array($0.utf8)},by:{$0[0]})
    private static func containsToken(_ raw:String,_ groups:[UInt8:[[UInt8]]])->Bool {
        let bytes=raw.utf8
        for i in bytes.indices {
            if let tokens=groups[bytes[i]] {
                for token in tokens where bytes[i...].starts(with:token) {return true}
            }
        }
        return false
    }
    static func containsTechnicalAbbreviation(_ raw:String)->Bool {
        containsToken(raw,technicalTokens)
    }

    private func safeAbbreviation(_ raw:String,local:String)->Bool {
        abbreviatedEnabled && buffer.abbreviatedForAI && buffer.unadapted==nil &&
            validShortPayload(raw,local:local,selected:buffer.selectedText)
    }

    // This predicate needs the frozen candidate, not the mutable editor
    // (which may already contain the user's next word).
    private func validShortPayload(_ raw:String,local:String,selected:String)->Bool {
        guard (4...32).contains(raw.utf8.count),(3...24).contains(local.utf16.count),
              raw.utf8.allSatisfy({(97...122).contains($0)}),
              !Self.containsPrivateMarker(raw,checkPrefix:true),
              selected.count>4 || !Self.engine.isWord(selected,for:raw),
              !EnglishSpacing.isSingleWord(raw),CorrectionModel.safe(local),
              PinyinForecast.matchesAbbreviation(raw,local) else{return false}
        guard !Self.containsTechnicalAbbreviation(raw),!Self.containsToken(raw,Self.privateTokens) else{return false}
        return !preferences.keywords.contains { $0.lowercased()==raw }
    }

    private func scheduleAbbreviation(_ raw:String) {
        guard !abbreviatedSent,buffer.mayConvertWhole,(4...32).contains(raw.utf8.count) else{return}
        let local=buffer.selectedText
        if buffer.allowLearning,let learned=buffer.corrections?.abbreviatedSuggestion(
                raw:raw,local:local,preceding:buffer.localHistory),
           safeAbbreviation(raw,local:local) {
            currentLocal=buffer.page
            applyPinyin([learned],source:.reused,abbreviated:true)
            return
        }
        guard abbreviatedPaced else{return}
        let stamp=generation,config=preferences.keyboardRevision
        let job=DispatchWorkItem { [weak self] in
            guard let self,self.generation==stamp,self.buffer.raw==raw,self.buffer.selectedText==local,
                  self.preferences.keyboardRevision==config,
                  !self.abbreviatedSent,self.abbreviatedPaced,self.safeAbbreviation(raw,local:local),
                  !self.assist.isBusy || !self.activeSpelling.isEmpty,
                  self.canAccept(),self.generation==stamp,self.abbreviatedEnabled,
                  self.preferences.keyboardRevision==config else{return}
            self.timer=nil
            self.conversionEpoch &+= 1
            let epoch=self.conversionEpoch
            if !self.activeSpelling.isEmpty {self.assist.cancel()}
            self.abbreviatedSent=true
            self.abbreviatedActive=true
            self.lastAbbreviatedRequest=ProcessInfo.processInfo.systemUptime
            self.activeConfiguration=self.preferences.keyboardRevision
            self.activeSpelling=raw
            self.currentLocal=self.buffer.page
            self.assist.requestAbbreviation(input:raw,context:self.pinyinContext,apiKey:self.preferences.key) { [weak self] result in
                guard let self else{return}
                defer {self.onActivity?()}
                if let pending=self.teaching,pending.handoff==epoch,pending.raw==raw {
                    self.finishLesson(pending.id,result)
                    return
                }
                guard self.conversionEpoch==epoch,self.activeSpelling==raw else{return}
                self.activeSpelling=""
                self.abbreviatedActive=false
                guard self.generation==stamp,self.buffer.raw==raw,self.buffer.selectedText==local,
                      self.canAccept(),self.generation==stamp,self.preferences.keyboardRevision==config,
                      self.safeAbbreviation(raw,local:local),
                      case .success(let choices)=result else{return}
                self.fullReplyReceived=true
                self.applyPinyin(choices,source:.full,abbreviated:true)
                self.onUpdate()
            }
            self.onActivity?()
        }
        timer=job
        let delay=min(360,max(180,Int(spacing*1600)+24))
        DispatchQueue.main.asyncAfter(deadline:.now() + .milliseconds(delay),execute:job)
    }

    private func planAbbreviatedLesson(_ model:CorrectionModel)->(()->Void)? {
        guard pinyinSource != .reused,canStartTutor,teaching==nil else{return nil}
        // planLesson has checked abbreviatedForAI against this exact
        // selection, including input style, full pinyin and personal words.
        guard abbreviatedEnabled,buffer.unadapted==nil else{return nil}
        let raw=buffer.raw,selected=buffer.selectedText,rev=model.revision
        let local=currentLocal.first ?? selected,history=buffer.localHistory
        let config=preferences.keyboardRevision
        if let answer=teacherAnswer {
            guard buffer.selectedText==answer else{return nil}
            let id=lessonID
            return { [weak self] in
                guard let self,self.abbreviatedEnabled,
                      self.acceptsLesson(id,config,model,rev,raw),
                      self.validShortPayload(raw,local:local,selected:selected) else{return}
                model.observeAbbreviated(raw:raw,local:local,corrected:answer,preceding:history)
            }
        }
        if abbreviatedActive,activeSpelling==raw,assist.isBusy {
            // The provider already validated this exact input and candidate.
            guard activeConfiguration==config,selected==local else{return nil}
            let old=assist
            assist=tutor ?? TextAssist()
            tutor=old
            activeSpelling=""
            abbreviatedActive=false
            lessonID &+= 1
            teaching=(lessonID,raw,local,model,rev,conversionEpoch,history,true,config)
            return nil
        }
        guard !abbreviatedSent,abbreviatedPaced,!fullReplyReceived else{return nil}
        let prior=preferences.sharePinyinContext ? buffer.priorText:""
        abbreviatedSent=true
        lessonID &+= 1
        let id=lessonID
        return { [weak self] in
            // select schedules this block only after a complete commit.
            guard let self,self.lessonID==id,self.abbreviatedEnabled,self.abbreviatedPaced,
                  self.preferences.keyboardRevision==config,self.teaching==nil,
                  self.validShortPayload(raw,local:local,selected:selected),
                  self.acceptsLesson(id,config,model,rev,raw),self.abbreviatedPaced else{return}
            if self.tutor==nil {self.tutor=TextAssist()}
            self.teaching=(id,raw,local,model,rev,nil,history,true,config)
            self.lastAbbreviatedRequest=ProcessInfo.processInfo.systemUptime
            self.tutor?.requestAbbreviation(input:raw,context:CommitContext.exportable(prior),
                                            apiKey:self.preferences.key) { [weak self] result in
                self?.finishLesson(id,result)
            }
        }
    }


    private func schedulePinyin(){
        guard preferences.autoPinyin,allowNetwork,preferences.online else{return}
        let frozen=buffer.raw
        let now=ProcessInfo.processInfo.systemUptime, dt=now-lastLetter
        if dt>0.008 && dt<0.45 { spacing=0.65*spacing+0.35*dt; pacedKeys=min(6,pacedKeys+1) }
        else if dt>=0.45 {spacing=0.10;pacedKeys=0}
        lastLetter=now
        // Classify before checking consent. A denied or filtered abbreviation
        // must never fall through to ordinary conversion or its prefix requests.
        if buffer.abbreviatedForAI {
            if abbreviatedEnabled { scheduleAbbreviation(frozen) }
            return
        }
        // Only while context sharing is enabled. Replace the short prefix
        // predictor with a single debounced full reading. Recheck after the
        // pause, never hold a keystroke and never pay twice for a short run.
        if (4...7).contains(frozen.utf8.count),!pinyinContext.isEmpty {
            if eligible(frozen,short:true) {
                currentLocal=buffer.page
                let pause=min(300,max(145,Int(spacing*1400)+15))
                armConversion(frozen,id:generation,early:false,pause:pause,short:true)
            }
            return
        }
        if (6...7).contains(frozen.utf8.count) {
            if eligible(frozen,prefixOnly:true) {startForecast(frozen)}
            return
        }
        guard eligible(frozen) else{return}
        currentLocal=buffer.page
        if let accepted=recentPinyin.lookup(frozen,context:pinyinContext) {
            applyPinyin([accepted],source:.reused)
            if pinyinSource == .reused {return}
        } else if recentPinyin.covers(frozen) {
            // No replay in a different context, no extra network request.
            return
        }
        useForecast(frozen)
        startForecast(frozen)
        let id=generation
        let count=frozen.utf8.count
        // One speculative conversion slot in addition to the forecast slot.
        // No extra timer per key. A pause always gives priority to the full
        // spelling, including mixed text and words with rare pronunciations.
        let pause=min(235,max(65,Int(spacing*1170)+9))
        // At conversational typing speeds many requests used to race the
        // same prefix and be cancelled on the next pause. Price the next
        // prefetch in *new* letters, approximately one response time. The
        // ordinary pause timer remains available after every key.
        let early=lead != nil && !assist.isBusy && lastEarlyLength==0 &&
            Self.permitsEarlyConversion(count:count,prefix:sentPrefix.utf8.count,
                                        spacing:spacing,paced:pacedKeys>=3) &&
            frozen.utf8.allSatisfy({(97...122).contains($0)})
        armConversion(frozen,id:id,early:early,pause:pause)
    }

    static func permitsEarlyConversion(count:Int,prefix:Int,spacing:TimeInterval,paced:Bool)->Bool {
        guard (11...52).contains(count) else{return false}
        // A pasted or batched run may arrive without any measured cadence.
        // In this case the current text is already the likely full query.
        if prefix==0 {return !paced}
        let distance=max(8,min(24,Int((1.25/max(0.05,spacing)).rounded(.up))))
        return count-prefix>=distance
    }

    private func armConversion(_ frozen:String,id:Int,early:Bool,pause:Int,short:Bool=false) {
        let headStart=min(22,max(8,Int(spacing*120)))
        let job=DispatchWorkItem { [weak self] in
            guard let self,self.generation==id,self.buffer.raw==frozen,self.eligible(frozen,short:short),
                  self.canAccept(),self.generation==id else{return}
            self.timer=nil
            if early {
                // Verify the sound boundary off the synchronous key path.
                guard !self.assist.isBusy, self.eligible(frozen,prefixOnly:true),
                      Self.engine.isFullPinyin(Array(frozen.utf8)),
                      self.currentLocal.first?.utf8.allSatisfy({$0 >= 128}) == true else {
                    self.armConversion(frozen,id:id,early:false,pause:max(1,pause-headStart))
                    return
                }
                self.lastEarlyLength=frozen.utf8.count
            }
            if self.assist.isBusy && self.activeSpelling.isEmpty { return }
            self.conversionEpoch &+= 1
            let epoch=self.conversionEpoch
            if !self.activeSpelling.isEmpty {self.assist.cancel()}
            if short {self.shortSent=true}
            self.activeConfiguration=self.preferences.keyboardRevision
            self.activeSpelling=frozen
            self.assist.requestPinyin(.pinyin,input:frozen,context:self.pinyinContext,keywords:self.preferences.keywords,apiKey:self.preferences.key) { [weak self] result in
                defer { self?.onActivity?() }
                guard let self else{return}
                if let pending=self.teaching, pending.handoff==epoch && pending.raw==frozen {
                    self.finishLesson(pending.id,result)
                    return
                }
                guard self.conversionEpoch==epoch, self.activeSpelling==frozen else{return}
                self.activeSpelling=""
                guard self.automaticAllowed,self.canAccept(),self.conversionEpoch==epoch else{return}
                if self.generation != id {
                    // A reply overtaken by typing can only corroborate a
                    // phonetic prefix. It cannot replace or shorten the tail.
                    let current=self.buffer.raw
                    guard !short, current.hasPrefix(frozen),current != frozen,
                          self.pinyinSource == .local,!self.fullReplyReceived,
                          self.eligible(current),case .success(let items)=result else{return}
                    self.forecast.add(items,for:frozen,converted:true)
                    if self.useForecast(current) { self.onUpdate() }
                    return
                }
                guard self.buffer.raw==frozen else{return}
                switch result {
                case .success(let items):
                    self.fullReplyReceived=true
                    self.applyPinyin(items,source:.full)
                    self.message(self.pinyinSource == .full ? "GPT 候选　空格确认" : "已补充 GPT 候选")
                case .failure(let e): self.message(e.localizedDescription)
                }
            }
            self.onActivity?()
        }
        timer=job
        DispatchQueue.main.asyncAfter(deadline:.now() + .milliseconds(early ? headStart : pause),execute:job)
    }

    func requestHelp(quick:Bool = false) { if document==nil {requestHelp(quick:quick,intent:.review)} }
    private func requestHelp(quick:Bool,intent:FinishIntent,verifiedForHistory:Bool = false) {
        if !buffer.voice && (buffer.expanded || buffer.choosingWords) {
            if buffer.choosingWords { _=buffer.browseWords() }
            buffer.showGrid(false)
        }
        guard allowNetwork else { message("当前应用仅启用本地输入。"); return }
        guard preferences.online else { message("GPT 尚未启用，请先在设置中配置。"); return }
        guard !speech.isBusy && !speech.canRetry else { return }
        if assist.isBusy { invalidate() }
        guard !buffer.isEmpty else {
            if preferences.next && context.eligible { invalidate(); predict() }
            else { message("先输入拼音或录制一段语音。") }
            return
        }
        invalidate()
        let id = generation
        let raw = buffer.raw
        let voice = buffer.voice
        let quickJob = voice && quick ? dictation.current.map(quickInput) : nil
        let source = quickJob?.input ?? (voice ? (dictation.current?.text ?? raw) : raw)
        message(voice ? (quick ? "Terra 正在快速整理…" : "Astra 正在深度整理…") : "Terra 正在转换整句…")
        let completion:(Result<[String],Error>)->Void = { [weak self] result in
            guard let self, self.generation == id, self.canAccept(), self.allowNetwork, self.preferences.online, self.buffer.raw == raw else { return }
            if voice, self.dictation.current != nil {
                self.applyPolish(result,intent:intent,ready:quick && self.assist.readyToInsert,
                                 writing:quick ? self.assist.voiceIntent : .dictate, verifiedForHistory:verifiedForHistory)
                return
            }
            switch result {
            case .failure(let e): self.message(e.localizedDescription)
            case .success(let items):
                if voice {self.buffer.addSuggestions(items.map(Self.safeLine))}
                else {self.applyPinyin(items,source:.manual)}
                self.message(voice ? "整理稿与原稿可切换　回车保留原稿" : "GPT 候选　空格确认　回车保留拼写")
            }
        }
        if voice {
            assist.request(quickJob?.kind ?? .dictation,input:source,keywords:preferences.keywords,
                           apiKey:preferences.key,completion:completion)
        } else {
            assist.requestPinyin(.pinyin,input:source,context:pinyinContext,keywords:preferences.keywords,
                                 apiKey:preferences.key,completion:completion)
        }
        onActivity?()
    }
    func expandCandidates(_ visible:Bool) {
        guard !buffer.isEmpty,!buffer.voice else{return}
        invalidate()
        if visible && buffer.numberOfPages==1 && !buffer.choosingWords && buffer.canBrowseWords {
            buffer.extendWordList()
        }
        if !visible && buffer.choosingWords {_=buffer.browseWords()}
        buffer.showGrid(visible)
        onUpdate()
    }
    func gridMove(_ amount:Int, keep:Bool=false) {
        invalidate()
        buffer.movePage(amount,keepingColumn:keep)
        onUpdate()
    }
    func browseWords() {
        guard !buffer.isEmpty,!buffer.voice else{return}
        invalidate()
        _=buffer.browseWords()
        onUpdate()
    }
    func step(_ delta:Int) { invalidate(); buffer.navigate(delta); onUpdate() }
    func flip(_ delta:Int) { invalidate(); buffer.turn(delta); onUpdate() }
    // Snapshot only a whole first choice explicitly accepted by the user.
    // An in-flight conversion can change ownership instead of being submitted
    // twice. Background results can never call a client or change its buffer.
    private func planLesson(_ index:Int?) -> (() -> Void)? {
        guard preferences.autoPinyin,allowNetwork,preferences.online,(index ?? 0)==0,
              buffer.allowLearning,let model=buffer.corrections,model.enabled else{return nil}
        if buffer.abbreviatedForAI {return planAbbreviatedLesson(model)}
        guard eligible(buffer.raw),buffer.raw.utf8.count>=10,
              buffer.raw.utf8.allSatisfy({(97...122).contains($0)}),
              let local=buffer.unadapted ?? currentLocal.first,local.utf16.count>=5,
              pinyinSource != .reused else{return nil}
        let raw=buffer.raw,revision=model.revision,config=preferences.keyboardRevision
        // Snapshot BEFORE emit appends the choice. The newly committed text
        // cannot be sent back as a hint for its own proofread.
        let history=String(buffer.localHistory.suffix(4))
        let previous=preferences.sharePinyinContext ? buffer.priorText:""
        if let answer=teacherAnswer {
            guard buffer.selectedText==answer else{return nil}
            let id=lessonID
            return { [weak self] in
                guard let self,self.acceptsLesson(id,config,model,revision,raw) else{return}
                model.observe(raw:raw,local:local,corrected:answer,accepted:true,preceding:history)
            }
        }
        guard canStartTutor,teaching==nil,model.due(raw),!fullReplyReceived,!recentPinyin.covers(raw) else{return nil}
        if activeSpelling==raw,assist.isBusy {
            guard activeConfiguration==config,CorrectionModel.safe(local),
                  PinyinForecast.spelling(local[...])==raw else{return nil}
            // Hand off a started request. The replaced provider is idle.
            let old=assist
            assist=tutor ?? TextAssist()
            tutor=old
            activeSpelling=""
            lessonID &+= 1
            teaching=(lessonID,raw,local,model,revision,conversionEpoch,history,false,config)
            return nil
        }
        lessonID &+= 1
        let id=lessonID
        return { [weak self] in
            guard let self,self.lessonID==id,self.preferences.keyboardRevision==config,
                  self.teaching==nil,CorrectionModel.safe(local),PinyinForecast.spelling(local[...])==raw,
                  self.acceptsLesson(id,config,model,revision,raw),model.due(raw) else{return}
            if self.tutor==nil {self.tutor=TextAssist()}
            self.teaching=(id,raw,local,model,revision,nil,history,false,config)
            self.tutor?.requestPinyin(.pinyin,input:raw,context:CommitContext.exportable(previous),keywords:self.preferences.keywords,apiKey:self.preferences.key) { [weak self] reply in
                self?.finishLesson(id,reply)
            }
        }
    }
    func select(_ i: Int? = nil) {
        if document != nil {
            if confirmingLongVoice && i==0 {insertLongVoice()}
            return
        }
        if speech.isBusy || speech.canRetry { return }
        if !hint.isEmpty && buffer.isEmpty { acceptHint(); return }
        let accepted = endorsed
        let save = accepted != nil && (i ?? 0)==0 && automaticAllowed
        let raw=buffer.raw
        let lesson=planLesson(i)
        invalidate()
        guard !buffer.isEmpty else { onUpdate(); return }
        if let text = buffer.choose(i) {
            if save && text==accepted {recentPinyin.remember(raw,as:text,context:pinyinContext)}
            emit(text)
            if let lesson { DispatchQueue.main.async {lesson()} }
        }
        else { onUpdate() }
    }
    private func emit(_ text:String, predictAfter:Bool = true) {
        if allowNetwork, preferences.online, preferences.voiceCommands, !text.isEmpty {
            recent.commit(text, spoken:dictation.current != nil)
        } else { recent = VoiceContext() }
        dictation = DictationDraft()
        guard !text.isEmpty else { onUpdate(); return }
        let id=generation
        onCommit(text)
        // An insert can re-enter IMK and deactivate this editor.
        guard generation==id else{return}
        if allowNetwork {buffer.remember(text)}
        onUpdate()
        guard generation==id else{return}
        guard allowNetwork && preferences.online && preferences.next && predictAfter else { context.forget(); return }
        context.append(text)
        guard context.eligible else { return }
        let job = DispatchWorkItem { [weak self] in if self?.generation == id { self?.timer = nil; self?.predict() } }
        timer = job
        DispatchQueue.main.asyncAfter(deadline:.now() + .milliseconds(480),execute:job)
    }
    private func continuationCurrent(_ id:Int)->Bool {
        generation==id && allowNetwork && preferences.online && preferences.next &&
        context.eligible && buffer.isEmpty && !speech.isBusy && document==nil &&
        canAccept() && canContinueText() && generation==id
    }
    private func predict() {
        let id = generation
        guard continuationCurrent(id) else{return}
        let frozen = context.tail
        assist.request(.continuation, input: frozen, keywords: [], apiKey: preferences.key) { [weak self] r in
            guard let self,self.continuationCurrent(id),self.context.tail==frozen else{return}
            let model:String?
            switch r {
            case .success(let lines):
                model=lines.first{TextAssistWire.validContinuation($0,after:frozen)}
            case .failure(let e):
                switch e {
                case TextAssistFailure.noCandidate, TextAssistFailure.network: model=nil
                default:self.message(e.localizedDescription);return
                }
            }
            guard let line=model ?? self.context.localSuggestion,
                  TextAssistWire.validContinuation(line,after:frozen) else{return}
            self.hintIsModel=model != nil
            self.hint=line
            self.onUpdate()
        }
    }
    func acceptHint() {
        guard !hint.isEmpty else{return}
        let id=generation
        guard continuationCurrent(id) else {
            if id==generation {invalidate();context.forget();onUpdate()}
            return
        }
        let line = hint
        invalidate()
        emit(line, predictAfter:false)
    }
    // Direct English is local to this activation. Reselecting this input
    // source starts in pinyin without committing a previous client's text.
    func beginPinyinSession() { english=false }
    func toggle() {
        guard document==nil else{return}
        guard !buffer.voice else { message("请先确认或取消口述稿。"); return }
        let pending = buffer.isEmpty ? "" : buffer.literal()
        reset()
        if !pending.isEmpty { emit(pending,predictAfter:false) }
        english.toggle()
        onUpdate()
    }
    // Return false for keys owned by the client. Never intercept Cmd shortcuts.
    func handle(_ e:NSEvent) -> Bool {
        guard e.type == .keyDown else { return false }
        let mods = e.modifierFlags.intersection([.shift,.control,.option,.command])
        let code = Int(e.keyCode)
        let s = e.characters ?? ""
        if document != nil {
            if longVoiceAway {return false}
            if code==53 {reset();return true}
            if !readyForVoice {reset();return true}
            if (mods == [.control] && code==38) || (mods == [.control,.shift] && code==9) {
                if !e.isARepeat {voiceButton()}
                return true
            }
            if mods.isEmpty && [36,49,76].contains(code) {
                guard !e.isARepeat else{return true}
                if longVoiceRecording {longVoiceAction(.stop)}
                else if longVoiceCanConfirm && code==49 {insertLongVoice()}
                return true
            }
            if mods == [.control] && code==6 {if !e.isARepeat {longVoiceAction(.undo)};return true}
            if mods.contains(.command) {
                if !keepsLongVoice {reset()}
                return false
            }
            // Don't leak letters, menu actions, clicks or Return through to
            // another client while an explicit review is outstanding.
            return true
        }
        if let choice = commandChoice {
            if mods == [.control], code == 5 {
                if !e.isARepeat { confirmCommand() }
                return true
            }
            if code == 53 { invalidate(); onUpdate(); return true }
            if (code == 36 || code == 76) && mods.isEmpty {
                invalidate()
                if readyForVoice {
                    let previous = buffer.voice ? buffer.marked + " " : ""
                    let literal = previous + choice.ordinary
                    if literal.count <= 8192 {
                        dictation.transform(literal,source:literal,label:"原话")
                        showDraft("原话　空格确认")
                    } else { message("原稿过长，请先确认上一段。") }
                }
                return true
            }
        }
        if mods == [.control], code == 15, !rescue.isEmpty {
            if !e.isARepeat { recoverTranscript() }
            return true
        }
        if mods == [.control,.shift], code == 9 { if !e.isARepeat { voiceButton() }; return true }
        if mods == [.control], code == 38 {
            guard !e.isARepeat else { return true }
            if speech.isBusy || speech.canRetry || (buffer.isEmpty && (!assist.isBusy || note.isEmpty)) { voiceButton() }
            else { requestHelp() }
            return true
        }
        // A stop gesture must not cancel the audio, confirm a provisional
        // caption or send a second racing request. Wait for a fresh key-down.
        if mods.isEmpty && (code==49 || code==36 || code==76) &&
            (speech.isBusy || speech.canRetry || (buffer.isEmpty && assist.isBusy && !note.isEmpty) || hasCommandChoice) {
            if !e.isARepeat && code==49 && !speech.atLimit {
                if speech.isStarting { voiceButton() }
                else if speech.isRecording { speech.finish() }
            }
            return true
        }
        if buffer.voice && code==49 && e.isARepeat { return true }
        if mods == [.control], code == 44 { if !e.isARepeat { toggle() }; return true }
        if code == 6 && (mods == [.control] || mods == [.control,.shift]) && dictation.hasHistory {
            if !e.isARepeat { rewind(mods.contains(.shift)) }
            return true
        }
        if !buffer.isEmpty && !buffer.voice {
            if code==125 && mods.isEmpty && !buffer.expanded {
                expandCandidates(true)
                return true
            }
            if code==53 && buffer.expanded {expandCandidates(false);return true}
            if !mods.contains(.command) && !mods.contains(.control) && !mods.contains(.option) &&
               (s=="+" || (code==24 && mods.contains(.shift)) || code==69) &&
               (buffer.expanded || buffer.canBrowseWords) {
                if !buffer.expanded {expandCandidates(true)}
                else if buffer.gridStart+5 < buffer.numberOfPages {gridMove(5)}
                return true
            }
            if buffer.expanded && mods.isEmpty {
                switch code {
                case 123,124:
                    if code==123 && buffer.selected>0 {step(-1)}
                    if code==124 && buffer.selected+1<buffer.page.count {step(1)}
                    return true
                case 125,126:gridMove(code==125 ? 1:-1,keep:true);return true
                case 116,121:gridMove(code==121 ? 5:-5,keep:true);return true
                default:break
                }
                if ["-","=","[","]"].contains(s) || (mods.isEmpty && [24,27,30,33,81].contains(code)) {
                    gridMove((s=="-" || s=="[" || code==27 || code==33) ? -1:1)
                    return true
                }
            }
        }
        if buffer.choosingWords && (code==53 || (mods == [.option] && code==126)) {
            browseWords();return true
        }
        if mods == [.option] && code==125 && buffer.canBrowseWords {
            if !e.isARepeat {
                if buffer.choosingWords {expandCandidates(false)}
                else {browseWords();expandCandidates(true)}
            }
            return true
        }
        if code == 53 && (visible || speech.isBusy || assist.isBusy || timer != nil || dictation.hasHistory) {
            if (speech.isBusy || speech.canRetry) && dictation.hasHistory {
                speech.cancel()
                invalidate()
                showDraft("已取消本轮录音")
            } else { reset() }
            return true
        }
        if !mods.intersection([.command,.control,.option]).isEmpty {
            if !buffer.isEmpty { finishEditing() }
            else { reset() }
            return false
        }
        if code == 48 && !hint.isEmpty && mods.isEmpty {
            if !e.isARepeat {acceptHint()}
            return true
        }
        if speech.isBusy || speech.canRetry {
            speech.cancel()
            invalidate()
            if buffer.voice { message("已取消本轮录音"); return true }
        }
        if code==49, mods.isEmpty, s==" ", allowsLiteralSpace {
            // Let the host type the physical space. IMK predicts +1 UTF-16
            // and will discard the context on any other cursor movement.
            invalidate()
            buffer.rememberSpace()
            context.forget()
            onUpdate()
            return false
        }
        let appending=preferences.autoPinyin && !english && !buffer.voice && s.utf8.count==1
            && s.utf8.first.map{(97...122).contains($0)} == true
        if code != 49 || buffer.isEmpty { invalidate(advancing:appending) }
        if !buffer.isEmpty {
            switch code {
            case 36,76: emit(buffer.literal(),predictAfter:false); return true
            case 51:
                if buffer.voice { dictation = DictationDraft(); buffer.cancel() } else { buffer.backspace() }
                onUpdate(); return true
            case 123,124:
                if buffer.voice { buffer.navigate(code == 123 ? -1 : 1) }
                else { buffer.move(code == 123 ? -1 : 1) }
                onUpdate(); return true
            case 125,126: buffer.navigate(code == 125 ? 1 : -1); onUpdate(); return true
            case 116,121: buffer.turn(code == 116 ? -1 : 1); onUpdate(); return true
            case 48: buffer.navigate(mods.contains(.shift) ? -1 : 1); onUpdate(); return true
            case 49:
                if !buffer.voice && mods.contains(.shift) { invalidate(); buffer.type(" "); onUpdate() }
                else if mods.isEmpty && buffer.continueEnglish() { invalidate(); onUpdate() }
                else { select() }
                return true
            default: break
            }
            if !buffer.voice, (s == "-" || s == "."), let last = buffer.raw.last,
               last.isUppercase || last.isNumber {
                buffer.type(s.first!); onUpdate(); return true
            }
            if ["-","=","[","]"].contains(s) || (mods.isEmpty && [24,27,30,33,81].contains(code)) {
                let back = s=="-" || s=="[" || code==27 || code==33
                if !back && !buffer.hasNextPage && !buffer.hasPreviousPage && !buffer.choosingWords && buffer.canBrowseWords {
                    expandCandidates(true)
                } else {buffer.turn(back ? -1 : 1);onUpdate()}
                return true
            }
            if let n = Int(s), n > 0, buffer.page.indices.contains(n - 1),
               buffer.voice || buffer.raw.last.map({ !$0.isUppercase && !$0.isNumber && $0 != "." && $0 != "-" }) == true {
                select(n-1); return true
            }
            if buffer.voice {
                message("空格采用，回车保留原稿，Esc 放弃。"); return true
            }
        }
        if !english, let ch = s.first, s.count == 1, ch.isASCII,
           ch.isLetter || (!buffer.isEmpty && (ch == "'" || ch.isNumber)) {
            if buffer.isEmpty { dictation = DictationDraft();shortSent=false;abbreviatedSent=false }
            if buffer.isEmpty && buffer.aliases != preferences.aliases { buffer.aliases = preferences.aliases }
            buffer.type(ch); schedulePinyin(); onUpdate(); return true
        }
        let punctuation = [",":"，",".":"。","?":"？","!":"！",":":"：",";":"；","\\":"、","(":"（",")":"）","<":"《",">":"》"]
        if !english, let symbol = punctuation[s] {
            var chosen = ""
            if !buffer.isEmpty { chosen = buffer.choose() ?? buffer.literal() }
            emit(chosen + symbol)
            return true
        }
        finishEditing()
        return false
    }
    func finishEditing() {
        if keepsLongVoice && document != nil {return}
        let pending = !buffer.isEmpty && !buffer.voice ? buffer.literal() : ""
        if !pending.isEmpty { onCommit(pending) }
        reset()
    }
}
