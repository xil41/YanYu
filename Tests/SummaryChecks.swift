import Foundation

func runSummaryChecks() {
    for (input, limit) in [
        ("请根据刚才的对话，帮我写一段一百五十字的总结。", 150),
        ("对以上对话总结一下", 100),
        ("帮我总结一下。", 100),
        ("把刚刚我说的内容整理成一段约 ２００ 字的摘要。", 200),
        ("给我写一段一百二十字的总结", 120),
        ("根据所选文本写个九十九字小结", 99),
        ("请把选中的内容总结成一千字", 1000),
        ("帮我总结成一百零五个字。", 105),
        ("please summarize the selected conversation in 80 characters.", 80),
        ("用中文总结一下刚才的 meeting，100 字左右。", 100),
        ("根据我们刚才的对话，写一个两百字左右的总结。", 200),
        ("选中的这段文字帮我总结一下", 100),
        ("请将以上内容概括为一百二字。", 120),
        ("请对刚才我和你的对话进行总结，严格控制在 80 字以内。", 80),
        ("用一百个字总结刚才的内容。", 100),
        ("Write a 75-character summary of our last meeting.", 75),
        ("把以上对话总结成三十字以内。", 30),
        ("请把所选文字总结成十个字。", 10),
        ("根据 just now 的 meeting 写一段 90 字的 summary。", 90),
        ("给我写一段零字的总结", 0), ("帮我写个1001字的总结", 0),
        ("把上面的对话总结成一千零一字", 0), ("写一万字总结", 0),
    ] {
        let value = SummaryCommand.parse(input)
        precondition(value?.length == limit, "Unexpected length: \(input) = \(String(describing:value))")
    }
    for input in [
        "我说的是帮我总结一下", "请不要总结刚才的内容", "这个输入法能不能写个总结",
        "我需要写一段100字的总结", "帮我写总结吗？", "他说，帮我总结一下", "不需要总结",
        "请解释“给我总结一下”这个命令", "总结一下？", "今天我们讨论了总结功能",
        "请问，怎么写总结？", "请搜索网上资料再总结一下", "写一段 5.5 字总结",
        "刚才我们讨论写总结", "我们写了一个总结", "刚才我说，帮我总结一下",
        "刚刚讨论的内容是帮我写个总结", "写总结的内容", "总结的字数",
        "帮我写20字或者80字总结", "帮我把结果发给别人", "Summarize this?",
    ] {
        precondition(SummaryCommand.parse(input) == nil, "False command: \(input)")
    }
    for input in [
        "帮我把刚才的话 翻译成 英文。", "请把我刚才说的话翻译为英语", "刚才的内容，帮我译成英文。",
        "请将选中的这段文字翻译成 English", "把所选文字翻成英语。", "把上面这句话翻译成英文",
        "Please translate what I just said into English.", "Translate the selected text to English.",
    ] {
        precondition(SummaryCommand.translatesToEnglish(input), "Missed translation: \(input)")
        precondition(SummaryCommand.parse(input) == nil)
    }
    for input in [
        "你能不能把刚才的话翻译成英文", "请不要把所选内容翻译成英文", "把刚才的话翻译成英文？",
        "他说，帮我把刚才的话翻译成英文", "刚才我说，把这句话翻译成英语", "“帮我把刚才的话翻译成英文”",
        "帮我把刚才的话翻译成法语", "把今天开会翻译成英文", "帮我翻译成英文", "请总结一下刚才的话",
        "Can you translate the selected text to English?", "Don't translate the above to English.",
    ] {
        precondition(!SummaryCommand.translatesToEnglish(input), "False translation: \(input)")
    }
    for input in ["选中的内容", "所选文字", "选区", "刚才选中的文字", "selected text"] {
        precondition(SummaryCommand.wantsSelection(input))
    }
    precondition(!SummaryCommand.wantsSelection("刚才我说的那句话"))
    let exact = SummaryCommand.parse("请严格写一段五字总结")!
    precondition(exact.strict && exact.inRange("一 二  三四。") && !exact.inRange("第一句。"))
    let capped = SummaryCommand.parse("帮我总结一下，不超过十个字")!
    precondition(capped.inRange("一句话") && !capped.inRange(String(repeating: "字", count: 11)))
    let approximate = SummaryCommand.parse("用大约一百字概括以上内容")!
    precondition(approximate.inRange(String(repeating: "字", count: 90)) && !approximate.inRange(String(repeating: "字", count: 111)))
    let source = "多行\n原文\"测试\"。"
    let json = try! JSONSerialization.jsonObject(with: Data(exact.payload(source: source, retry: true).utf8)) as! [String: Any]
    precondition(json["source"] as? String == source && json["strict"] as? Bool == true && json["retry"] as? Bool == true)
    for (input,code,target) in [("帮我写一段英文总结","en","英文总结"),
                                ("请用英语概括刚才的对话","en","英文总结"),
                                ("Write an English summary.","en","英文总结"),
                                ("请写一段中英文总结","zh-Hans+en","中英双语总结"),
                                ("请写一段双语总结","zh-Hans+en","中英双语总结"),
                                ("请用中文总结英文内容","zh-Hans","简体中文总结"),
                                ("帮我总结一下","zh-Hans","简体中文总结")] {
        let spec=SummaryCommand.parse(input)!
        precondition(spec.language.rawValue==code)
        for retry in [false,true] {
            let payload=spec.payload(source:source,retry:retry)
            let request=try! TextAssistWire.request(.summary,input:payload,keywords:[],apiKey:"offline-example")
            let body=try! JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
            let instructions=body["instructions"] as! String
            let fields=try! JSONSerialization.jsonObject(with:Data((body["input"] as! String).utf8)) as! [String:Any]
            precondition(fields["language"] as? String == code && instructions.contains(target))
            precondition(!instructions.contains(source) && !instructions.contains(input))
        }
    }
    var malformed=json
    malformed["language"]="unsupported-instruction"
    let payload=String(decoding:try! JSONSerialization.data(withJSONObject:malformed),as:UTF8.self)
    precondition((try? TextAssistWire.request(.summary,input:payload,keywords:[],apiKey:"offline-example")) == nil)
    precondition(SummaryCommand.count(" 一 A\n字。👩‍💻 ") == 5)
}
