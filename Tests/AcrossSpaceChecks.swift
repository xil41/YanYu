import AppKit
@MainActor private final class ContextProbe:TextProviding {
    var sent=[(TextAssist.TaskKind,String,String)]()
    var isBusy=false
    var reply: ((Result<[String],Error>)->Void)?
    func cancel() {isBusy=false;reply=nil}
    func request(_ kind:TextAssist.TaskKind,input:String,keywords:[String],apiKey:String,
                 completion:@escaping(Result<[String],Error>)->Void) {
        preconditionFailure("A pinyin request bypassed the context guard")
    }
    func requestPinyin(_ kind:TextAssist.TaskKind,input:String,context:String,keywords:[String],apiKey:String,
                       completion:@escaping(Result<[String],Error>)->Void) {
        precondition((kind == .pinyin || kind == .anticipation) && apiKey=="test-only")
        sent.append((kind,input,context));reply=completion;isBusy=true
    }
}
@MainActor func runAcrossSpaceChecks(){
    let opts=Options.shared
    precondition(!opts.online && !opts.autoPinyin)
    let exact=ContextProbe(),forecast=ContextProbe(),post=ContextProbe(),learned=CorrectionModel()
    let s=Session(assistant:exact,forecaster:forecast,tutor:post,corrections:learned)
    var committed=[String]()
    s.onCommit={committed.append($0)}
    func type(_ letters:String){
        for ch in letters{
            let code:UInt16=ch==" " ? 49:0
            let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,
                                   characters:String(ch),charactersIgnoringModifiers:String(ch),isARepeat:false,keyCode:code)!
            let actualSpace=code==49 && s.buffer.isEmpty
            precondition(s.handle(e) != actualSpace)
        }
    }
    func wait(_ seconds:Double=0.3){RunLoop.main.run(until:Date().addingTimeInterval(seconds))}
    defer {s.stop();opts.autoPinyin=false;opts.sharePinyinContext=false;opts.key=""}
    type("tianqi  yujing ")
    precondition(committed==["天气","预警"] && s.buffer.priorText=="天气 预警")
    precondition(s.buffer.localHistory=="天气预警")
    type(".")
    precondition(!s.buffer.hasContext)
    s.reset()
    s.buffer.remember("输入法");type(" ");s.buffer.remember("分词");type("  ");type("yujing")
    precondition(s.buffer.page.first=="语境")
    s.reset()
    let source="liangtiaoquxianmeiyoujiaodian"
    precondition(learned.setEnabled(true))
    precondition(learned.observe(raw:source,local:"两条曲线没有焦点",corrected:"两条曲线没有交点"))
    s.buffer.remember("两条曲线");s.buffer.remember("没有");type(" jiaodian")
    precondition(s.buffer.page.first=="交点")
    s.reset()
    var ctx=CommitContext()
    ctx.record(String(repeating:"是",count:54)+"天气")
    precondition(ctx.tail.count==40 && ctx.transmitted.count==40)
    ctx.record("密");ctx.space();ctx.record("码");ctx.record("保密")
    precondition(ctx.transmitted.isEmpty && ctx.isEmpty)
    ctx.record("。重来")
    precondition(ctx.transmitted=="重来")
    precondition(CommitContext.exportable("我的验 证码").isEmpty && CommitContext.exportable("中文123").isEmpty)
    for spell in ["suzi","shuizi","shuzj","shuiz"] {
        s.reset()
        s.buffer.remember("先核对数字");type(" ");type(spell)
        precondition(s.buffer.page.contains("数字"),"\(spell) \(s.buffer.page)")
    }
    s.reset()
    opts.autoPinyin=true;opts.sharePinyinContext=true;opts.key="test-only"
    s.buffer.remember("我们准备");type(" ");type("jintianwanshangchishenme")
    wait()
    precondition(exact.sent.count==1 && forecast.sent.count==1)
    precondition(exact.sent.last?.2=="我们准备 " && forecast.sent.last?.2=="我们准备 ")
    let late=exact.reply
    s.reset();late?(.success(["过期的内容"]))
    precondition(s.buffer.isEmpty && !s.buffer.hasContext)
    s.buffer.remember("两条曲线")
    type("meiyoujiaodian ")
    wait(0.08)
    precondition(post.sent.isEmpty) // four Hanzi, below the background minimum
    s.reset()
    s.buffer.remember("今天安排")
    type("jintianwanshangchishenme ")
    wait(0.08)
    precondition(post.sent.count==1 && post.sent[0].2=="今天安排" && post.sent[0].1=="jintianwanshangchishenme")
    s.reset()
    s.buffer.remember("科研");type("jintianwanshangchishenme")
    s.requestHelp()
    precondition(exact.sent.last?.2=="科研")
    s.reset()
    opts.sharePinyinContext=false
    s.buffer.remember("私有内容");type("jintianwanshangchishenme");wait()
    precondition(exact.sent.last?.2=="" && forecast.sent.last?.2=="")
    s.reset()
    let initial=exact.sent.count
    s.buffer.remember("航班");type("jipao");wait()
    precondition(exact.sent.count==initial)
    s.reset();opts.sharePinyinContext=true
    type("jipao");wait()
    precondition(exact.sent.count==initial)
    s.reset();s.buffer.remember("航班");type("  jipao");wait(0.36)
    precondition(exact.sent.count==initial+1 && exact.sent.last?.1=="jipao" && exact.sent.last?.2=="航班  ")
    let outdated=exact.reply
    type("ma");wait(0.36)
    precondition(exact.sent.count==initial+1)
    outdated?(.success(["错误旧回复"]))
    precondition(!s.buffer.page.contains("错误旧回复"))
    s.reset();s.buffer.remember("出差");type("jipao ");wait(0.35)
    precondition(exact.sent.count==initial+1 && s.buffer.isEmpty)
    s.reset();s.buffer.remember("测试");type("mima");wait(0.35)
    precondition(exact.sent.count==initial+1)
    s.reset();s.buffer.remember("请检查收件");type("youxian");wait(0.36)
    precondition(exact.sent.count==initial+2)
    exact.reply?(.success(["邮件"]))
    precondition(s.buffer.selectedText=="邮件")
    s.reset();s.buffer.remember("该车正在续");type("baoxiang");wait(0.36)
    exact.reply?(.success(["保险"]))
    precondition(s.buffer.selectedText=="保险" && s.buffer.canCommitSelection)
    s.reset();opts.sharePinyinContext=false
    s.allowNetwork=false;let calls=exact.sent.count
    type("tianqi yujing ");wait()
    precondition(exact.sent.count==calls && !s.buffer.hasContext)
    var cache=RecentPinyin()
    cache.remember("jiaodian",as:"交点",context:"直线")
    precondition(cache.lookup("jiaodian",context:"直线")=="交点" && cache.lookup("jiaodian",context:"相机")==nil)
    precondition(cache.covers("jiaodian") && cache.covers("jiaod",prefix:true))
    print("Across-space context, physical Space passthrough, local re-ranking, corrections, network snapshots and privacy passed")
}
