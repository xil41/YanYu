import Foundation

/// Parse the recognizer's own words only. A draft, model rewrite, partial
/// transcript or quoted example must never be interpreted as a new command.
enum SpokenConfirmation {
    // These cues make an ending like “他说，输入” or “请点击确认输入”
    // look like reported speech, an example, a request, or a question.
    private static let ambiguousEndings = """
        ： : 、 说 说过 说了 说的是 说出 说到 说道 说了一句 写 写着 写出 读 念 叫 叫做 提到 提到了 例如 比如 举例 是 为
        命令 口令 指令 文字 字面量 词语 单词 提示 提示词 按钮 用户 语音 键盘 输出 输入 这里 这儿 此处
        请 请你 麻烦 麻烦你 帮我 给我 点击 单击 双击 点一下 点了 按下 选择 选中 等待 记得 需要 想 要 开始 继续 执行 进行 确认
        自动 直接 手动 现在 马上 立即 再 别 禁止 取消 不用 不能 不许 不必 不可以 不需要 无法 无需 不 没 未
        吗 么 呢 问 能否 是否 可否 可以 能不能 如何 怎么 为什么 应该 该不该
        """.split(whereSeparator:{ $0.isWhitespace }).map(String.init)

    // Broad end-of-utterance check for disagreement between recognizers. It
    // deliberately catches a lost pause, a quote or a question mark as well.
    // Never use this predicate alone to authorize insertion.
    static func mightBeCommand(_ text:String) -> Bool {
        var end = text[...]
        while let c = end.last, c.isWhitespace || c.isPunctuation { end.removeLast() }
        return end.hasSuffix("输入")
    }

    /// nil means ordinary dictation, "" means confirm the existing draft.
    /// Return the original body verbatim, apart from the command separator.
    static func split(_ text:String) -> String? {
        var line = text.trimmingCharacters(in:.whitespacesAndNewlines)[...]
        while let c = line.last, c.isWhitespace || "。.!！，,；;".contains(c) { line.removeLast() }
        guard line.hasSuffix("输入") else { return nil }
        let explicit = line.hasSuffix("确认输入")
        line = line.dropLast(explicit ? 4 : 2)
        guard let boundary = line.last else { return "" }
        guard explicit || boundary.isWhitespace || "，,。.!！；;".contains(boundary) else { return nil }

        // Commas introduce the command. Preserve the body's own sentence stops,
        // decimal points, casing and spaces in mixed Chinese/English prose.
        while let c = line.last, c.isWhitespace || "，,；;".contains(c) { line.removeLast() }
        guard line.contains(where:{ $0.isLetter || $0.isNumber }),
              !line.contains(where:{ "？?“”「」『』《》\"\u{60}‘".contains($0) }) else { return nil }
        let body = String(line)
        // Keep English contractions such as “I'm” usable.
        guard body.range(of:#"(?<![A-Za-z])['’]|['’](?![A-Za-z])"#,options:.regularExpression) == nil else { return nil }
        let words = body.filter { !$0.isWhitespace && !"，,。.!！；;".contains($0) }
        guard !ambiguousEndings.contains(where:words.hasSuffix),
              body.range(of:#"(?i)\b(?:say|says|said|quote|type|write|word|command|please|not|never|don't|do not)[\s.!。！]*$"#,
                         options:.regularExpression) == nil else { return nil }

        // Do not chain a transformation or an edit with implicit insertion.
        guard SummaryCommand.parse(body) == nil, !SummaryCommand.translatesToEnglish(body),
              words.range(of:#"(?i)^(?:请你|请|麻烦你|麻烦|帮我|替我|给我)?(?:撤销|撤回|重做|恢复|清空草稿|全部不要了|删除上一句|刚才那句不要了|啊?不对|改成|换成|改为|把.{1,32}(?:改成|换成|改为|替换为)|翻译|总结|归纳|概括|undo|redo|translate|summari[sz]e)"#,
                          options:.regularExpression) == nil,
              body.range(of:#"^(?:确认)?输入[，,。.!！；;\s]"#,options:.regularExpression) == nil else { return nil }
        return body
    }
}
