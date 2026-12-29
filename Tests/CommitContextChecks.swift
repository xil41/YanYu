import Foundation

func runCommitContextChecks() {
    var ctx=CommitContext()
    func candidates(_ raw:String,_ values:[String])->[PinyinCandidate] {
        values.map{PinyinCandidate(text:$0,consumed:raw.utf8.count)}
    }
    func choice(_ raw:String,_ values:[String])->String {
        values[ctx.preferred(raw:raw,choices:candidates(raw,values)) ?? 0]
    }
    ctx.record("跨")
    precondition(choice("ci",["次","此","词"])=="词")
    ctx.record("词")
    precondition(choice("yujing",["预警","语境"])=="语境")
    ctx.record("还会影响后面的")
    precondition(choice("yujing",["预警","语境"])=="语境")
    ctx.record("。天气")
    precondition(choice("yujing",["语境","预警"])=="预警")
    ctx.record("！")
    precondition(ctx.isEmpty)
    let pairs = [
        ("输入法","ci","次","词"),("下","ci","词","次"),
        ("我还没","shoudao","受到","收到"),("很容易","shoudao","收到","受到"),
        ("这个公式","fuhao","富豪","符号"),("负数前面的","fuhao","符号","负号"),
        ("今天早上","jiudian","酒店","九点"),("预订","jiudian","九点","酒店"),
        ("一会儿","zai","在","再"),("放","zai","再","在"),("回","lai","赖","来"),
        ("数据还需要","nihe","你和","拟合")
    ]
    for (context,raw,before,expected) in pairs {
        ctx.reset()
        ctx.record(context)
        precondition(choice(raw,[before,expected])==expected)
        precondition(choice(raw,[before,"其他"])==before)
        let partial = [PinyinCandidate(text:before,consumed:raw.count),PinyinCandidate(text:expected,consumed:1)]
        precondition(ctx.preferred(raw:raw,choices:partial)==nil)
    }
    ctx.record(String(repeating:"文",count:100))
    precondition(ctx.tail.count==40)
    for s in ["密钥","abc","我123","\n","。","验证码"] {
        ctx.record("这段话")
        ctx.record(s)
        precondition(ctx.isEmpty)
    }
    print("Local cross-commit context checks passed")
}
