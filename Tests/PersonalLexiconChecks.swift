import Foundation

// Test in a new build-local directory. Do not resolve or touch any live profile.
func runPersonalLexiconChecks() {
    let files = FileManager.default
    let base = URL(fileURLWithPath:files.currentDirectoryPath, isDirectory:true)
        .appendingPathComponent(".build/personal",isDirectory:true)
    let root = base.appendingPathComponent(UUID().uuidString,isDirectory:true)
    try! files.createDirectory(at:root,withIntermediateDirectories:true)
    defer { try? files.removeItem(at:root) }
    let dir = root.appendingPathComponent("sample",isDirectory:true)
    let store = PersonalLexicon(directory:dir)
    precondition(!store.isEnabled && store.count == 0 && !store.canUndo)
    store.learn(keys:"shijie",text:"视界")
    precondition(store.clear() && !files.fileExists(atPath:dir.path))
    precondition(store.setEnabled(true) && store.isEnabled && store.count == 0)
    func permissions(_ path: URL) -> Int {
        let attributes = try! files.attributesOfItem(atPath:path.path)
        return (attributes[.posixPermissions] as! NSNumber).intValue
    }
    let children = try! files.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil)
    precondition(children.count == 1 && permissions(dir) == 0o700 && permissions(children[0]) == 0o600)
    for (k,v) in [("shu123","书"),("ABC","啊"),("shi","OK"),("a3","三"),
                  ("xin","心🙂"),("wodemima","我的密码"),("zhanghao","账号"),("hello","你好"),
                  ("xitong","系 统"),("shijie","世界呀。"),("shi''jie","世界"),
                  ("woyaoshuruqigezi","我要输入七个字"),("shijie\n","世界")] {
        store.learn(keys:k,text:v)
    }
    precondition(store.count == 0)
    store.learn(keys:"shi",text:"时")
    precondition(store.prefix(for:"shijie") == nil)
    store.learn(keys:"shijie",text:"视界")
    store.learn(keys:"shijieguan",text:"世界观")
    precondition(store.preferred(for:"shijie") == "视界")
    precondition(store.prefix(for:"shijieguande")?.keys == "shijieguan")
    precondition(store.prefix(for:"shijieguande")?.text == "世界观")
    store.learn(keys:"shijie",text:"世界")
    precondition(store.preferred(for:"shijie") == "世界" && store.canUndo)
    precondition(store.undoLastLearning() && !store.undoLastLearning())
    precondition(store.preferred(for:"shijie") == "视界")
    store.learn(keys:"xi'an",text:"西安")
    store.learn(keys:"yinhang",text:"银行")
    store.learn(keys:"lzcl",text:"量子场论")
    let second = PersonalLexicon(directory:dir)
    precondition(second.isEnabled && second.count == 6 && !second.canUndo)
    precondition(second.preferred(for:"lzcl") == "量子场论")
    precondition(second.preferred(for:"yinhang") == "银行")
    precondition(second.clear() && second.isEnabled && second.count == 0)
    precondition(PersonalLexicon(directory:dir).count == 0)
    let sounds = [("ba","八"),("ma","马"),("wan","万"),("li","力"),("bo","波"),("qi","七"),
                  ("fu","福"),("gu","谷"),("ta","他"),("la","拉"),("xin","新"),("hao","好"),
                  ("se","色"),("chu","出"),("yu","鱼"),("da","大"),("hu","湖")]
    for _ in 0..<5 { second.learn(keys:"xian",text:"先") }
    var inserted = 0
    for a in sounds {
        for b in sounds where inserted < 259 {
            second.learn(keys:a.0+b.0,text:a.1+b.1)
            inserted += 1
        }
    }
    precondition(second.count == 256 && second.preferred(for:"xian") == "先")
    precondition(second.preferred(for:"baba") == nil)
    precondition(second.setEnabled(false) && !second.isEnabled && !second.canUndo)
    precondition(!files.fileExists(atPath:children[0].path))
    store.learn(keys:"shijie",text:"世界")
    precondition(!store.isEnabled && !files.fileExists(atPath:children[0].path))
    let unrelated = root.appendingPathComponent("unrelated")
    try! Data("untouched".utf8).write(to:unrelated)
    try! files.createSymbolicLink(at:children[0],withDestinationURL:unrelated)
    let linked = PersonalLexicon(directory:dir)
    precondition(!linked.isEnabled && !linked.setEnabled(true))
    let untouched = try! Data(contentsOf:unrelated)
    precondition(untouched == Data("untouched".utf8))
}
