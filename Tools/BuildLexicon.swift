// Source: jieba 0.42.1 dict.txt, MIT. Local, offline build tool. See README.
import Foundation

let url = URL(fileURLWithPath: CommandLine.arguments[1])
let source = try String(contentsOf: url, encoding: .utf8)
struct Row {
    let code: String, key: String, word: String, frequency: Int
    func line(_ form: String) -> String { "\(form)\t\(word)\t\(frequency)\n" }
}
let readings = [
    "银行":"yin hang", "行业":"hang ye", "一行":"yi hang", "发行":"fa xing", "行长":"hang zhang", "排行":"pai hang",
    "行为":"xing wei", "行程":"xing cheng", "进行":"jin xing", "旅行":"lv xing", "行政":"xing zheng",
    "重新":"chong xin", "重复":"chong fu", "重做":"chong zuo", "重庆":"chong qing", "重量":"zhong liang",
    "重要":"zhong yao", "重构":"chong gou", "重叠":"chong die", "重启":"chong qi", "重新开始":"chong xin kai shi",
    "长度":"chang du", "长期":"chang qi", "长时间":"chang shi jian", "长短":"chang duan", "增长":"zeng zhang",
    "成长":"cheng zhang", "长大":"zhang da", "校长":"xiao zhang", "家长":"jia zhang", "队长":"dui zhang",
    "音乐":"yin yue", "乐器":"yue qi", "快乐":"kuai le", "好好":"hao hao", "还有":"hai you", "还是":"hai shi",
    "处理":"chu li", "觉得":"jue de", "得到":"de dao", "了解":"liao jie", "为了":"wei le",
    "数学":"shu xue","效率":"xiao lv","概率":"gai lv","频率":"pin lv","速率":"su lv","率先":"shuai xian",
    "地球":"di qiu", "的确":"di que", "角色":"jue se", "东西":"dong xi","数据":"shu ju",
    "参数":"can shu","参加":"can jia","参照":"can zhao","参考":"can kao","什么":"shen me",
    "倒数":"dao shu", "调整":"tiao zheng", "调试":"tiao shi", "调用":"diao yong", "调查":"diao cha",
    "觉得不错":"jue de bu cuo","便宜":"pian yi", "便于":"bian yu", "朝阳":"chao yang",
    "着":"zhe", "了":"le", "吗":"ma", "和":"he", "地":"di", "的":"de", "都":"dou", "还":"hai", "得":"de"
]
func transliterate(_ s:String) -> [String] {
    let full = readings[s] ?? s.applyingTransform(.mandarinToLatin, reverse: false) ?? ""
    // Mandarin-Latin normally writes ü as a precomposed scalar with a tone.
    let normal = full.lowercased().replacingOccurrences(of: "[üǖǘǚǜ]",with:"v",options:.regularExpression)
        .folding(options:.diacriticInsensitive,locale:nil)
    return normal.split(whereSeparator: { $0 == " " || $0 == "'" }).map(String.init)
}
var rows:[Row] = []
for line in source.split(separator:"\n") {
    let fields = line.split(separator: " ")
    guard fields.count >= 2, let n = Int(fields[1]) else { continue }
    let w = String(fields[0])
    guard w.unicodeScalars.allSatisfy({ (0x4E00...0x9FFF).contains($0.value) }),
          (1...8).contains(w.count), (w.count == 1 || n >= 4) else { continue }
    let parts = transliterate(w)
    guard parts.count == w.count, parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (97...122).contains($0) } }) else { continue }
    rows.append(Row(code:parts.joined(separator:"'"),key:parts.joined(),word:w,frequency:n))
}
func higher(_ a:Row, _ b:Row)->Bool { a.frequency != b.frequency ? a.frequency > b.frequency : a.word < b.word }
rows.sort { $0.key == $1.key ? higher($0,$1) : $0.key < $1.key }
var words = "", groups = [String:[Row]]()
for row in rows {
    words += row.line(row.code)
    if row.word.count > 1 {
        let key = String(row.code.split(separator:"'").compactMap(\.first))
        groups[key,default:[]].append(row)
    }
}
var short = ""
for key in groups.keys.sorted() {
    for row in groups[key]!.sorted(by:higher).prefix(15) { short += row.line(key) }
}
try words.write(toFile:"Resources/Words.tsv",atomically:true,encoding:.utf8)
try short.write(toFile:"Resources/Initials.tsv",atomically:true,encoding:.utf8)
print("Filtered \(rows.count) words, \(groups.count) initial combinations")
