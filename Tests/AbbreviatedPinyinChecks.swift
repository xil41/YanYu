import AppKit

@MainActor private final class AbbreviationReply:TextProviding {
    private(set) var calls=[(String,String,(Result<[String],Error>)->Void)]()
    var isBusy=false
    func cancel(){isBusy=false}
    func request(_ kind:TextAssist.TaskKind,input:String,keywords:[String],apiKey:String,
                 completion:@escaping(Result<[String],Error>)->Void) {
        preconditionFailure("Unexpected generic request in isolated keyboard check")
    }
    func requestPinyin(_ kind:TextAssist.TaskKind,input:String,context:String,keywords:[String],apiKey:String,
                       completion:@escaping(Result<[String],Error>)->Void) {
        preconditionFailure("Abbreviated input reached ordinary conversion or anticipation")
    }
    func requestAbbreviation(input:String,context:String,apiKey:String,
                             completion:@escaping(Result<[String],Error>)->Void) {
        precondition(apiKey=="offline-only")
        calls.append((input,context,completion));isBusy=true
    }
}

@MainActor func runAbbreviatedPinyinChecks() {
    let raw="wjtwshj", first="我今天卫生间",better="我今天晚上回家"
    precondition(PinyinForecast.matchesAbbreviation("xmdx","厦门大学"))
    precondition(PinyinForecast.matchesAbbreviation("yhk","银行卡"))
    precondition(PinyinForecast.matchesAbbreviation(raw,first))
    precondition(PinyinForecast.matchesAbbreviation(raw,better))
    precondition(PinyinForecast.matchesAbbreviation("wjtwsjiudianhuijia","我今天晚上九点回家"))
    precondition(PinyinForecast.matchesAbbreviation("zhguoren","中国人"))
    precondition(!PinyinForecast.matchesAbbreviation("wjtwsh",better))
    precondition(!PinyinForecast.matchesAbbreviation("wjtwshjz",better))
    precondition(!PinyinForecast.matchesAbbreviation("wjtws-hj",better))
    precondition(PinyinRanking.abbreviations(raw:raw,local:first,suggestions:["我明天回家",better,"英文 API"],protected:false)==[better])
    precondition(PinyinRanking.abbreviations(raw:raw,local:first,suggestions:[better],protected:true).isEmpty)
    precondition(PinyinRanking.abbreviations(raw:"wbxq",local:"我不想去",suggestions:["我爸想去"],protected:false).isEmpty)
    precondition(PinyinRanking.abbreviations(raw:"wxmyj",local:"我想买一斤",suggestions:["我想买衣巾"],protected:false).isEmpty)
    precondition(PinyinRanking.abbreviations(raw:"zzbb",local:"作者辨别",suggestions:["坐这边吧"],protected:false)==["坐这边吧"])
    precondition(PinyinRanking.preservesMeaning("特别想去","他本想去"))
    precondition(PinyinRanking.preservesMeaning("请辨别差别","请判断区别"))
    precondition(!PinyinRanking.preservesMeaning("你别走","你慢走"))
    precondition(!PinyinRanking.preservesMeaning("别忘了","不要了"))
    precondition(!PinyinRanking.preservesMeaning("小区别停车","小区可停车"))
    precondition(!PinyinRanking.preservesMeaning("别说别去","别说要去"))
    precondition(!PinyinRanking.preservesMeaning("我不想买","我想不买"))
    precondition(!PinyinRanking.preservesMeaning("明天十点开会","明天四点开会"))
    precondition(PinyinRanking.rank(raw:"zuozhebianba",local:["作者辨别"],suggestions:["坐这边吧"],keywords:[],protected:false,automatic:true).first=="坐这边吧")
    precondition(PinyinRanking.rank(raw:"jintianbielai",local:["今天别来"],suggestions:["今天不来"],keywords:[],protected:false,automatic:true).first=="今天别来")
    precondition(PinyinRanking.preservesMeaning("是什么","是神么"))
    precondition(!PinyinRanking.preservesMeaning("明天３点","明天４点"))
    for sample in ["woyongusbjieshangle","zhefenppthaiyaogaima","nihaopdf","qiehuanvpn","yonghdmilianjie"] {
        precondition(Session.containsTechnicalAbbreviation(sample))
    }
    precondition(!Session.containsTechnicalAbbreviation(raw))
    let model=CorrectionModel()
    precondition(model.setEnabled(true))
    precondition(model.observeAbbreviated(raw:raw,local:first,corrected:better,preceding:"今晚"))
    precondition(model.abbreviatedSuggestion(raw:raw,local:first,preceding:"今晚")==better)
    precondition(model.abbreviatedSuggestion(raw:raw,local:first,preceding:"明晚")==nil)
    precondition(model.count==0 && model.clear())
    precondition(model.abbreviatedSuggestion(raw:raw,local:first,preceding:"今晚")==nil)
    exerciseAbbreviatedSession(raw:"wjtxqsf",better:"我今天想去书房",model:model)
}

@MainActor private func exerciseAbbreviatedSession(raw:String,better:String,model:CorrectionModel) {
    precondition(PinyinForecast.matchesAbbreviation(raw,better))
    let opts=Options.shared
    precondition(!opts.abbreviatedPinyin && !opts.online)
    let post=AbbreviationReply(),assist=AbbreviationReply(),lead=AbbreviationReply()
    let session=Session(assistant:assist,forecaster:lead,tutor:post,corrections:model)
    opts.autoPinyin=true;opts.key="offline-only"
    defer {session.stop();opts.autoPinyin=false;opts.abbreviatedPinyin=false;opts.key=""}
    func type(_ s:String) {
        for ch in s {
            let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,
               context:nil,characters:String(ch),charactersIgnoringModifiers:String(ch),isARepeat:false,keyCode:ch==" " ? 49:0)!
            precondition(session.handle(e))
        }
    }
    func wait(){RunLoop.main.run(until:Date().addingTimeInterval(0.28))}
    type(raw);wait()
    precondition(assist.calls.isEmpty && lead.calls.isEmpty && post.calls.isEmpty)
    // Pause on a mixed prefix above the ordinary eight-letter threshold,
    // extend it, then commit while background learning is enabled.
    session.reset()
    type("wjtwsjiudian")
    precondition(session.buffer.abbreviatedForAI)
    wait()
    type("huijia")
    precondition(session.buffer.abbreviatedForAI)
    wait()
    type(" ")
    wait()
    precondition(session.buffer.isEmpty && assist.calls.isEmpty && lead.calls.isEmpty && post.calls.isEmpty)
    // An IMK focus check can re-enter settings just before dispatch.
    session.reset();opts.abbreviatedPinyin=true
    session.canAccept={opts.abbreviatedPinyin=false;return true}
    type(raw);wait()
    precondition(!opts.abbreviatedPinyin && assist.calls.isEmpty && lead.calls.isEmpty)
    session.canAccept={true}
    type(" ");wait()
    precondition(post.calls.isEmpty)
    session.reset();opts.abbreviatedPinyin=true
    session.allowNetwork=false
    type(raw);wait()
    precondition(assist.calls.isEmpty && lead.calls.isEmpty && post.calls.isEmpty)
    session.stop()
    session.allowNetwork=true
    // A compressed reading containing a private marker
    // must stay local, including while learning is enabled.
    type("wdeshji")
    precondition(session.buffer.selectedText.contains("手机"))
    wait()
    type(" ")
    wait()
    precondition(assist.calls.isEmpty && post.calls.isEmpty && lead.calls.isEmpty)
    session.stop()
    var committed=[String]()
    session.onCommit={committed.append($0)}
    type(raw)
    let old=session.buffer.selectedText
    wait()
    precondition(assist.calls.count==1 && lead.calls.isEmpty && post.calls.isEmpty)
    precondition(assist.calls[0].0==raw && assist.calls[0].1.isEmpty)
    type(" ")
    precondition(committed==[old] && session.buffer.isEmpty)
    // An in-flight correction changes ownership on Space. A late callback
    // cannot write into the next editor or submit a second request.
    assist.isBusy=false
    assist.calls[0].2(.success([better]))
    precondition(committed==[old] && session.buffer.isEmpty && post.calls.isEmpty)
    session.reset()
    type(raw)
    if old != better {
        precondition(session.buffer.selectedText==better && session.pinyinSource == .reused)
    }
    session.stop()
    precondition(model.clear())
    let right=AbbreviationReply(),left=AbbreviationReply(),again=AbbreviationReply()
    let quick=Session(assistant:left,forecaster:again,tutor:right,corrections:model)
    quick.onCommit={committed.append($0)}
    for ch in raw+" " {
        let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,
            context:nil,characters:String(ch),charactersIgnoringModifiers:String(ch),isARepeat:false,keyCode:ch==" " ? 49:0)!
        precondition(quick.handle(e))
    }
    wait()
    precondition(left.calls.isEmpty && again.calls.isEmpty && right.calls.count==1 && committed.count==2)
    opts.abbreviatedPinyin=false
    right.calls[0].2(.success([better]))
    precondition(model.abbreviatedSuggestion(raw:raw,local:old,preceding:"")==nil && committed.count==2)
    quick.stop()

    // Invalidate after the editor has received the commit, before the
    // queued checks run. No reading of a new buffer may widen this grant.
    let initialShare=opts.sharePinyinContext
    let initialTerms=opts.terms
    defer {opts.sharePinyinContext=initialShare;opts.terms=initialTerms}
    func send(_ query:String,to editor:Session) {
        for ch in query {
            let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,
                context:nil,characters:String(ch),charactersIgnoringModifiers:String(ch),isARepeat:false,keyCode:ch==" " ? 49:0)!
            precondition(editor.handle(e))
        }
    }
    func drain() {
        var finished=false
        DispatchQueue.main.async {finished=true}
        let until=Date().addingTimeInterval(0.3)
        while !finished && Date()<until {RunLoop.main.run(until:Date().addingTimeInterval(0.001))}
        precondition(finished)
    }
    for trial in 0...11 {
        opts.key="offline-only";opts.terms=initialTerms
        opts.abbreviatedPinyin=true;opts.sharePinyinContext=true
        let lesson=AbbreviationReply(),pendingModel=CorrectionModel()
        precondition(pendingModel.setEnabled(true))
        let editor=Session(assistant:AbbreviationReply(),forecaster:AbbreviationReply(),tutor:lesson,corrections:pendingModel)
        var output=[String]()
        editor.onCommit={output.append($0)}
        editor.buffer.remember("今晚")
        if trial==11 {opts.terms=raw}
        send(raw+" ",to:editor)
        precondition(output.count==1 && lesson.calls.isEmpty && editor.buffer.isEmpty)
        switch trial {
        case 0:
            send("nihao",to:editor)
        case 1: editor.stop()
        case 2: editor.allowNetwork=false;editor.allowNetwork=true
        case 3: opts.key="changed";opts.key="offline-only"
        case 4: opts.sharePinyinContext=false;opts.sharePinyinContext=true
        case 5: opts.abbreviatedPinyin=false;opts.abbreviatedPinyin=true
        case 6: precondition(pendingModel.clear())
        case 7: editor.buffer.aliases=[raw:"别名"]
        case 8: editor.canAccept={false}
        case 9: editor.canAccept={ [weak editor] in editor?.reset();return true }
        case 10: editor.buffer.corrections=CorrectionModel()
        default: break
        }
        drain()
        if trial==0 {
            precondition(lesson.calls.count==1 && lesson.calls[0].0==raw && lesson.calls[0].1=="今晚")
            let stable=editor.buffer.page
            opts.terms="another term"
            lesson.calls[0].2(.success([better]))
            precondition(output.count==1 && editor.buffer.page==stable)
            precondition(pendingModel.abbreviatedSuggestion(raw:raw,local:output[0],preceding:"今晚")==nil)
        } else {precondition(lesson.calls.isEmpty,"Unexpected lesson in invalidation trial \(trial)")}
        editor.stop()
    }
    print("Post-commit abbreviation validation, frozen context, authorization and reentry checks passed")
}
