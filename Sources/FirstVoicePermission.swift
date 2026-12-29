import AppKit
import AVFoundation

// A one-shot intent, created only by an explicit first recording request.
// Neither the settings nor the draft, credentials, audio or a key event are
// captured. A normal IMK deactivation still tears down the whole Session.
@MainActor final class FirstVoicePermission {
    enum Foreground { case origin, systemPrompt, unavailable, other }
    enum Loss { case target, application, activation, closed, timeout, denied, cancelled }
    static private(set) var lastLoss:Loss?
    static func takeRecoveryNotice(authorized:Bool)->Bool {
        guard authorized,let loss=lastLoss else{return false}
        lastLoss=nil
        return loss != .cancelled && loss != .denied
    }
    static private(set) var pending:FirstVoicePermission?
    private(set) weak var owner:AnyObject?
    private(set) weak var client:AnyObject?
    let pid:pid_t
    let bundle:String
    let range:NSRange
    private var epoch:UInt64
    private let expires:TimeInterval
    private var approvalDeadline:TimeInterval?
    private(set) var suspended=false
    private var requiresPrompt=false
    private var returned=false
    private var sawSystemPrompt=false
    private var foreground:Foreground = .origin
    private var observer:NSObjectProtocol?
    private var timer:Task<Void,Never>?
    private(set) var active=true

    init?(owner:AnyObject,client:AnyObject,pid:pid_t,bundle:String,range:NSRange,epoch:UInt64,now:TimeInterval) {
        guard pid>0,!bundle.isEmpty,range.location>=0,range.location != NSNotFound,
              range.length>=0,range.location<=Int.max-range.length else{return nil}
        self.owner=owner
        self.client=client
        self.pid=pid
        self.bundle=bundle
        self.range=range
        self.epoch=epoch
        expires=now+60
    }

    func invalidate(_ reason:Loss? = .cancelled) {
        guard active else{return}
        active=false
        if Self.pending===self {Self.pending=nil;Self.lastLoss=reason}
        timer?.cancel()
        timer=nil
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer=nil
    }
    func observe(_ next:Foreground) {
        foreground=next
        if next == .systemPrompt {sawSystemPrompt=true}
        if next == .other {invalidate(.application)}
    }

    // No draft exists until approval. IMK may ask to unmark the empty
    // composition just before deactivation. This can only make recovery stricter.
    func emptyComposition() { requiresPrompt=true }
    func suspend(_ token:UInt64) {
        if suspended && token==epoch &+ 1 {return}
        guard !returned,!suspended,epoch==token else{invalidate(.activation);return}
        requiresPrompt=true
        suspended=true
    }
    func bind(owner:AnyObject,client:AnyObject,epoch:UInt64) {
        // An activation may precede the Workspace notification. Record only
        // the original binding and keep waiting for positive OS-agent evidence.
        guard suspended,owner===self.owner,client===self.client,
              epoch == self.epoch &+ 2 else{invalidate(.activation);return}
        self.epoch=epoch
        suspended=false
        returned=true
    }
    func resolve(granted:Bool,now:TimeInterval) {
        guard active,approvalDeadline==nil else{return}
        guard granted else{invalidate(.denied);return}
        guard now<expires else{invalidate(.timeout);return}
        approvalDeadline=min(now+1.5,expires)
    }
    func ready(now:TimeInterval,includeSuspended:Bool=false)->Bool {
        guard active,client != nil,owner != nil else{invalidate(.target);return false}
        guard now<(approvalDeadline ?? expires) else{invalidate(.timeout);return false}
        return approvalDeadline != nil && foreground == .origin && (!suspended || includeSuspended) &&
            (!requiresPrompt || sawSystemPrompt)
    }
    func consume(owner:AnyObject, client:AnyObject, pid:pid_t, bundle:String, range:NSRange,
                 epoch:UInt64, authorized:Bool, eligible:Bool, secure:Bool, now:TimeInterval)->Bool {
        guard ready(now:now) else{return false}
        let ok=owner===self.owner && client===self.client && pid==self.pid && bundle==self.bundle &&
            range==self.range && epoch==self.epoch && authorized && eligible && !secure
        invalidate(ok ? nil : .target)
        return ok
    }

    func acceptsPromptClient(bundle:String?) -> Bool {
        guard let front=NSWorkspace.shared.frontmostApplication,
              let bundle,front.bundleIdentifier==bundle,classify(front) == .systemPrompt else{return false}
        observe(.systemPrompt)
        return true
    }

    // Only a known OS agent on the sealed system volume may bridge an IMK
    // deactivation. A similar name or a brief switch does not suffice.
    private func classify(_ app:NSRunningApplication)->Foreground {
        if app.processIdentifier==pid && app.bundleIdentifier==bundle {return .origin}
        guard let id=app.bundleIdentifier,let url=app.bundleURL,
              Self.trustedAgent(id,path:url.resolvingSymlinksInPath().path) else{return .other}
        return .systemPrompt
    }

    static func trustedAgent(_ id:String,path:String)->Bool {
        path.hasPrefix("/System/Library/") &&
            ["com.apple.usernotificationcenter","com.apple.securityagent",
             "com.apple.coreservicesuiagent"].contains(id.lowercased())
    }

    private func register() {
        Self.pending?.invalidate()
        Self.pending=self
        Self.lastLoss=nil
    }
    #if OFFLINE_CHECKS
    func registerFixture(){register()}
    #endif
    func request(_ callback:@escaping @MainActor (FirstVoicePermission,Bool)->Void) {
        register()
        observer=NSWorkspace.shared.notificationCenter.addObserver(
            forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main
        ){ [weak self] event in
            MainActor.assumeIsolated {
                guard let self,self.active else{return}
                guard let app=event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    else {self.invalidate(.application);return}
                self.observe(self.classify(app))
            }
        }
        timer=Task { [weak self] in
            while !Task.isCancelled {
                do {try await Task.sleep(for:.milliseconds(80))} catch {return}
                guard let self,self.active else{return}
                let now=ProcessInfo.processInfo.systemUptime
                if let front=NSWorkspace.shared.frontmostApplication {self.observe(self.classify(front))}
                else {self.observe(.unavailable)}
                if self.ready(now:now,includeSuspended:true) {callback(self,true)}
            }
        }
        AVCaptureDevice.requestAccess(for:.audio) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self,self.active,Self.pending===self else{return}
                self.resolve(granted:granted,now:ProcessInfo.processInfo.systemUptime)
                if !granted {callback(self,false)}
            }
        }
    }
}
