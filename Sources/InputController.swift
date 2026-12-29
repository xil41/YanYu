import AppKit
import AVFoundation
import InputMethodKit
import Carbon.HIToolbox

// IMK owns one controller per client. Only synchronous input and confirmed
// choices may write text. Hands-free dictation must also revalidate the
// original collapsed selection and pass the same guarded pick path.
@objc(YanYuInputController) final class YanYuInputController: IMKInputController {
    @MainActor private lazy var editor = YanYuEditor(self)

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        MainActor.assumeIsolated { editor.activate() }
    }

    override func deactivateServer(_ sender: Any!) {
        MainActor.assumeIsolated { editor.end(permissionInterruption:true) }
        super.deactivateServer(sender)
    }

    override func inputControllerWillClose() {
        MainActor.assumeIsolated { editor.end() }
        super.inputControllerWillClose()
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, event.type == .keyDown, let sender else { return false }
        return MainActor.assumeIsolated { editor.handle(event, from: sender as AnyObject) }
    }

    override func commitComposition(_ sender: Any!) {
        guard let sender else { return }
        MainActor.assumeIsolated { editor.finish(from: sender as AnyObject) }
    }

    override func cancelComposition() {
        MainActor.assumeIsolated { editor.cancel() }
    }

    override func hidePalettes() {
        MainActor.assumeIsolated { editor.hide() }
    }

    override func menu() -> NSMenu! {
        var result: NSMenu?
        MainActor.assumeIsolated {
            let menu = NSMenu()
            // IMK dispatches the selector with a command dictionary as sender.
            let speech=editor.menuSession.speech
            let name:String, icon:String, action:Selector?
            if speech.atLimit {
                name="上传并校对已停止的录音"; icon="arrow.up.circle"; action=#selector(uploadMenu(_:))
            } else if speech.isRecording {
                name="停止听写并校对"; icon="stop.circle"; action=#selector(stopMenu(_:))
            } else if speech.isBusy {
                name="正在处理语音…"; icon="waveform"; action=nil
            } else if editor.menuSession.longVoiceVisible {
                name="请在听写面板查看稿件"; icon="doc.text"; action=nil
            } else if speech.canRetry {
                name="重试整段转写（可能再次计费）"; icon="arrow.clockwise"; action=#selector(retryMenu(_:))
            } else {
                name="开始听写"; icon="mic"; action=#selector(voiceMenu(_:))
            }
            let voice=menu.addItem(withTitle:name, action:action, keyEquivalent:"")
            voice.image=NSImage(systemSymbolName:icon,accessibilityDescription:nil)
            voice.isEnabled = action != nil
            let micAccess=AVCaptureDevice.authorizationStatus(for:.audio)
            if FirstVoicePermission.takeRecoveryNotice(authorized:micAccess == .authorized) {
                let note=menu.addItem(withTitle:"已授权麦克风，请在原输入框按 ⌃J 开始听写",action:nil,keyEquivalent:"")
                note.isEnabled=false
            }
            if micAccess == .notDetermined {
                menu.addItem(withTitle:"仅申请麦克风权限（不录音）…",action:#selector(authorizeMenu(_:)),keyEquivalent:"")
            }
            menu.addItem(withTitle: "砚语设置…", action: #selector(showPreferences(_:)), keyEquivalent: "")
            result = menu
        }
        return result
    }

    @objc func authorizeMenu(_ sender:Any!) {
        MainActor.assumeIsolated {
            guard AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined else{return}
            FirstVoicePermission.pending?.invalidate()
            AVCaptureDevice.requestAccess(for:.audio) { _ in }
        }
    }
    @objc func voiceMenu(_ sender:Any!) {
        MainActor.assumeIsolated {editor.menuVoice(.idle)}
    }
    @objc func stopMenu(_ sender:Any!) {
        MainActor.assumeIsolated {editor.menuVoice(.recording)}
    }
    @objc func retryMenu(_ sender:Any!) {
        MainActor.assumeIsolated {editor.menuVoice(.retry)}
    }
    @objc func uploadMenu(_ sender:Any!) {
        MainActor.assumeIsolated {editor.menuVoice(.limit)}
    }

    override func showPreferences(_ sender: Any!) {
        MainActor.assumeIsolated {
            FirstVoicePermission.pending?.invalidate()
            editor.openSettings()
        }
    }
}

// IMK can activate a controller before it has published the client proxy.
// A missing proxy can be resolved once, only within that explicit activation.
// Losing an already bound weak reference never re-arms this opportunity.
struct IMKActivation {
    private(set) var epoch:UInt64=0
    private(set) var pending=false
    // A client may exist before its bundle is published. A vanished proxy
    // must never become permission to bind a different text field.
    private weak var deferredClient:AnyObject?
    private var sawClient=false
    private mutating func clearClient() { deferredClient=nil; sawClient=false }
    mutating func begin() { epoch &+= 1; pending=true; clearClient() }
    mutating func end() { epoch &+= 1; pending=false; clearClient() }
    mutating func bind(_ token:UInt64, client:AnyObject, bundle:String) -> Bool {
        guard pending, token==epoch, !sawClient || deferredClient === client else{return false}
        guard !bundle.isEmpty else {
            deferredClient=client
            sawClient=true
            return false
        }
        pending=false
        clearClient()
        return true
    }
    func permitsFirstKey(_ token:UInt64, sender:AnyObject, current:AnyObject?,
                         bundle:String, front:String?, secure:Bool, clean:Bool) -> Bool {
        pending && token==epoch && !secure && clean && sender === current &&
            (!sawClient || deferredClient === sender) &&
            !bundle.isEmpty && front==bundle
    }
}

@MainActor private final class YanYuEditor: NSObject {
    private static weak var active: YanYuEditor?
    private weak var controller: YanYuInputController?
    private weak var originalClient: AnyObject?
    private var activation=IMKActivation()
    private var appID = ""
    private var localOnly = true
    private var pid: pid_t?
    private var editing = false
    private var mark = ""
    private var cursor = 0
    private var anchor: NSRange?
    private var captionRect: NSRect?
    private let atInsertionPoint = NSRange(location: NSNotFound, length: 0)
    // Inactive clients have no candidate windows. Only the active client owns
    // the shared panel, so an old client's teardown cannot hide a newer one.
    private static var panel: CandidatePanel?
    private static var dictation: WindowDictation?
    var menuSession: Session { Self.dictation?.session ?? session }
    let session = Session()

    init(_ controller: YanYuInputController) {
        self.controller = controller
        super.init()
        session.allowNetwork = false
        session.canAccept = { [weak self] in self?.canReceiveSuggestion() ?? false }
        session.canContinueText = { [weak self] in
            // canReceiveSuggestion rechecks the current client, frontmost
            // process and selection. Continuations also require an actual
            // insertion point so Tab can never replace an unknown selection.
            guard let self,!self.localOnly,self.mark.isEmpty,
                  let range=self.anchor,range.length==0,range.location>=0,
                  range.location != NSNotFound else{return false}
            return true
        }
        session.selectedText = { [weak self] in self?.selectedText() }
        session.onCommit = { [weak self] text in self?.insert(text) }
        session.onUpdate = { [weak self] in self?.refresh() }
        session.deferFirstVoice = { [weak self] in self?.deferFirstVoice() ?? true }
        session.beginIndependentVoice = { [weak self] in self?.beginVoice() }
        session.canInsertSpeech = { [weak self] in
            guard let self, self.session.allowNetwork, let range = self.anchor, range.length==0,
                  range.location != NSNotFound, !self.editing, self.mark.isEmpty else { return false }
            return self.selectionMatches()
        }
        session.onTool = { [weak self] tool in self?.tool(tool) }
        session.onActivity = { [weak self] in
            guard let self, Self.active === self else {return}
            Self.panel?.choices.updateActivity(self.session)
        }
        session.onPick = { [weak self] index in self?.pick(index) }
    }

    // Only this editor may reattach. A new window or client with the same
    // bundle and a coincidentally equal caret is not a replacement.
    private func voiceTarget(_ origin:VoiceOrigin) -> IMKTextInput? {
        guard Self.active === self, mark.isEmpty, session.buffer.isEmpty,
              !session.speech.isBusy, !session.speech.canRetry, origin.isAlive,
              !IsSecureEventInputEnabled() else{return nil}
        // Some hosts publish the IMK proxy or foreground PID *after* the
        // activation callback. Return without typing a sacrificial key.
        let token=activation.epoch
        if activation.pending, let proxy=controller?.client(), origin.owns(proxy),
           let app=proxy.bundleIdentifier(),!app.isEmpty,
           token==activation.epoch, Self.active===self {
            bind(proxy,app:app,token:token)
        }
        guard token==activation.epoch, !localOnly,origin.owns(originalClient) else{return nil}
        if pid==nil,let front=NSWorkspace.shared.frontmostApplication,front.bundleIdentifier==appID {
            pid=front.processIdentifier
        }
        guard let client=target() else{return nil}
        let range=client.selectedRange()
        guard origin.matches(client:client,pid:pid,bundle:appID,range:range,
                             secure:IsSecureEventInputEnabled()),
              stillCurrent(token,client) else{return nil}
        return client
    }

    private func beginVoice() {
        if let live=Self.dictation {live.stopOrResume();return}
        let token=activation.epoch
        guard let client=target(),let pid,!localOnly,session.allowNetwork,
              mark.isEmpty,session.buffer.isEmpty else{return}
        let range=client.selectedRange()
        guard let origin=VoiceOrigin(client:client,pid:pid,bundle:appID,range:range),
              stillCurrent(token,client),anchor==nil || anchor==range else{
            if stillCurrent(token,client) {session.message("请先点入原输入框。")}
            return
        }
        var rect=NSRect.zero
        _=client.attributes(forCharacterIndex:cursor,lineHeightRectangle:&rect)
        guard stillCurrent(token,client),voiceTarget(origin) != nil,Self.dictation==nil else{return}
        anchor=range
        let voice=Session()
        voice.selectedText = { [weak self] in
            guard let self,self.voiceTarget(origin) != nil else{return nil}
            return self.selectedText()
        }
        let panel=CandidatePanel()
        let live=WindowDictation(session:voice,
            destination:{ [weak self] in self?.voiceTarget(origin) != nil },
            insert:{ [weak self] text in
                guard let self,let current=self.voiceTarget(origin) else{return false}
                let epoch=self.activation.epoch
                let line=Self.insertionText(text)
                guard !line.isEmpty,self.stillCurrent(epoch,current) else{return false}
                let wasEditing=self.editing
                self.editing=true
                defer {self.editing=wasEditing}
                current.insertText(line,replacementRange:self.atInsertionPoint)
                if self.activation.epoch==epoch {self.anchor=nil}
                return true
            },
            present:{ panel.render($0,at:rect) },
            dismiss:{ [weak voice] in
                panel.hide()
                if Self.dictation?.session === voice {Self.dictation=nil}
            })
        voice.inheritVoiceContext(from:session)
        voice.onVerifiedVoiceCommit = { [weak self,weak client] text in
            guard let self,let client,!self.localOnly,self.target() === client else{return}
            self.session.allowNetwork=true
            self.session.rememberVoiceCommit(text)
        }
        Self.dictation=live
        hide()
        live.start()
    }

    func openSettings() {
        // Settings can replace or revoke the key. Never leave an old
        // recording running against changed preferences behind the dialog.
        if let pending=Self.dictation {
            let alert=NSAlert()
            alert.messageText="要结束听写并打开设置吗？"
            alert.informativeText="继续会停止录音、清除暂存片段并放弃未确认的稿件。"
            alert.addButton(withTitle:"保留听写")
            alert.addButton(withTitle:"放弃并打开设置")
            guard alert.runModal() == .alertSecondButtonReturn,
                  Self.dictation === pending else{return}
            pending.cancel()
        }
        cancel()
        showSettings(session)
    }

    private func deferFirstVoice()->Bool {
        guard AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined else{return false}
        let token=activation.epoch
        guard !localOnly,mark.isEmpty,session.allowNetwork,let pid,let client=target() else{return true}
        let range=client.selectedRange()
        guard stillCurrent(token,client),anchor==nil || anchor==range,
              let intent=FirstVoicePermission(owner:self,client:client,pid:pid,bundle:appID,range:range,
                                              epoch:token,now:ProcessInfo.processInfo.systemUptime) else {
            if stillCurrent(token,client) {session.message("无法定位输入位置，请先点入可编辑的文本框。")}
            return true
        }
        anchor=range
        intent.request { [weak self] intent, granted in
            guard let self else{intent.invalidate();return}
            if !granted {
                if self.selectionMatches() {self.session.message("未获得麦克风权限。")}
                return
            }
            self.resumeFirstVoice(intent)
        }
        if stillCurrent(token,client) {session.message("等待麦克风授权…")}
        return true
    }

    private func resumeFirstVoice(_ intent:FirstVoicePermission) {
        guard Self.active===self,!editing else{return}
        // Temporary nil results are not evidence of either success or a
        // different target. Only retry within the bounded approval window.
        guard let current=controller?.client() else{return}
        guard current===intent.client else{intent.invalidate(.target);return}
        if activation.pending {
            let epoch=activation.epoch
            guard let app=current.bundleIdentifier(),!app.isEmpty else{return}
            bind(current,app:app,token:epoch)
        }
        guard intent.active,intent.owner===self, originalClient===intent.client,
              !localOnly,pid==nil || pid==intent.pid else{intent.invalidate(.target);return}
        pid=intent.pid
        let token=activation.epoch
        guard !IsSecureEventInputEnabled() else{intent.invalidate(.target);return}
        guard let client=target() else{return}
        let range=client.selectedRange()
        guard stillCurrent(token,client), FirstVoicePermission.pending===intent else{intent.invalidate(.target);return}
        guard range.location != NSNotFound,AVCaptureDevice.authorizationStatus(for:.audio) != .notDetermined else{return}
        let clean=mark.isEmpty && session.buffer.isEmpty && !session.speech.isBusy &&
            !session.speech.canRetry && !session.longVoiceVisible && Options.shared.online &&
            (anchor==nil || anchor==range)
        guard intent.consume(owner:self,client:client,pid:pid ?? -1,bundle:appID,range:range,epoch:token,
                             authorized:AVCaptureDevice.authorizationStatus(for:.audio) == .authorized,
                             eligible:clean,secure:IsSecureEventInputEnabled(),
                             now:ProcessInfo.processInfo.systemUptime) else{return}
        anchor=range
        session.allowNetwork=true
        tool(.microphone)
    }

    func activate() {
        if let pending=FirstVoicePermission.pending {
            if pending.owner !== self {
                if pending.acceptsPromptClient(bundle:controller?.client()?.bundleIdentifier()) {
                    // Never bind the system agent to the requesting editor.
                    if let origin=Self.active, pending.owner===origin {origin.end(permissionInterruption:true)}
                    return
                }
                pending.invalidate(.target)
            } else if Self.active===self,emptyForPermission {
                // A duplicate activation without deactivation does not acquire
                // a new client. Final authorization still rechecks the target.
                if let current=controller?.client(),current !== pending.client {
                    pending.invalidate(.target)
                } else {return}
            }
        }
        Self.active?.end()
        guard Self.active == nil else{return}
        Self.active = self
        activation.begin()
        session.beginPinyinSession()
        let token=activation.epoch
        guard let client=controller?.client() else{return}
        let app=client.bundleIdentifier() ?? ""
        if app.isEmpty,let request=FirstVoicePermission.pending,request.owner===self,
           client !== request.client { request.invalidate(.target) }
        bind(client,app:app,token:token)
    }

    private func bind(_ client:AnyObject,app:String,token:UInt64) {
        guard Self.active === self,activation.bind(token,client:client,bundle:app) else{return}
        FirstVoicePermission.pending?.bind(owner:self,client:client,epoch:token)
        originalClient=client
        appID=app
        session.buffer.style.bind(app)
        localOnly=Self.requiresLocalInput(app)
        if let live=Self.dictation {
            if let front=NSWorkspace.shared.frontmostApplication,front.bundleIdentifier==app {
                pid=front.processIdentifier
            }
            live.focusChanged()
        }
    }

    private func bindFirstKey(_ sender:AnyObject,token:UInt64) {
        guard !IsSecureEventInputEnabled(),let client=controller?.client(),client === sender else{return}
        let app=client.bundleIdentifier() ?? ""
        guard let current=controller?.client(),
              let front=NSWorkspace.shared.frontmostApplication,
              activation.permitsFirstKey(token,sender:sender,current:current,
                  bundle:app,front:front.bundleIdentifier,secure:IsSecureEventInputEnabled(),
                  clean:mark.isEmpty && anchor==nil && session.buffer.isEmpty &&
                      !session.longVoiceVisible && !session.speech.isBusy && !session.speech.canRetry),
              Self.active === self else{return}
        bind(client,app:app,token:token)
        guard token==activation.epoch,Self.active===self,originalClient===sender else{return}
        pid=front.processIdentifier
    }

    private var emptyForPermission:Bool {
        mark.isEmpty && session.buffer.isEmpty && !session.speech.isBusy &&
            !session.speech.canRetry && !session.longVoiceVisible
    }
    private func deferEmptyComposition()->Bool {
        guard let pending=FirstVoicePermission.pending,pending.owner===self,
              pending.client===originalClient,emptyForPermission else{return false}
        pending.emptyComposition()
        hide()
        return true
    }
    private func cancelPermission() {
        if let intent=FirstVoicePermission.pending,intent.owner===self {intent.invalidate()}
    }
    func end(permissionInterruption:Bool=false) {
        if let intent=FirstVoicePermission.pending,intent.owner===self {
            if permissionInterruption {
                if intent.suspended && Self.active !== self {return}
                intent.suspend(activation.epoch)
            } else {intent.invalidate(.closed)}
        }
        hide()
        if Self.active === self { Self.active = nil }
        activation.end()
        Self.dictation?.focusChanged()
        originalClient = nil
        appID = ""
        localOnly = true
        pid = nil
        anchor = nil
        captionRect = nil
        mark = ""
        cursor = 0
        session.allowNetwork = false
        session.stop()
    }

    func hide() { if Self.active === self { Self.panel?.hide() } }

    // An app can host several document views. Check the IMK object as well as
    // the frontmost process. Never redirect to a different client after a switch.
    private func stillCurrent(_ token:UInt64,_ client:AnyObject) -> Bool {
        token==activation.epoch && target() === client && token==activation.epoch
    }

    private func target() -> IMKTextInput? {
        let token=activation.epoch
        guard Self.active === self, !IsSecureEventInputEnabled(),
              let originalClient, let current = controller?.client(), current === originalClient,
              let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier == pid, front.bundleIdentifier == appID,
              token==activation.epoch,Self.active === self else { return nil }
        return current
    }

    private static func requiresLocalInput(_ appID:String) -> Bool {
        let id = appID.lowercased()
        return id.isEmpty || ["terminal", "iterm", "ghostty", "alacritty", "wezterm",
            "kitty", "dev.warp", "tabby", "hyperterm", "co.zeit.hyper", "termius",
            "1password", "onepassword", "bitwarden", "keepass", "passwords",
            "keychain", "loginwindow", "securityagent", "systempreferences",
            "remotedesktop", "screensharing", "vscode", "jetbrains", "todesktop",
            "com.apple.dt.xcode"].contains(where: id.contains)
    }

    private func canReceiveSuggestion() -> Bool {
        session.allowNetwork && selectionMatches()
    }

    // Called only for an explicit selection command. Reject expanded, partial or
    // stale results, including clients unable to report an exact document range.
    private func selectedText() -> String? {
        guard session.allowNetwork, !localOnly, Options.shared.voiceCommands,
              mark.isEmpty, let client = target(), let range = anchor,
              range.location >= 0, range.location != NSNotFound, (1...8192).contains(range.length),
              range.location <= Int.max - range.length, client.selectedRange() == range else { return nil }
        var actual = atInsertionPoint
        guard let value = client.string(from:range, actualRange:&actual),
              actual == range, value.utf16.count == range.length,
              let current = target(), current === client, current.selectedRange() == range else { return nil }
        return value
    }

    private func selectionMatches() -> Bool {
        guard let client = target() else { return false }
        guard let anchor else{return true}
        let token=activation.epoch
        return anchor == client.selectedRange() && stillCurrent(token,client)
    }

    // On a stale target, forget the preedit without even sending a blank
    // setMarkedText: call, which could otherwise replace a new selection.
    private func discard() {
        cancelPermission()
        session.allowNetwork = false
        captionRect = nil
        anchor = nil
        mark = ""
        cursor = 0
        session.stop()
    }

    private func recordAnchor() {
        // Never re-anchor a recording or a review to a different selection.
        guard !session.longVoiceVisible else{return}
        anchor = nil
        guard session.visible || session.buffer.hasContext || (session.allowNetwork && Options.shared.online),
              let client = target() else { return }
        let token=activation.epoch
        let range = client.selectedRange()
        guard token==activation.epoch,Self.active === self else{return}
        if range.location != NSNotFound { anchor = range }
        else {session.buffer.clearContext()}
    }

    func menuVoice(_ expected:CandidateToolbar.Mic) {
        guard Self.active === self, !editing else {return}
        if let live=Self.dictation {
            if expected == .recording,live.session.longVoiceRecording {live.stopOrResume()}
            return
        }
        if pid == nil,let front=NSWorkspace.shared.frontmostApplication,front.bundleIdentifier==appID {
            pid=front.processIdentifier
        }
        guard selectionMatches() else {discard();return}
        guard CandidateToolbar.micState(for:session.speech)==expected else {return}
        session.allowNetwork = !localOnly
        tool(.microphone)
    }

    private func tool(_ action:CandidateTool) {
        cancelPermission()
        guard !editing else {return}
        if action == .microphone,let live=Self.dictation {live.stopOrResume();return}
        guard selectionMatches() else {discard();return}
        let buffer=session.buffer
        if session.longVoiceVisible && action != .microphone {return}
        if action == .settings && (session.speech.isBusy || session.speech.canRetry) {return}
        if action == .microphone, session.allowNetwork, Options.shared.online,
           !buffer.isEmpty, !buffer.voice {
            // A microphone tap alone must not insert a candidate or lose keys.
            let menu = NSMenu()
            if buffer.canCommitSelection {
                let text=buffer.selectedText
                let short=text.count>14 ? String(text.prefix(13))+"…" : text
                let accept=menu.addItem(withTitle:"确认「"+short+"」并听写",action:#selector(commitThenRecord),keyEquivalent:"")
                accept.target=self
            }
            let discard=menu.addItem(withTitle:"放弃拼音并听写",action:#selector(discardThenRecord),keyEquivalent:"")
            discard.target=self
            menu.addItem(.separator())
            menu.addItem(withTitle:"取消",action:#selector(dismissTool),keyEquivalent:"").target=self
            menu.popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil)
            return
        }
        if action == .settings && !buffer.isEmpty {
            let menu=NSMenu()
            let open=menu.addItem(withTitle:buffer.voice ? "放弃口述稿并打开砚语设置…" : "放弃拼音并打开砚语设置…",action:#selector(confirmSettings),keyEquivalent:"")
            open.target=self
            menu.addItem(.separator())
            menu.addItem(withTitle:"取消",action:#selector(dismissTool),keyEquivalent:"").target=self
            menu.popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil)
            return
        }
        if action == .settings {confirmSettings();return}
        editing=true
        defer {editing=false}
        if action == .microphone {session.voiceButton()}
        else {session.requestHelp()}
        recordAnchor()
    }
    @objc private func dismissTool() {}
    @objc private func confirmSettings() {
        guard selectionMatches(), !editing else {return}
        openSettings()
    }
    @objc private func commitThenRecord() {
        guard !editing, session.buffer.canCommitSelection, !session.buffer.voice, selectionMatches() else {return}
        pick(session.buffer.selected)
        if session.buffer.isEmpty { tool(.microphone) }
    }
    @objc private func discardThenRecord() {
        guard !editing, selectionMatches(), !session.buffer.voice, !session.buffer.isEmpty else {return}
        cancel()
        tool(.microphone)
    }

    private func pick(_ index: Int) {
        guard !editing, session.visible,
              session.confirmingLongVoice ? index==0 : (session.hint.isEmpty ? session.buffer.page.indices.contains(index) : index == 0) else { return }
        guard selectionMatches() else { discard(); return }
        editing = true
        defer { editing = false }
        session.select(index)
        recordAnchor()
    }

    func handle(_ event: NSEvent, from sender: AnyObject) -> Bool {
        guard !editing, Self.active === self else { return false }
        if event.isARepeat,FirstVoicePermission.pending?.owner===self,
           event.keyCode==38,event.modifierFlags.contains(.control) {return true}
        cancelPermission()
        let token=activation.epoch
        if activation.pending {bindFirstKey(sender,token:token)}
        guard token==activation.epoch,sender === originalClient else{return false}
        if pid == nil, let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == appID {
            pid = front.processIdentifier
        }
        guard let client = target() else {
            if token==activation.epoch {discard()}
            return false
        }
        if let live=Self.dictation, let handled=live.route(event) {return handled}
        guard token==activation.epoch,Self.active===self else{return false}
        let moved=anchor.map{$0 != client.selectedRange()} ?? false
        guard token==activation.epoch,Self.active === self else{return false}
        if moved {
            // A stop or confirm gesture for a previous field must never start
            // a fresh recording, insert a space or send Return in the new one.
            let oldVoice=session.longVoiceVisible || session.speech.isBusy || session.speech.canRetry || session.buffer.voice
            discard()
            if oldVoice {
                let mods=event.modifierFlags.intersection([.control,.command,.option,.shift])
                if (mods == [.control] && event.keyCode==38) ||
                    (mods == [.control,.shift] && event.keyCode==9) ||
                    (mods.isEmpty && [36,49,53,76].contains(event.keyCode)) {return true}
            }
        }
        guard token==activation.epoch,Self.active === self else{return false}
        // The observer resets or reconfigures editor-local state. A normal
        // keystroke within the same eligible composition needs no rebind.
        if localOnly || !session.allowNetwork { session.allowNetwork = !localOnly }
        editing = true
        defer { editing = false }
        let spaceAnchor: NSRange?
        if event.keyCode==49, event.characters==" ", session.allowsLiteralSpace,mark.isEmpty,
           event.modifierFlags.intersection([.shift,.control,.option,.command]).isEmpty,
           let range=anchor,range.length==0,range.location>=0,range.location<NSNotFound-1 {
            spaceAnchor=NSRange(location:range.location+1,length:0)
        } else {spaceAnchor=nil}
        let handled = session.handle(event)
        guard token==activation.epoch,Self.active === self else{return handled}
        if handled { recordAnchor() }
        else if let next=spaceAnchor { anchor=next }
        else {
            anchor=nil
            session.buffer.clearContext()
        }
        return handled
    }

    func finish(from sender: AnyObject) {
        guard !editing, sender === originalClient else { return }
        if deferEmptyComposition() {return}
        cancelPermission()
        guard selectionMatches() else { discard(); return }
        editing = true
        defer { editing = false; anchor = nil }
        session.finishEditing()
    }

    func cancel() {
        guard !editing,Self.active===self else { return }
        if deferEmptyComposition() {return}
        cancelPermission()
        guard selectionMatches() else { discard(); return }
        editing = true
        defer { editing = false; anchor = nil }
        session.reset()
    }

    private static func insertionText(_ text:String) -> String {
        // Keep paragraph breaks on explicit voice confirmation. Insert a
        // single string through IMK, never Return, paste or a Send action.
        return !text.contains("\n") ? Session.safeLine(text) : text.split(separator:"\n",omittingEmptySubsequences:false)
            .map{Session.safeLine(String($0))}.joined(separator:"\n")
    }

    private func insert(_ text: String) {
        guard editing, let client = target() else { return }
        let line=Self.insertionText(text)
        guard !line.isEmpty else { return }
        mark = ""
        cursor = 0
        client.insertText(line, replacementRange: atInsertionPoint)
    }

    private func refresh() {
        // A completed insert already cleared the marked text. With no panel
        // contents left to show there is no host operation to authorize.
        if !session.visible && (!editing || (mark.isEmpty && cursor==0 && session.buffer.isEmpty)) {
            captionRect=nil
            hide()
            return
        }
        let token=activation.epoch
        guard let client = target() else {
            if token==activation.epoch {hide()}
            return
        }
        if editing {
            // Keep dictated text in the panel until the user confirms it.
            let pending = session.buffer.voice ? "" : Session.safeLine(session.buffer.marked)
            let next = min(max(0, session.buffer.caret), pending.utf16.count)
            if mark != pending || cursor != next {
                mark = pending
                cursor = next
                client.setMarkedText(pending, selectionRange: NSRange(location: next, length: 0),
                                     replacementRange: atInsertionPoint)
                // IMK calls may synchronously deactivate or replace this editor.
                guard token==activation.epoch,Self.active === self else{return}
            }
        }
        guard session.visible else { captionRect = nil; hide(); return }
        let streaming = session.speech.isBusy || !session.liveCaption.isEmpty
        var rect: NSRect
        if streaming, let saved = captionRect { rect = saved }
        else {
            rect = .zero
            _ = client.attributes(forCharacterIndex: cursor, lineHeightRectangle: &rect)
            guard stillCurrent(token,client),session.visible else {
                if token==activation.epoch {hide()}
                return
            }
            captionRect = streaming ? rect : nil
        }
        if Self.panel == nil { Self.panel = CandidatePanel() }
        guard token==activation.epoch,Self.active === self else{return}
        Self.panel?.render(session, at: rect)
        // Layout can ask IMK for the selection. Leave a newer editor alone.
        if token != activation.epoch,Self.active==nil {Self.panel?.hide()}
    }
}
