import Foundation

// Public regression fixtures. Test with an empty, offline session for each row.
func runExtended() {
    let pinyin = Composition(engine:PinyinEngine())
    var seen = Set<String>()
    for file in ["pinyin", "everyday", "extra", "heldout"] {
        let text = try! String(contentsOfFile:"Tests/Benchmark/\(file).tsv",encoding:.utf8)
        var byGroup = [String:(first:Int, five:Int, all:Int)]()
        for (i, line) in text.split(separator:"\n").enumerated() {
            let fields = line.split(separator:"\t").map(String.init)
            let keys = fields[fields.count-2], goal = fields.last!
            if !seen.insert(keys).inserted { print("overlap",file,i); continue }
            let group = file == "everyday" ? (i % 3 == 0 ? "reserved" : "development") :
                        (fields.count == 3 ? fields[0] : "additional")
            pinyin.cancel()
            pinyin.resetLearning()
            for key in keys { pinyin.type(key) }
            let page = pinyin.page
            let rank = (page.firstIndex(of:goal) ?? 99)+1
            if CommandLine.arguments.contains("--details") { print("case",file,i,rank) }
            for subset in [group,"total"] {
                var c = byGroup[subset] ?? (0,0,0)
                if rank == 1 { c.first += 1 }
                if rank <= 5 { c.five += 1 }
                c.all += 1
                byGroup[subset] = c
            }
        }
        for key in byGroup.keys.sorted() {
            let c = byGroup[key]!
            print(file,key,c.first,c.five,c.all)
        }
    }
}
