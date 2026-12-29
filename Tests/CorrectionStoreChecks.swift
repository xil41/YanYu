import Foundation
import Darwin

@MainActor func runCorrectionStoreChecks() {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        .appendingPathComponent(".build/correction-checks/\(UUID().uuidString)", isDirectory: true)
    try! fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let dir = root.appendingPathComponent("profile", isDirectory: true)
    let file = dir.appendingPathComponent("corrections-v1.json")
    let a = Data("[]".utf8), b = Data("[1]".utf8)
    let maxData = Data(repeating: 32, count: 256 * 1024 - 2) + a
    let tooBig = maxData + Data([32])
    let store = CorrectionStore(directory: dir)
    func mode(_ path: URL) -> Int {
        let attrs = try! fm.attributesOfItem(atPath: path.path)
        return (attrs[.posixPermissions] as! NSNumber).intValue
    }
    func bytes(_ path: URL) -> Data? { try? Data(contentsOf: path) }
    func contents() -> [String] { try! fm.contentsOfDirectory(atPath: dir.path) }

    precondition(store.load() == nil && store.remove())
    store.save(b)
    precondition(!store.flush())
    precondition(!store.enable(Data()) && !store.enable(tooBig) && !fm.fileExists(atPath: dir.path))
    precondition(store.enable(a) && !store.enable(b) && store.load() == a)
    precondition(mode(dir) == 0o700 && mode(file) == 0o600 && contents() == [file.lastPathComponent])
    // A reader with the old inode open must see the old bytes after replacement.
    let reader = try! FileHandle(forReadingFrom: file)
    for i in 0..<1000 { store.save(Data("[\(i)]".utf8)) }
    store.save(maxData)
    precondition(store.flush())
    precondition(reader.readDataToEndOfFile() == a)
    try! reader.close()
    precondition(bytes(file) == maxData && store.load() == maxData && mode(file) == 0o600)
    store.save(tooBig)
    store.save(Data())
    store.flush()
    precondition(bytes(file) == maxData && contents() == [file.lastPathComponent])

    // No main-loop turn or explicit flush is needed for normal saves.
    store.save(b)
    let deadline = ProcessInfo.processInfo.systemUptime + 2
    while bytes(file) != b && ProcessInfo.processInfo.systemUptime < deadline { usleep(10000) }
    precondition(bytes(file) == b && store.flush())
    let other = CorrectionStore(directory: dir)
    precondition(other.load() == b)
    store.save(a)
    precondition(store.flush())
    other.save(b)
    // A second flush has no pending data but must still report the failed save.
    precondition(!other.flush() && !other.flush())
    precondition(bytes(file) == a)
    precondition(other.load() == a && other.flush())
    store.save(b)
    other.save(b)
    precondition(store.remove())
    other.flush()
    store.flush()
    precondition(contents().isEmpty && other.load() == nil)

    // Re-enabling after another process removed its file starts a new lifetime.
    precondition(store.enable(b) && other.load() == b && store.remove() && store.enable(a))
    other.save(b)
    precondition(!other.flush())
    precondition(bytes(file) == a)
    precondition(chmod(file.path, 0o644) == 0)
    store.save(b)
    precondition(!store.flush())
    precondition(store.load() == nil && !store.enable(b) && !store.remove() && bytes(file) == a)
    precondition(chmod(file.path, 0o600) == 0)
    try! tooBig.write(to: file)
    precondition(store.load() == nil && !store.enable(a) && store.remove())
    let unrelated = root.appendingPathComponent("unrelated")
    try! b.write(to: unrelated)
    precondition(chmod(unrelated.path, 0o600) == 0)
    for symbolic in [true, false] {
        if symbolic { try! fm.createSymbolicLink(at: file, withDestinationURL: unrelated) }
        else { try! fm.linkItem(at: unrelated, to: file) }
        precondition(store.load() == nil && !store.enable(a) && !store.remove())
        store.save(a)
        store.flush()
        precondition(bytes(unrelated) == b && contents() == [file.lastPathComponent])
        try! fm.removeItem(at: file)
    }
    precondition(mkfifo(file.path, 0o600) == 0)
    precondition(store.load() == nil && !store.enable(a) && !store.remove())
    try! fm.removeItem(at: file)
    let link = root.appendingPathComponent("alias", isDirectory: true)
    try! fm.createSymbolicLink(at: link, withDestinationURL: dir)
    let alias = CorrectionStore(directory: link)
    precondition(!alias.enable(a) && alias.load() == nil && !alias.remove() && contents().isEmpty)
    precondition(store.enable(a) && chmod(dir.path, 0o755) == 0)
    precondition(store.load() == nil && !store.remove())
    precondition(chmod(dir.path, 0o700) == 0 && store.remove() && contents().isEmpty)
    print("Correction snapshots passed opt-in, coalescing, atomic replacement, stale writer, bounds and link checks")
}
