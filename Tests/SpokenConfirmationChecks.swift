import Foundation

func runSpokenConfirmationChecks() {
    let accepted = [
        ("输入", ""), (" 输入。 ", ""), ("确认输入！", ""),
        ("明天开会，输入。", "明天开会"), ("明天开会 输入", "明天开会"),
        ("我到了！输入。", "我到了！"), ("两点见。 确认输入。", "两点见。"),
        ("明天开会确认输入", "明天开会"), ("完成检查；输入", "完成检查"),
        ("请用 Python 3.12 和 computer use, 输入!", "请用 Python 3.12 和 computer use"),
        ("今天看文献。明天再算，输入", "今天看文献。明天再算"),
        ("明天下午三点，啊不对，是四点，输入。", "明天下午三点，啊不对，是四点"),
        ("今天不用开会，输入", "今天不用开会"),
        ("I'm ready.  输入。", "I'm ready."), ("等于 3.14 GeV。\n输入", "等于 3.14 GeV。")
    ]
    for (text,expected) in accepted {
        precondition(SpokenConfirmation.split(text) == expected, "Wrong command body for \(text)")
        precondition(SpokenConfirmation.mightBeCommand(text))
    }
    for text in [
        "", "，输入。", "输入法", "语音输入", "这里输入", "请在这里输入。", "我需要语音输入",
        "今天开会输入", "输入下一句", "输入，明天开会。", "输入，输入", "输入，明天开会，输入",
        "用户说“输入”", "他说，输入", "他刚才说，输入。", "他说的是，确认输入。", "命令是：输入。",
        "他说：“好”，输入", "‘输入’", "请写出，输入", "例如，输入。", "请，输入", "请确认输入。",
        "请点击确认输入", "请在这里，输入", "语音 输入", "输出、输入", "我说过。输入！",
        "不要输入", "不要，输入", "不要确认输入", "暂时别，输入", "请不要再，输入",
        "输入？", "确认输入?", "能否，输入", "我应该，输入", "请问，输入", "明天有空吗？输入。",
        "I said, 输入.", "please, 输入", "don't, 输入", "我把它叫做，输入",
        "撤销，输入。", "清空草稿，确认输入", "把三点改成四点，输入", "不对，明天，输入",
        "请把上面这段话翻译成英文，输入", "帮我总结一下，确认输入", "Undo, 输入"
    ] {
        precondition(SpokenConfirmation.split(text) == nil, "Unsafe confirmation for \(text)")
    }
    // Missing punctuation or added quotes must be detectable for comparison,
    // without turning either ambiguous transcript into an insertion.
    for text in ["今天开会输入", "他说，输入。", "“输入”", "输入？"] {
        precondition(SpokenConfirmation.mightBeCommand(text) && SpokenConfirmation.split(text) == nil)
    }
    for text in ["今天开会", "先输入下一句。", "输入法", ""] {
        precondition(!SpokenConfirmation.mightBeCommand(text))
    }
}
