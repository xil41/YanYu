import AppKit

@MainActor private final class ControlledReply: TextProviding {
    var rows=[(TextAssist.TaskKind,String,([String])->Void)]()
    var isBusy=false
    func request(_ kind:TextAssist.TaskKind,input:String,keywords:[String],apiKey:String,
                 completion:@escaping(Result<[String],Error>)->Void){
        isBusy=true
        rows.append((kind,input,{ [weak self] values in self?.isBusy=false;completion(.success(values)) }))
    }
    func cancel(){isBusy=false}
}
@MainActor func runForecastChecks(){
    // A slow or throttled key burst must never turn a ten-letter prefix
    // into an immediate second request. The pause converter is independent.
    for spacing in [0.05,0.10,1.0/6,0.29] {
        for n in 1...10 {
            precondition(!Session.permitsEarlyConversion(count:n,prefix:0,spacing:spacing,paced:true))
            precondition(!Session.permitsEarlyConversion(count:n,prefix:0,spacing:spacing,paced:false))
        }
        precondition(Session.permitsEarlyConversion(count:15,prefix:0,spacing:spacing,paced:false))
        precondition(!Session.permitsEarlyConversion(count:15,prefix:0,spacing:spacing,paced:true))
        precondition(!Session.permitsEarlyConversion(count:15,prefix:9,spacing:spacing,paced:true))
        precondition(!Session.permitsEarlyConversion(count:53,prefix:8,spacing:spacing,paced:true))
    }
    // At different cadences a later exact query requires a meaningful
    // amount of new evidence. It need not wait for the preceding response.
    precondition(!Session.permitsEarlyConversion(count:19,prefix:7,spacing:0.10,paced:true))
    precondition(Session.permitsEarlyConversion(count:20,prefix:7,spacing:0.10,paced:true))
    precondition(!Session.permitsEarlyConversion(count:20,prefix:7,spacing:0.05,paced:true))
    precondition(Session.permitsEarlyConversion(count:31,prefix:7,spacing:0.05,paced:true))
    for token in ["usb","wifi","dns","tcp","hdmi","mp3","jpg","pdf","ram","xlsx","sdk","tls"] {
        precondition(Session.containsTechnicalAbbreviation(token))
        precondition(Session.containsTechnicalAbbreviation(token+"jiu"))
        precondition(Session.containsTechnicalAbbreviation("zai"+token+"li"))
    }
    var prediction=PinyinForecast()
    prediction.add(["今天晚上吃什么","明天晚上吃什么","今天晚上吃饭","今天晚上XYZ"],for:"jintianwan")
    precondition(prediction.matches("jintianwanshangchishenme")==["今天晚上吃什么"])
    precondition(prediction.matches("jintianwanshang")==["今天晚上"])
    precondition(prediction.matches("jintianwanshangch")==nil)
    precondition(prediction.matches("mingtianwanshang")==nil)
    var competing=PinyinForecast()
    competing.add(["大家今天开会"],for:"dajia")
    competing.add(["大家今天开汇"],for:"dajiajintiankaihui",converted:true)
    precondition(competing.matches("dajiajintiankaihui")?.first=="大家今天开汇")
    competing.add(["今天开会"],for:"dajiajintiankaihui",converted:true)
    precondition(competing.matches("dajiajintiankaihui")?.count==2)
    var partial=PinyinForecast()
    partial.add(["我们今天开会"],for:"womenjintian")
    precondition(partial.blend("womenjintianqu",local:["我门今天去"])=="我们今天去")
    precondition(partial.blend("womenjintianqu",local:["我门今天笑"])==nil)
    precondition(partial.blend("womenjintianqu",local:["我们今天去"])==nil)
    precondition(partial.blend("womenjintianqu",local:["我们进天去"])==nil)
    precondition(PinyinForecast.protectsTerm(raw:"huodongyuedijieshu",local:"活动月底结束",alternative:"活动约定结束"))
    precondition(!PinyinForecast.protectsTerm(raw:"shuidehao",local:"水的好",alternative:"睡得好"))
    let opts=Options.shared
    let exact=ControlledReply(), lead=ControlledReply()
    let session=Session(assistant:exact,forecaster:lead)
    opts.autoPinyin=true; opts.key="fixture-only"
    defer{session.stop();opts.autoPinyin=false;opts.key="";opts.custom=""}
    var output=""
    session.onCommit={output += $0}
    func type(_ keys:String){
        for c in keys{
            let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,
                context:nil,characters:String(c),charactersIgnoringModifiers:String(c),isARepeat:false,
                keyCode:c==" " ? 49:0)!
            precondition(session.handle(e))
        }
    }
    func wait(_ sec:Double){RunLoop.main.run(until:Date().addingTimeInterval(sec))}
    type("jintianwan")
    wait(0.06)
    precondition(lead.rows.count==1 && lead.rows[0].0 == .anticipation && exact.rows.isEmpty)
    type("shangchi")
    lead.rows[0].2(["今天晚上吃什么。","明天晚上吃饭"])
    precondition(session.buffer.page.first=="今天晚上吃" && session.pinyinSource == .projected)
    type("shenme")
    precondition(session.buffer.page.first=="今天晚上吃什么" && session.pinyinSource == .projected)
    wait(0.32)
    precondition(exact.rows.count==1 && exact.rows[0].1=="jintianwanshangchishenme")
    exact.rows[0].2(["今天晚上吃什么？"])
    precondition(session.pinyinSource == .full && session.fullReplyReceived)
    type(" ")
    precondition(output=="今天晚上吃什么")
    type("jintianwanshangchishenme")
    precondition(session.pinyinSource == .reused && session.buffer.page.first==output)
    wait(0.32)
    precondition(exact.rows.count==1)
    session.stop()
    type("jintianwanshangchishenme")
    precondition(session.pinyinSource == .local)
    wait(0.32)
    let old=exact.rows.last!, prior=lead.rows.last!
    session.stop()
    type("nihaoshijie")
    let original=session.buffer.page
    old.2(["错误迟到结果"]);prior.2(["你好世界"])
    precondition(session.buffer.page==original && session.pinyinSource == .local)
    session.reset()
    let n=exact.rows.count
    opts.custom="nihaoshijie=本人短语"
    session.configure();type("nihaoshijie")
    wait(0.32)
    precondition(exact.rows.count==n && session.buffer.page.first=="本人短语")
    session.stop();opts.custom="";session.configure()
    type("wodemimashi");wait(0.32)
    precondition(exact.rows.count==n)
    session.stop();type("nihaoshijie");wait(0.32)
    precondition(exact.rows.count==n+1)
    let late=exact.rows.last!
    session.step(1)
    let chosen=session.buffer.selected
    late.2(["错误改选"])
    precondition(session.buffer.selected==chosen && !session.buffer.page.contains("错误改选"))
    session.stop();type("wozhebiandabukaiwenjian")
    wait(0.32)
    exact.rows.last!.2(["我这边打不开文件。"])
    precondition(session.buffer.page.first=="我这边打不开文件")
    session.stop()
    type("woyongPythonxiedaima")
    wait(0.32)
    precondition(exact.rows.last?.1=="woyongPythonxiedaima")
    exact.rows.last!.2(["我用python写代码！"])
    precondition(session.buffer.page.first=="我用 Python 写代码")
    // A whole syllable can launch before the confirmation key. Appending
    // letters retains the request, but only exact current replies may win.
    session.stop();type("jintianwanshang")
    let priorCalls=exact.rows.count
    wait(0.065)
    precondition(exact.rows.count==priorCalls+1 && exact.rows.last!.1=="jintianwanshang")
    let early=exact.rows.last!
    type("chishenme")
    wait(0.32)
    precondition(exact.rows.count==priorCalls+2 && exact.rows.last!.1=="jintianwanshangchishenme")
    exact.rows.last!.2(["今天晚上吃什么"])
    early.2(["今天晚伤"])
    precondition(session.fullReplyReceived && session.buffer.selectedText=="今天晚上吃什么")
    session.stop();type("jintianwanshang");wait(0.065)
    let obsolete=exact.rows.last!
    type("chi");let before=session.buffer.selectedText
    obsolete.2(["今夜请代写一篇文章"])
    precondition(session.buffer.selectedText==before && !session.fullReplyReceived)
    session.stop();type("jintianwanshang");wait(0.065)
    let afterCommit=exact.rows.last!
    type(" ");let sent=output
    afterCommit.2(["今天晚伤"])
    precondition(session.buffer.isEmpty && output==sent)
    // An on-time forecast can contain a plausible ending and still break
    // an earlier, well-supported word. Keep the rejected whole selectable.
    session.stop()
    let part="yongjiansuozengqian",rest="gshengchenglaihuidawenti"
    let beforeCall=exact.rows.count
    type(part);wait(0.065)
    precondition(exact.rows.count==beforeCall+1 && exact.rows.last!.1==part)
    let earlyTerm=exact.rows.last!
    type(rest)
    let high="用检索增强生成来回答问题",alt="用见索增强生成来回答问题"
    precondition(session.buffer.selectedText==high)
    earlyTerm.2(["用见索增强"])
    precondition(session.buffer.selectedText==high && session.pinyinSource == .local)
    precondition(!session.buffer.isGPTCandidate(high) && session.buffer.isGPTCandidate(alt))
    precondition(session.buffer.grid.contains(alt))
    type(" ")
    precondition(output.hasSuffix(high))
    session.stop()
    // Binding the prefix to the same complete reading must not block
    // legitimate corrections in the other direction.
    let improved=PinyinRanking.forecastOrder(["我们今天去"],raw:"womenjintianqu",
        local:["我门今天去"],context:"",blended:true)
    precondition(improved.first=="我们今天去")
    for blended in [false,true] {
        let row=PinyinRanking.forecastOrder([alt],raw:part+rest,local:[high],context:"",blended:blended)
        precondition(row==[high,alt])
    }
    precondition(PinyinRanking.forecastOrder([high],raw:part+rest,local:[alt],context:"",blended:true).first==high)
    print("Conflict checks passed for prefix, projection, alternate selection and correction")
    print("Verified prefix, exact response, cache, focus, cancellation, alias, mixed case and selection passed")
}
