import AppKit

@MainActor private final class LessonDouble:TextProviding {
    var isBusy=false
    var requests=[(String,(Result<[String],Error>)->Void)]()
    func cancel(){isBusy=false}
    func request(_ kind:TextAssist.TaskKind,input:String,keywords:[String],apiKey:String,completion:@escaping(Result<[String],Error>)->Void) {
        precondition(kind == .pinyin && apiKey=="fixture")
        requests.append((input,completion));isBusy=true
    }
    func resolve(_ text:String) {
        isBusy=false;requests.last!.1(.success([text]))
    }
}

@MainActor func runCorrectionChecks() {
    let d=URL(fileURLWithPath:".build/correction-test-"+UUID().uuidString)
    defer {try? FileManager.default.removeItem(at:d)}
    let file=CorrectionStore(directory:d), model=CorrectionModel(store:file)
    let raw="liangtiaoxianmeiyoujiaodian",base="两条线没有焦点",target="两条线没有交点"
    precondition(!model.enabled && !model.observe(raw:raw,local:base,corrected:target))
    precondition(model.setEnabled(true))
    precondition(model.observe(raw:raw,local:base,corrected:target))
    precondition(model.suggestion(raw:raw,local:base)==target)
    let more="zhejitiaoquxianmeiyoujiaodian"
    precondition(model.suggestion(raw:more,local:"这几条曲线没有焦点")=="这几条曲线没有交点")
    precondition(model.suggestion(raw:"zhezhangzhaopianmeiyoujiaodian",local:"这张照片没有焦点")==nil)
    precondition(model.suggestion(raw:"zhegehuatichengweijiaodian",local:"这个话题成为焦点")==nil)
    precondition(model.suggestion(raw:"liangtiaoxianmeiyoujiaodiana",local:base)==nil)
    precondition(!model.observe(raw:raw,local:base,corrected:"两条线没有交点啊"))
    precondition(!model.observe(raw:"wodemimashijiaodian",local:"我的密码是焦点",corrected:"我的密码是交点"))
    precondition(!model.observe(raw:"woxiangqushangban",local:"我想去上班",corrected:"我不想去上班"))
    precondition(!model.observe(raw:"woyaoyongPython",local:"我要用 Python",corrected:"我要用 python"))
    precondition(file.flush())
    let restored=CorrectionModel(store:CorrectionStore(directory:d))
    precondition(restored.count==model.count && restored.suggestion(raw:raw,local:base)==target)
    let stored=String(decoding:file.load()!,as:UTF8.self)
    for forbidden in [base,target,"两条线","没有",raw] { precondition(!stored.contains(forbidden)) }
    precondition(model.observe(raw:raw,local:base,corrected:base))
    precondition(model.suggestion(raw:raw,local:base)==nil)
    precondition(model.clear() && model.count==0)
    // An empty file from a newer writer does not make this writer's clear succeed.
    let revision=restored.revision
    precondition(!restored.clear() && restored.revision==revision)
    precondition(restored.suggestion(raw:raw,local:base)==target)
    let cleared=CorrectionModel(store:CorrectionStore(directory:d))
    precondition(cleared.enabled && cleared.count==0)
    let opts=Options.shared, exact=LessonDouble(),late=LessonDouble()
    precondition(!opts.online)
    opts.autoPinyin=true;opts.key="fixture"
    let session=Session(assistant:exact,tutor:late,corrections:model)
    var committed=[String]()
    session.onCommit={committed.append($0)}
    defer {session.stop();opts.autoPinyin=false;opts.key=""}
    func type(_ s:String) {
        for c in s {
            let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,
                                   characters:String(c),charactersIgnoringModifiers:String(c),isARepeat:false,keyCode:c==" " ? 49:0)!
            precondition(session.handle(e))
        }
    }
    func wait(_ secs:Double=0.05){RunLoop.main.run(until:Date().addingTimeInterval(secs))}
    let sentence="liangtiaoquxianmeiyoujiaodian",gold="两条曲线没有交点"
    type(sentence)
    let original=session.buffer.selectedText
    precondition(original=="两条曲线没有焦点",original)
    type(" ")
    precondition(committed==[original] && session.buffer.isEmpty)
    wait()
    precondition(late.requests.count==1 && late.requests[0].0==sentence)
    type("nihao")
    let stable=session.buffer.page
    late.resolve(gold)
    precondition(committed==[original] && session.buffer.page==stable && model.count==1)
    session.reset()
    type(sentence)
    precondition(session.buffer.page.first==gold)
    type(" ");wait()
    precondition(late.requests.count==1 && committed.last==gold)
    session.reset()
    session.buffer.aliases=[sentence:"我的简称"]
    session.buffer.allowLearning=false;type(sentence)
    precondition(session.buffer.page.first==original)
    type(" ");wait();precondition(late.requests.count==1)
    session.buffer.allowLearning=true;session.reset()
    opts.custom=sentence+"=自定义内容";type(sentence);type(" ");wait()
    precondition(committed.last=="自定义内容" && late.requests.count==1)
    opts.custom=""
    session.reset();precondition(model.clear())
    type(sentence);wait(0.28)
    precondition(exact.requests.count==1 && exact.isBusy)
    type(" ");wait()
    precondition(exact.isBusy && late.requests.count==1)
    exact.resolve(gold)
    precondition(model.count==1 && committed.last==original)
    precondition(model.clear());session.reset()
    type(sentence);type(" ");wait()
    session.stop();exact.resolve(gold)
    precondition(model.count==0)
    type(sentence);wait(0.28)
    late.resolve(gold)
    type(" ");wait()
    precondition(model.count==1 && committed.last==gold)
    session.stop();precondition(model.clear())
    type("wodemimashijiaodian ");wait()
    precondition(model.count==0)
    precondition(model.setEnabled(false) && file.load()==nil)
    print("GPT correction transfer, conflict, homophones, sensitive fields, async commit, reuse, cancellation, persistence and deletion passed")
}
