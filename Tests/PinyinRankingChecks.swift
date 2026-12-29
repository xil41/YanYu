// These checks use no API or test corpus.
func runPinyinRankingChecks() {
    func rank(_ raw:String,_ first:String,_ items:[String],
              automatic:Bool=true, protected:Bool=false) -> [String] {
        PinyinRanking.rank(raw:raw,local:[first],suggestions:items,keywords:["NumPy","QED"],
                           protected:protected,automatic:automatic)
    }
    let keys = "womenmingtianjian"
    precondition(rank(keys,"我们明天件",["我们明天见！","我们明天见。","我们明天见"]) == ["我们明天见"])
    precondition(rank(keys,"我们明天件",["我们明天见。"],protected:true).first == "我们明天件")
    precondition(rank(keys,"我们明天件",["我们明天见。"],automatic:false,protected:true).first == "我们明天见")
    precondition(rank("shijie","视界",["世界"]) == ["视界","世界"])
    precondition(rank("shijie","视界",["世界"],automatic:false) == ["世界"])
    precondition(rank("wcj","文件夹",["我参加"]).first == "文件夹")
    precondition(rank("wobucanjia","我不参加",["我参加！"]).first == "我不参加")
    precondition(rank("qingjiaozhizhiduwu","请交纸质读物",["请交读物"]).first == "请交纸质读物")
    precondition(rank("huiyigaidaohoutian","会议改到后天",["会议改后天"]).first == "会议改到后天")
    precondition(rank("jisuantijizhi","计算体积值",["计算体积值？ ！"]) == ["计算体积值"])
    precondition(rank("changewenjian","唱歌文件",["唱歌，文件。"]).first == "唱歌文件")
    precondition(rank("chakanPDF","查看 PDF",["查看pdf。"]) == ["查看 PDF"])
    precondition(rank("jianyongNumPyjisuan","建议用 NumPy 计算",["建议用numpy计算。"]) == ["建议用 NumPy 计算"])
    precondition(rank("woyongnumpy","我用新方法",["我用numpy"],automatic:false).first == "我用 NumPy")
    precondition(rank("wozaiAPIceshi","我在 API 测试",["我在api测试？"]) == ["我在 API 测试"])
    precondition(rank("shiyongsourcecode","使用 source code",["使用sourcecode。"]) == ["使用 source code"])
    precondition(rank("shiyongsource code","使用 source code",["使用sourcecode。"]) == ["使用 source code"])
    precondition(rank("sourcecode","source code",["源码"]).isEmpty)
    precondition(rank("dakaiPyCharm","打开 PyCharm",["打开 Pycharm。","打开开发环境"]) == ["打开 PyCharm"])
    precondition(rank("shiyongQCD","使用 QCD",["使用QED","使用量子色动力学"]).isEmpty)
    precondition(rank("gengxinGPT-6.1","更新 GPT-6.1",["更新GPT-6.1！","更新GPT-61","更新GPT6.1"]) == ["更新 GPT-6.1"])
    precondition(rank("jianqu0.05","减去0.05",["减去0.05。","减去00.5","减去-0.05"]) == ["减去0.05"])
    precondition(rank("liangjianshi","两件事",["多2件事"]).isEmpty)
    precondition(rank(keys,"我们明天件",["","。","我们\n明天见","我们明天见"]).isEmpty)
    precondition(rank(keys,"我们明天件",["我们\u{202e}明天见"]).isEmpty)
}
