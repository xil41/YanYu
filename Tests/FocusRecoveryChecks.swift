import AppKit

// No real IMK client, microphone, app windows or network requests.
@MainActor func runFocusRecoveryChecks() {
    var activation=IMKActivation()
    let client=NSObject(),other=NSObject()
    let bundle="offline.example"
    func accepted(_ token:UInt64,_ current:AnyObject?,front:String?="offline.example",
                  secure:Bool=false,clean:Bool=true)->Bool {
        activation.permitsFirstKey(token,sender:client,current:current,bundle:bundle,front:front,secure:secure,clean:clean)
    }
    precondition(!accepted(activation.epoch,client))
    activation.begin()
    let first=activation.epoch
    precondition(!accepted(first,nil) && !accepted(first,other))
    precondition(!accepted(first,client,front:nil) && !accepted(first,client,front:"different"))
    precondition(!accepted(first,client,secure:true) && !accepted(first,client,clean:false))
    precondition(accepted(first,client) && activation.bind(first,client:client,bundle:bundle))
    precondition(!accepted(first,client) && !activation.bind(first,client:client,bundle:bundle))
    activation.end()
    precondition(!accepted(activation.epoch,client))
    activation.begin()
    let stale=activation.epoch
    activation.end()
    activation.begin()
    precondition(!accepted(stale,client) && !activation.bind(stale,client:client,bundle:bundle))
    let live=activation.epoch
    precondition(accepted(live,client) && activation.bind(live,client:client,bundle:bundle))
    // Late app identity can be recovered exactly once with the same proxy.
    activation.begin()
    let delayed=activation.epoch
    precondition(!activation.bind(delayed,client:client,bundle:"") && activation.pending)
    precondition(!activation.bind(delayed,client:other,bundle:bundle))
    precondition(!activation.permitsFirstKey(delayed,sender:other,current:other,
        bundle:bundle,front:bundle,secure:false,clean:true))
    precondition(!accepted(delayed,client,secure:true) && !accepted(delayed,client,clean:false))
    precondition(accepted(delayed,client))
    precondition(activation.bind(delayed,client:client,bundle:bundle) && !activation.pending)
    activation.begin()
    let dropped=activation.epoch
    var transientClient:NSObject?=NSObject()
    weak var witness:NSObject?
    autoreleasepool { witness=transientClient }
    precondition(!activation.bind(dropped,client:transientClient!,bundle:""))
    transientClient=nil
    precondition(witness==nil && !accepted(dropped,client))
    precondition(!activation.bind(dropped,client:client,bundle:bundle))
    activation.end()
    activation.begin()
    precondition(accepted(activation.epoch,client))
    let originalRange=NSRange(location:3,length:0)
    func permission() -> FirstVoicePermission {
        FirstVoicePermission(owner:other,client:client,pid:10,bundle:bundle,range:originalRange,epoch:5,now:0)!
    }
    func allowed(_ p:FirstVoicePermission, target:AnyObject?=nil, epoch:UInt64=5, pid:Int32=10,
                 selection:NSRange?=nil,secure:Bool=false,eligible:Bool=true,auth:Bool=true,now:TimeInterval=2)->Bool {
        p.consume(owner:other,client:target ?? client,pid:pid,bundle:bundle,range:selection ?? originalRange,
                  epoch:epoch,authorized:auth,eligible:eligible,secure:secure,now:now)
    }
    func authorized()->FirstVoicePermission {
        let p=permission()
        p.resolve(granted:true,now:1)
        return p
    }
    for grantFirst in [true,false] {
        let p=permission()
        precondition(!allowed(p))
        p.suspend(5)
        p.observe(.systemPrompt)
        if grantFirst {p.resolve(granted:true,now:1)}
        precondition(!p.ready(now:1.1))
        p.observe(.origin)
        p.bind(owner:other,client:client,epoch:7)
        if !grantFirst {p.resolve(granted:true,now:1.2)}
        precondition(allowed(p,epoch:7) && !allowed(p,epoch:7))
    }
    // IMK may send commitComposition and cancel twice on the way into the
    // permission sheet. Neither is a substitute for proof of the OS agent.
    let emptyOnly=authorized()
    emptyOnly.emptyComposition();emptyOnly.emptyComposition()
    precondition(!allowed(emptyOnly))
    emptyOnly.observe(.systemPrompt)
    emptyOnly.observe(.unavailable)
    precondition(!allowed(emptyOnly))
    emptyOnly.observe(.origin)
    precondition(allowed(emptyOnly))
    let reordered=authorized()
    reordered.emptyComposition()
    reordered.suspend(5);reordered.suspend(6)
    reordered.bind(owner:other,client:client,epoch:7)
    precondition(!allowed(reordered,epoch:7))
    reordered.observe(.systemPrompt);reordered.observe(.origin)
    precondition(allowed(reordered,epoch:7))
    let twice=authorized()
    twice.observe(.systemPrompt);twice.suspend(5)
    twice.bind(owner:other,client:client,epoch:7)
    twice.suspend(7);twice.observe(.origin)
    precondition(!allowed(twice,epoch:7))
    let transient=authorized()
    transient.observe(.unavailable);precondition(!allowed(transient))
    transient.observe(.origin);precondition(allowed(transient))
    let newInput=authorized()
    newInput.observe(.systemPrompt);newInput.invalidate()
    newInput.observe(.origin);precondition(!allowed(newInput))
    let extra=authorized()
    extra.observe(.systemPrompt)
    extra.suspend(5);extra.bind(owner:other,client:other,epoch:7)
    extra.observe(.origin);precondition(!allowed(extra,epoch:7))
    let real="/System/Library/CoreServices/UserNotificationCenter.app"
    precondition(FirstVoicePermission.trustedAgent("com.apple.UserNotificationCenter",path:real))
    precondition(!FirstVoicePermission.trustedAgent("com.example.UserNotificationCenter",path:real))
    precondition(!FirstVoicePermission.trustedAgent("com.apple.UserNotificationCenter",path:"/Applications/Copy.app"))
    let signal=authorized()
    signal.registerFixture()
    signal.observe(.other)
    precondition(FirstVoicePermission.pending==nil && FirstVoicePermission.lastLoss == .application)
    precondition(!FirstVoicePermission.takeRecoveryNotice(authorized:false))
    precondition(FirstVoicePermission.takeRecoveryNotice(authorized:true))
    precondition(!FirstVoicePermission.takeRecoveryNotice(authorized:true))
    let userCancel=authorized()
    userCancel.registerFixture()
    userCancel.invalidate()
    precondition(!FirstVoicePermission.takeRecoveryNotice(authorized:true))
    let noPrompt=authorized()
    noPrompt.suspend(5);noPrompt.bind(owner:other,client:client,epoch:7)
    precondition(!allowed(noPrompt,epoch:7))
    let denied=permission();denied.resolve(granted:false,now:1)
    precondition(!allowed(denied))
    let switched=authorized()
    switched.observe(.other);switched.observe(.origin)
    precondition(!allowed(switched))
    let expired=permission();expired.resolve(granted:true,now:61)
    precondition(!allowed(expired,now:61))
    let escaped=authorized();escaped.invalidate()
    precondition(!allowed(escaped) && !allowed(authorized(),now:3))
    precondition(!allowed(authorized(),target:other) && !allowed(authorized(),pid:11))
    precondition(!allowed(authorized(),secure:true) && !allowed(authorized(),auth:false))
    precondition(!allowed(authorized(),eligible:false) && !allowed(authorized(),epoch:9))
    precondition(!allowed(authorized(),selection:NSRange(location:4,length:0)))
    precondition(!allowed(authorized(),selection:NSRange(location:3,length:1)))
    precondition(allowed(authorized()))
    precondition(FirstVoicePermission(owner:other,client:client,pid:10,bundle:bundle,
        range:NSRange(location:NSNotFound,length:0),epoch:5,now:0)==nil)
    let s=Session(),options=Options.shared
    let previousLong=options.longVoice
    precondition(!options.online)
    defer {s.stop();options.key="";options.longVoice=previousLong}
    func press(_ text:String,_ code:UInt16,ctrl:Bool=false,repeating:Bool=false)->Bool {
        let key=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:ctrl ? .control:[],
            timestamp:0,windowNumber:0,context:nil,characters:text,charactersIgnoringModifiers:text,
            isARepeat:repeating,keyCode:code)!
        return s.handle(key)
    }
    var commits=[String]()
    s.onCommit={commits.append($0)}
    for _ in 0..<64 {
        precondition(press("/",44,ctrl:true) && s.english)
        precondition(!press("n",45) && s.buffer.isEmpty)
        s.reset()
        precondition(s.english)
        s.stop()
        s.beginPinyinSession()
        precondition(!s.english && press("n",45) && s.buffer.marked=="n")
        precondition(press("i",34) && press("h",4) && press("a",0) && press("o",31))
        precondition(press(" ",49) && commits==["你好"] && s.buffer.isEmpty)
        commits.removeAll()
        s.stop()
    }
    s.onCommit={_ in}
    print("Native pinyin activation: late client identity, proxy loss and 64 direct/Chinese cycles passed")
    precondition(press("n",45) && s.buffer.raw=="n")
    s.stop()
    options.key="offline-focus"
    options.longVoice=true
    var waiting=true
    s.deferFirstVoice={waiting}
    precondition(press("j",38,ctrl:true) && !s.speech.isBusy && !s.longVoiceVisible)
    let beforeStart=authorized()
    waiting=false
    if allowed(beforeStart) {s.voiceButton()}
    precondition(s.longVoiceRecording && !allowed(beforeStart))
    s.stop()
    s.canStartLongVoice={false}
    precondition(press("j",38,ctrl:true) && !s.speech.isBusy && !s.longVoiceVisible)
    s.canStartLongVoice={true}
    precondition(press("j",38,ctrl:true) && s.longVoiceRecording)
    precondition(press("j",38,ctrl:true,repeating:true) && s.longVoiceRecording)
    s.stop()
    precondition(!s.speech.isBusy && !s.longVoiceVisible)
    print("Deferred IMK activation, permission interruptions, one-shot return and offline first-key checks passed")
}
