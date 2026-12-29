import Foundation

func runSpokenEditChecks() {
    typealias Outcome = SpokenEdits.Outcome
    let samples: [(String,String,Outcome)] = [
        ("第一句。第二句，啊不对。", "", .draft("第一句。")),
        ("第一句。第二句，撤销上一句。", "", .draft("第一句。")),
        ("第一句。第二句啊不对", "", .draft("第一句。")),
        ("明天下午三点开会啊不对是四点", "", .draft("明天下午四点开会。")),
        ("用 NLO 不对 NNLO 计算", "", .draft("用 NNLO 计算。")),
        ("啊不对，周四下午", "周三下午开会。", .draft("周四下午开会。")),
        ("啊不对周四下午", "周三下午开会。", .draft("周四下午开会。")),
        ("周三开会，把周三换成周五。", "", .draft("周五开会。")),
        ("撤销。", "保留。", .undo), ("撤销上次修改", "", .undo), ("Undo!", "", .undo),
        ("恢复", "", .redo), ("重做。", "", .redo), ("REDO", "", .redo),
        ("全部不要了", "旧内容。", .discard), ("清空草稿", "", .discard),
        ("撤销上一句", "第一句。第二句。", .draft("第一句。")),
        ("刚才那句不要了", "第一句。第二句", .draft("第一句。")),
        ("删除上一句", "第一次。预估 3.14 GeV。", .draft("第一次。")),
        ("删除上一句", "第一句。见 Fig. 2 和 U.S. 数据。", .draft("第一句。")),
        ("啊不对", "周三见。", .discard), ("啊，不对。", "甲。乙。", .draft("甲。")),
        ("明天下午三点开会，啊不对，是四点", "", .draft("明天下午四点开会。")),
        ("用 NLO，不对，NNLO 计算", "", .draft("用 NNLO 计算。")),
        ("啊不对，改成周四", "请记下来。周三下午开会。", .draft("请记下来。周四下午开会。")),
        ("啊不对，是十点半。", "明天九点半见面。", .draft("明天十点半见面。")),
        ("不对，是九点。", "上午八点至下午两点开会。", .uncertain),
        ("把 A 改成 B。", "使用 A 方法。", .draft("使用 B 方法。")),
        ("把王老师换成李老师", "请王老师发言。", .draft("请李老师发言。")),
        ("把 0.05 改成 0.5", "误差为 0.05 GeV。", .draft("误差为 0.5 GeV。")),
        ("把 5 改成 4", "误差为 0.05 GeV。", .uncertain),
        ("把 NLO 改成 LO", "使用 NNLO。", .uncertain),
        ("把甲换成丙", "甲和甲。", .uncertain),
        ("把 A 改成 B", "没有目标。", .uncertain),
        ("不对，改成周四", "我没定时间。", .uncertain),
        ("继续核对。", "第一句。", .draft("第一句。继续核对。")),
        ("world.", "Hello", .draft("Hello world."))
    ]
    for (speech,previous,expected) in samples {
        let result = SpokenEdits.parse(speech,previous:previous)
        precondition(result == expected, "\(speech) -> \(result), expected \(expected)")
    }
    for text in ["“撤销”", "撤销？", "这个算法不对。", "他说，撤销上一句。", "把周三改成周五吗？", "他问能不能撤销。", "为什么这个结果不对，是因为误差吗？",
                 "不要把 0.05 改成 0.5。", "这个方案不对。", "请解释“删除上一句”。",
                 "讲一讲撤销与恢复的区别。", "别清空草稿。", "这不是撤销。", "旧值为 2.4 MeV。",
                 "我说，啊不对，改成周五。"] {
        precondition(SpokenEdits.parse(text,previous:"周三。") == .draft("周三。"+text))
    }
}
