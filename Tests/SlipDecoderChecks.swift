import Foundation

@MainActor func runSlipDecoderChecks() {
    let engine=PinyinEngine()
    let history=TypoHistory()
    let item=Composition(engine:engine)
    item.typoHistory=history
    func enter(_ keys:String,after left:String="") {
        item.cancel()
        item.clearContext()
        if !left.isEmpty {item.remember(left);item.rememberSpace()}
        for c in keys {item.type(c)}
        precondition(item.marked==keys && item.raw==keys)
    }
    precondition(SlipGraph.shared != nil)
    precondition(engine.isFullPinyin(Array("jipao".utf8)))
    enter("jipao",after:"航班")
    precondition(item.selectedText=="机票" && item.page.contains("机炮"))
    precondition(item.choose()=="机票" && history.count==0)
    enter("jipao",after:"枪械")
    precondition(item.choose()=="机炮")
    enter("jipao",after:"请预订")
    precondition(item.selectedText=="机票")
    precondition(item.literal()=="jipao" && history.count==0)
    enter("jipao",after:"航班")
    let before=item.page
    item.backspace()
    item.type("o")
    precondition(item.page==before)
    item.move(-2);item.type("i")
    precondition(item.raw=="jipiao")
    item.backspace()
    item.move(2)
    item.type("x");item.backspace()
    precondition(item.page==before)
    precondition(item.choose(item.page.firstIndex(of:"机炮")!)=="机炮")
    let omission=Slip(kind:.omit,typed:0,intended:105)
    precondition(history.bonus(omission)<0)
    item.resetLearning()
    enter("jipao",after:"航班")
    precondition(item.choose(0)=="机票" && history.bonus(omission)>0)
    enter("jipao",after:"枪械")
    precondition(item.selectedText=="机炮")
    item.allowLearning=false
    enter("jipao",after:"航班")
    precondition(item.repairs.first?.boost==0)
    item.allowLearning=true
    let rev=history.revision
    enter("jipao",after:"航班")
    precondition(item.repairs.first?.boost==history.bonus(omission))
    item.aliases=["jipao":"测试别名"]
    precondition(item.selectedText=="测试别名" && item.repairs.isEmpty)
    item.aliases=[:]
    enter("computer use");precondition(item.repairs.isEmpty)
    enter("abc123");precondition(item.repairs.isEmpty)
    enter("xi'an");precondition(item.repairs.isEmpty)
    enter("woxiangdingjipao")
    precondition(item.selectedText=="我想订机票" && item.page.contains("我想订机炮"))
    enter("guangdeyansheyuzheshe");precondition(item.selectedText=="光的衍射与折射")
    enter("jintiantianqihenhao");precondition(item.selectedText=="今天天气很好")
    enter("shujujiegouyoudianyisi");precondition(item.selectedText=="数据结构有点意思")
    enter("fejchangganxie");precondition(item.selectedText=="非常感谢")
    enter("jintain");precondition(item.selectedText=="今天")
    enter("jintiam");precondition(item.selectedText=="今天")
    enter("jipao",after:"航空")
    precondition(!item.corroborates("开会",withPrevious:true))
    precondition(history.revision==rev)
    // No cached sentence or error evidence can survive a changed left edge.
    let decoder=SentenceDecoder(),keys=Array("jipao".utf8)
    func guess(_ left:String)->[String] {
        decoder.repairs(keys,previous:SentenceDecoder.boundary(left),topics:SentenceDecoder.topicMask(left),
                        fields:SemanticFields.context(left),history:history).map(\.text)
    }
    let one=guess("航班")
    _=guess("服装")
    precondition(one.first=="机票" && one==guess("航班"))
    precondition(decoder.repairs(Array(repeating:97,count:97),previous:0,topics:0,fields:0,history:nil).isEmpty)
    precondition(decoder.repairs([65,67,69,70],previous:0,topics:0,fields:0,history:nil).isEmpty)
    // Incidental lowercase substrings and syllable-final transpositions must
    // not force a literal English token. The user's keys remain reversible.
    item.typoHistory=nil
    for (typed,wanted) in [
        ("laopengyou","老朋友"),("woqulaopengyoujia","我去老朋友家"),
        ("woyoudianloufeng","我有点漏风"),("keyibagnwo","可以帮我"),
        ("haopengyuo","好朋友"),("meiyo","没有"),("jintinwanshang","今天晚上")
    ] {
        enter(typed)
        precondition(item.selectedText==wanted && item.canCommitSelection,typed)
        let page=item.page
        item.backspace()
        item.type(typed.last!)
        precondition(item.page==page && item.literal()==typed)
        enter(typed)
        precondition(!item.continueEnglish() && item.choose()==wanted,typed)
    }
    for (keys,wanted) in [("woyongcomputerusejiancha","我用 computer use 检查"),
                          ("dakaimainde","打开 main 的"),("woyongpythonxiedaima","我用 Python 写代码")] {
        enter(keys)
        precondition(item.selectedText==wanted && !item.continueEnglish() && item.choose()==wanted)
    }
    for keys in ["woyongmain","woyongAPI","inputmethod","woyonggithub","woyongopenai"] {
        enter(keys)
        precondition(item.continueEnglish() && item.raw==keys+" " && item.repairs.isEmpty)
        item.backspace()
        precondition(item.literal()==keys)
    }
    item.aliases=["laopengyou":"个人短语"]
    enter("laopengyou")
    precondition(item.selectedText=="个人短语" && item.repairs.isEmpty)
    print("Joint spelling, legal alternatives, opposite contexts, undo, safety and feedback passed")
}
