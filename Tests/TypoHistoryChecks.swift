import Foundation

@MainActor func runTypoHistoryChecks() {
    let omit = Slip(kind: .omit, typed: 0, intended: 105)
    let extra = Slip(kind: .extra, typed: 110, intended: 0)
    let swap = Slip(kind: .swap, typed: 97, intended: 105)
    let replace = Slip(kind: .replace, typed: 109, intended: 110)
    let samples = [("jntian",omit),("jinntian",extra),("jintain",swap),("jintiam",replace)]
    let memory = TypoHistory()
    precondition(memory.enabled && !memory.isPersistent && memory.count == 0)
    for (raw,expected) in samples {
        precondition(TypoHistory.slip(typed: raw, intended: "jintian") == expected)
        precondition(memory.bonus(expected) == 0)
        memory.feedback(typed: raw, intended: "jintian", accepted: true)
        precondition(memory.bonus(expected) > 0)
    }
    precondition(memory.count == 4)
    precondition(TypoHistory.slip(typed:"jin",intended:"ji") == extra)
    precondition(TypoHistory.slip(typed:"j",intended:"ji") == omit)
    precondition(TypoHistory.slip(typed:"ai",intended:"ia") == swap)
    precondition(TypoHistory.slip(typed:"ma",intended:"na") == replace)
    for (a,b) in [("","a"),("ab","ab"),("A","b"),("mi1","min"),("ab ","ab"),
                  ("a'b","ab"),("汉","字"),("abcd","dbca"),("abc","abzq"),
                  ("ab","abcd"),(String(repeating:"m",count:97),String(repeating:"m",count:96))] {
        precondition(TypoHistory.slip(typed:a,intended:b) == nil)
    }
    precondition(memory.bonus(Slip(kind:.omit,typed:97,intended:105)) == 0)
    precondition(memory.bonus(Slip(kind:.replace,typed:109,intended:109)) == 0)
    precondition(memory.bonus(Slip(kind:.swap,typed:105,intended:97)) == 0)
    let prior=memory.bonus(swap)
    memory.feedback(typed:"liangpai",intended:"liangpia",accepted:true)
    precondition(memory.bonus(swap) > prior)
    for _ in 0..<20 { memory.feedback(typed:"jintain",intended:"jintian",accepted:true) }
    precondition(memory.bonus(swap)==36)
    for _ in 0..<20 { memory.feedback(typed:"jintain",intended:"jintian",accepted:false) }
    precondition(memory.bonus(swap) == -32 && memory.bonus(omit) > 0)
    precondition(memory.clear() && memory.count == 0 && memory.enabled)

    let fm = FileManager.default
    let parent = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        .appendingPathComponent(".build/slips/\(UUID().uuidString)", isDirectory:true)
    try! fm.createDirectory(at: parent, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: parent) }
    let dir = parent.appendingPathComponent("profile", isDirectory:true)
    let file = dir.appendingPathComponent("slips-v1.json")
    func newStore() -> CorrectionStore { CorrectionStore(directory:dir,filename:"slips-v1.json") }
    let model = CorrectionModel(store:CorrectionStore(directory:dir))
    func history() -> TypoHistory { TypoHistory(store:newStore(), corrections:model) }
    let live = history()
    live.feedback(typed:"jintain",intended:"jintian",accepted:true)
    precondition(live.flush())
    precondition(!model.enabled && !live.setEnabled(true))
    precondition(live.bonus(swap)>0 && !fm.fileExists(atPath:dir.path))
    precondition(model.setEnabled(true))
    precondition(live.setEnabled(true) && live.isPersistent && live.count==0)
    for (raw,_) in samples { live.feedback(typed:raw,intended:"jintian",accepted:true) }
    live.feedback(typed:"jintain",intended:"jintian",accepted:false)
    precondition(live.setEnabled(true) && live.count==4 && live.bonus(swap)<0)
    precondition(live.flush())
    let data = try! Data(contentsOf:file)
    let json = try! JSONSerialization.jsonObject(with:data) as! [String:Any]
    precondition(Set(json.keys) == ["version","evidence"])
    let bytes = Data(base64Encoded:json["evidence"] as! String)!
    precondition(data.count<2048 && bytes.count==1404 && bytes.filter{$0 != 0}.count==4)
    let reload = history()
    precondition(reload.enabled && reload.isPersistent && reload.count==4)
    for (_,key) in samples { precondition(live.bonus(key)==reload.bonus(key)) }
    // A temporary directory permission failure must allow a later retry.
    let revision = reload.revision
    try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
    precondition(!reload.clear() && reload.isPersistent && reload.count==4 && reload.revision==revision)
    try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    precondition((try? Data(contentsOf:file)) == data)
    precondition(reload.clear() && history().count==0)
    precondition(!live.clear() && live.count==4 && live.isPersistent)
    reload.feedback(typed:"jintiam",intended:"jintian",accepted:true)
    precondition(reload.setEnabled(false) && !reload.enabled && !reload.isPersistent)
    reload.feedback(typed:"jintian",intended:"jintain",accepted:true)
    live.feedback(typed:"jintain",intended:"jintian",accepted:true)
    reload.flush()
    precondition(!live.flush())
    precondition(!fm.fileExists(atPath:file.path) && reload.count==0)
    let next = history()
    precondition(next.enabled && !next.isPersistent && next.count==0)
    precondition(newStore().enable(Data("{}".utf8)))
    let invalid = history()
    precondition(invalid.needsRepair && !invalid.setEnabled(true) && invalid.setEnabled(false))
    precondition(invalid.setEnabled(true) && invalid.count==0 && invalid.setEnabled(false))

    // Simulate termination after deleting the consent file but before deleting slips.
    let interrupted = history()
    precondition(interrupted.setEnabled(true))
    interrupted.feedback(typed:"jintain",intended:"jintian",accepted:true)
    precondition(interrupted.flush() && history().bonus(swap)>0)
    let original = try! Data(contentsOf:file)
    precondition(model.setEnabled(false) && !interrupted.isPersistent)
    interrupted.feedback(typed:"jintiam",intended:"jintian",accepted:true)
    precondition(interrupted.flush() && (try? Data(contentsOf:file)) == original)

    let restarted = CorrectionModel(store:CorrectionStore(directory:dir))
    let orphan = TypoHistory(store:newStore(), corrections:restarted)
    let settings = CorrectionSettings(model:restarted,typos:orphan)
    precondition(!restarted.enabled && !orphan.isPersistent && orphan.needsRepair)
    precondition(!orphan.enabled && orphan.count==0 && orphan.bonus(swap)==0 && !orphan.setEnabled(true))
    orphan.feedback(typed:"jintiam",intended:"jintian",accepted:true)
    precondition(settings.apply(0) && orphan.flush() && (try? Data(contentsOf:file)) == original)
    precondition(settings.choices.last=="删除残留错键记录" && settings.apply(1))
    precondition(!restarted.enabled && !orphan.needsRepair && !fm.fileExists(atPath:file.path))
    precondition(settings.apply(1) && restarted.enabled && orphan.isPersistent && orphan.count==0)
    precondition(settings.apply(2) && !restarted.enabled && !orphan.isPersistent && !fm.fileExists(atPath:file.path))
    print("Typo history passed single-edit, transfer, rejection, opt-in, bounds and erasure checks")
}
