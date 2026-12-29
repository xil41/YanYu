import Foundation

func runWholeWordChecks() {
    let input=PinyinEngine()
    func enter(_ raw:String,_ prior:String="")->Composition {
        let c=Composition(engine:input)
        if !prior.isEmpty { c.remember(prior);c.rememberSpace() }
        for ch in raw {c.type(ch)}
        precondition(c.raw==raw && Set(c.grid).count==c.grid.count)
        return c
    }
    precondition(RareWords.lookup("xiyiy").tail?.text=="洗衣液")
    precondition(RareWords.lookup("niha").tail?.text=="你好")
    precondition(RareWords.lookup("zhonggu").exact?.text=="中古")
    precondition(RareWords.lookup("zhonggu").tail?.text=="中国")
    for raw in ["", "a", "w'o", "a-b", "Ⓐ",String(repeating:"a",count:21)] {
        let v=RareWords.lookup(raw)
        precondition(v.tail==nil && v.exact==nil)
    }
    precondition(enter("zhonggu").choose()=="中古")
    precondition(enter("niha").choose()=="你好")
    precondition(enter("xiyiy").choose()=="洗衣液")
    let item=enter("xiyiy")
    item.backspace();item.type("y")
    precondition(item.selectedText=="洗衣液")
    item.aliases=["xiyiy":"自定义"]
    precondition(item.choose()=="自定义")
    precondition(enter("zhongguo").choose()=="中国")
    precondition(enter("bush").continueEnglish())
    precondition(enter("dian","这家").choose()=="店")
    let key="mishidataotuo"
    func result(_ raw:String, _ local:String,_ cloud:String,_ terms:[String]=[])->String? {
        PinyinRanking.rank(raw:raw,local:[local],suggestions:[cloud],
            keywords:terms,protected:false,automatic:false).first
    }
    precondition(result(key,"米是 data 哦拖","密室大逃脱")=="密室大逃脱")
    precondition(result("mishiDataotuo","米是 Data 哦拖","密室大逃脱")==nil)
    precondition(result(key,"米是 data 哦拖","密室大逃脱",["DATA"])==nil)
    precondition(result("woyongdatafenxi","我用 data 分析","我用大数据分析")==nil)
    let verified=PinyinRanking.rank(raw:"womingtiandao",local:["我明天到","我明天道"],
            suggestions:["明天送货上门","我明天到"],keywords:[],protected:false,automatic:true)
    precondition(verified.first=="我明天到")
    print("Exact term, incomplete spelling, undo, personal priority, English and GPT checks passed")
}
