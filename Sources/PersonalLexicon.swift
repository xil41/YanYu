import Foundation
import Darwin

/// One shared instance on the input thread. Only explicit, local choices may
/// reach learn(). The file itself is the opt-in flag, even when empty.
final class PersonalLexicon {
    private struct Word: Codable, Equatable {
        let keys: String
        let text: String
        var strength: Int
    }

    private static let capacity = 256
    private static let filename = "personal-v1.json"
    private let directory: URL?
    private var words = [Word]()
    private var undo: [Word]?
    private var lookup = [String:String]()
    private(set) var isEnabled = false
    var count: Int { words.count }
    var canUndo: Bool { isEnabled && undo != nil }

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory,
            in: .userDomainMask).first?.appendingPathComponent("YanYu", isDirectory: true)
        _ = access(create: false) { fd in
            guard let list = Self.readList(fd) else { return false }
            adopt(list)
            return true
        }
    }

    @discardableResult func setEnabled(_ enabled: Bool) -> Bool {
        if !enabled {
            adopt(nil)
            return access(create: false, absentOK: true) { fd in
                unlinkat(fd, Self.filename, 0) == 0 || errno == ENOENT
            }
        }
        return access(create: true) { fd in
            if let list = Self.readList(fd) { adopt(list); return true }
            var info = stat()
            // Do not overwrite an unreadable, malformed or linked file.
            guard fstatat(fd, Self.filename, &info, AT_SYMLINK_NOFOLLOW) == -1,
                  errno == ENOENT, Self.writeList([], to: fd) else { return false }
            adopt([])
            return true
        }
    }

    @discardableResult func clear() -> Bool {
        guard isEnabled else { return setEnabled(false) }
        return edit { _ in [] }
    }

    @discardableResult func undoLastLearning() -> Bool {
        guard let prior = undo else { return false }
        return edit { current in current == self.words ? prior : nil }
    }

    func preferred(for keys: String) -> String? {
        guard isEnabled, keys.utf8.count <= 41 else { return nil }
        return lookup[keys]
    }

    func prefix(for keys: String) -> (keys: String, text: String)? {
        guard isEnabled, !lookup.isEmpty else { return nil }
        var part = String(keys.prefix(42))
        while part.count > 2 {
            part.removeLast()
            if let value = lookup[part], value.count > 1 { return (part, value) }
        }
        return nil
    }

    func learn(keys: String, text: String) {
        guard isEnabled, Self.allowed(keys, text), Self.soundsMatch(keys, text) else { return }
        _ = edit(remember: true) { old in
            var list = old
            var strength = 1
            if let i = list.firstIndex(where: { $0.keys == keys }) {
                let previous = list.remove(at: i)
                if previous.text == text { strength = min(8, previous.strength + 1) }
            }
            // An explicit change always wins. Repetitions protect a word from
            // eviction for a while. Oldest entries lose protection under pressure.
            if list.count == Self.capacity {
                let range = (list.count-32)..<list.count
                let victim = range.reversed().min { list[$0].strength < list[$1].strength }!
                for i in range { list[i].strength = max(1, list[i].strength - 1) }
                list.remove(at: victim)
            }
            list.insert(Word(keys: keys, text: text, strength: strength), at: 0)
            return list
        }
    }

    private func adopt(_ list: [Word]?, undo prior: [Word]? = nil) {
        isEnabled = list != nil
        words = list ?? []
        undo = prior
        lookup = Dictionary(uniqueKeysWithValues: words.map { ($0.keys, $0.text) })
    }

    // Reload under a short, nonblocking advisory lock only on writes. Another
    // running copy that disabled learning must not have its file resurrected.
    private func edit(remember: Bool = false, _ transform: ([Word]) -> [Word]?) -> Bool {
        guard isEnabled else { return false }
        return access(create: false) { fd in
            guard let current = Self.readList(fd) else { adopt(nil); return false }
            guard let next = transform(current) else { adopt(current); return false }
            guard Self.writeList(next, to: fd) else { return false }
            adopt(next, undo: remember ? current : nil)
            return true
        }
    }

    private static func allowed(_ keys: String, _ text: String) -> Bool {
        guard (1...41).contains(keys.utf8.count), (1...6).contains(text.unicodeScalars.count),
              keys.utf8.allSatisfy({ (97...122).contains($0) || $0 == 39 }),
              keys.first != "'", keys.last != "'", !keys.contains("''"),
              text.unicodeScalars.allSatisfy({ (0x3400...0x4DBF).contains($0.value) ||
                                               (0x4E00...0x9FFF).contains($0.value) }) else { return false }
        let blocked = ["密码","密碼","密钥","密鑰","私钥","口令","令牌","验证码","認證碼","校验码",
                       "账号","帐号","帳號","账户","银行卡","卡号","手机号","电话","邮箱","邮件地址",
                       "身份证","护照","地址","住址","姓名","登录名","用户名","助记词","安全码"]
        return !blocked.contains(where: text.contains)
    }

    // A letter-only credential can look like a pinyin string. Keep only spellings
    // consistent with the chosen Chinese word. Unknown readings fail closed.
    private static func soundsMatch(_ keys: String, _ text: String) -> Bool {
        let alternatives: [Character:[String]] = [
            "行":["hang","xing"], "重":["chong","zhong"], "长":["chang","zhang"],
            "乐":["le","yue"], "得":["de","dei"], "的":["de","di"], "了":["le","liao"],
            "地":["di","de"], "还":["hai","huan"], "都":["dou","du"], "为":["wei"],
            "调":["tiao","diao"], "角":["jiao","jue"], "校":["xiao","jiao"],
            "解":["jie","xie"], "系":["xi","ji"], "率":["lv","shuai"], "着":["zhe","zhao","zhuo"]
        ]
        var tails: Set<Substring> = [keys[...]]
        for ch in text {
            guard let latin = String(ch).applyingTransform(.mandarinToLatin, reverse: false) else { return false }
            let canonical = latin.replacingOccurrences(of: "[üǖǘǚǜ]", with: "v", options: .regularExpression)
                .folding(options: .diacriticInsensitive, locale: nil)
            var next = Set<Substring>()
            for sound in [canonical] + (alternatives[ch] ?? []) {
                for form in [sound, String(sound.prefix(1))] where !form.isEmpty {
                    for tail in tails where tail.hasPrefix(form) {
                        let rest = tail.dropFirst(form.count)
                        next.insert(rest.first == "'" ? rest.dropFirst() : rest)
                    }
                }
            }
            guard !next.isEmpty else { return false }
            tails = next
        }
        return tails.contains("")
    }

    private func access(create: Bool, absentOK: Bool = false, _ body: (Int32) -> Bool) -> Bool {
        guard let directory, directory.isFileURL else { return false }
        if create && mkdir(directory.path, 0o700) != 0 && errno != EEXIST { return false }
        let fd = open(directory.path, O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return absentOK && errno == ENOENT }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(),
              flock(fd, LOCK_EX | LOCK_NB) == 0 else { return false }
        if info.st_mode & 0o777 != 0o700 {
            guard create, fchmod(fd, 0o700) == 0 else { return false }
        }
        return body(fd)
    }

    private static func readList(_ dir: Int32) -> [Word]? {
        let file = openat(dir, filename, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_uid == geteuid(), info.st_nlink == 1,
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o777 == 0o600,
              (2...65536).contains(info.st_size) else { return nil }
        var data = Data(count: Int(info.st_size))
        let n = data.withUnsafeMutableBytes { read(file, $0.baseAddress!, $0.count) }
        guard n == data.count, let list = try? JSONDecoder().decode([Word].self, from: data),
              list.count <= capacity, Set(list.map(\.keys)).count == list.count,
              list.allSatisfy({ (1...8).contains($0.strength) && allowed($0.keys, $0.text) }) else { return nil }
        return list
    }

    private static func writeList(_ list: [Word], to dir: Int32) -> Bool {
        guard let data = try? JSONEncoder().encode(list) else { return false }
        let tmp = ".personal-\(UUID().uuidString).tmp"
        let file = openat(dir, tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard file >= 0 else { return false }
        defer { close(file); unlinkat(dir, tmp, 0) }
        guard fchmod(file, 0o600) == 0,
              data.withUnsafeBytes({ write(file, $0.baseAddress!, $0.count) }) == data.count else { return false }
        return renameat(dir, tmp, dir, filename) == 0
    }
}
