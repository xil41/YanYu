import Foundation
import Darwin

/// A snapshot is also the opt-in flag. Only enable() can create it. A writer
/// must still own the exact snapshot that it loaded or most recently replaced.
final class CorrectionStore: @unchecked Sendable {
    private let name:String
    private static let limit = 256 * 1024
    private let directory: URL?
    private let io = DispatchQueue(label: "YanYu.corrections", qos: .utility)
    private var current: Version? // confined to io
    private var lastSaveSucceeded = true // confined to io

    // Never retain a queue of snapshots or hold this lock during disk I/O.
    private let lock = NSLock()
    private var pending: Data?
    private var scheduled = false

    init(directory: URL? = nil,filename:String="corrections-v1.json") {
        precondition(filename=="corrections-v1.json" || filename=="slips-v1.json")
        name=filename
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory,
            in: .userDomainMask).first?.appendingPathComponent("YanYu", isDirectory: true)
    }

    func load() -> Data? {
        io.sync {
            drain()
            current = nil
            var result: Data?
            _ = access { dir in
                let fd = openat(dir, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                guard fd >= 0 else { return false }
                defer { close(fd) }
                var info = stat()
                guard fstat(fd, &info) == 0, let version = Version(info),
                      (1...off_t(Self.limit)).contains(info.st_size) else { return false }
                var data = Data(count: Int(info.st_size))
                guard data.withUnsafeMutableBytes({ bytes in
                    Self.transfer(bytes.count) { pos, count in read(fd, bytes.baseAddress! + pos, count) }
                }), versionAtDirectory(dir) == version else { return false }
                current = version
                lastSaveSucceeded = true
                result = data
                return true
            }
            return result
        }
    }

    @discardableResult func enable(_ data: Data) -> Bool {
        guard (1...Self.limit).contains(data.count) else { return false }
        return io.sync {
            drain()
            return access(create: true) { dir in
                var info = stat()
                guard fstatat(dir, name, &info, AT_SYMLINK_NOFOLLOW) == -1,
                      errno == ENOENT else { return false }
                guard replace(data, in: dir, expected: nil) else { return false }
                lastSaveSucceeded = true
                return true
            }
        }
    }

    func save(_ data: Data) {
        guard (1...Self.limit).contains(data.count) else { return }
        let start = lock.withLock {
            pending = data
            if scheduled { return false }
            scheduled = true
            return true
        }
        if start {
            io.asyncAfter(deadline: .now() + .milliseconds(150)) { [self] in
                drain(timer: true)
            }
        }
    }

    // The timer may have drained the latest save before flush reaches io.
    @discardableResult func flush() -> Bool {
        io.sync {
            drain()
            return lastSaveSucceeded
        }
    }

    @discardableResult func remove() -> Bool {
        io.sync {
            lock.withLock { pending = nil }
            current = nil
            let removed = access(absentOK: true) { dir in
                var info = stat()
                if fstatat(dir, name, &info, AT_SYMLINK_NOFOLLOW) != 0 { return errno == ENOENT }
                guard Version(info) != nil else { return false }
                return unlinkat(dir, name, 0) == 0 || errno == ENOENT
            }
            if removed { lastSaveSucceeded = true }
            return removed
        }
    }

    private func drain(timer: Bool = false) {
        let data = lock.withLock {
            if timer { scheduled = false }
            defer { pending = nil }
            return pending
        }
        guard let data else { return }
        guard let previous = current else { lastSaveSucceeded = false; return }
        lastSaveSucceeded = access { dir in
            guard versionAtDirectory(dir) == previous else { current = nil; return false }
            return replace(data, in: dir, expected: previous)
        }
    }

    private struct Version: Equatable {
        let device: dev_t
        let inode: ino_t
        let seconds: Int
        let nanos: Int
        init?(_ info: stat) {
            guard info.st_uid == geteuid(), info.st_nlink == 1,
                  info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o7777 == 0o600 else { return nil }
            device = info.st_dev
            inode = info.st_ino
            seconds = info.st_ctimespec.tv_sec
            nanos = info.st_ctimespec.tv_nsec
        }
    }

    private func versionAtDirectory(_ dir: Int32) -> Version? {
        var info = stat()
        guard fstatat(dir, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        return Version(info)
    }

    private func access(create: Bool = false, absentOK: Bool = false,
                        _ body: (Int32) -> Bool) -> Bool {
        guard let directory, directory.isFileURL else { return false }
        if create && mkdir(directory.path, 0o700) != 0 && errno != EEXIST { return false }
        let dir = open(directory.path, O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { return absentOK && errno == ENOENT }
        defer { close(dir) }
        var info = stat()
        guard fstat(dir, &info) == 0, info.st_uid == geteuid() else { return false }
        // Share the lexicon's directory lock. Bound delays on settings changes.
        for attempt in 0...5 {
            if flock(dir, LOCK_EX | LOCK_NB) == 0 { break }
            guard errno == EWOULDBLOCK, attempt < 5 else { return false }
            usleep(1000)
        }
        if info.st_mode & 0o7777 != 0o700 {
            guard create, fchmod(dir, 0o700) == 0 else { return false }
        }
        return body(dir)
    }

    private func replace(_ data: Data, in dir: Int32, expected: Version?) -> Bool {
        let tmp = ".corrections-\(UUID().uuidString).tmp"
        let fd = openat(dir, tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else { return false }
        defer { close(fd); unlinkat(dir, tmp, 0) }
        guard fchmod(fd, 0o600) == 0, data.withUnsafeBytes({ bytes in
            Self.transfer(bytes.count) { pos, count in write(fd, bytes.baseAddress! + pos, count) }
        }) else { return false }
        if let expected {
            guard versionAtDirectory(dir) == expected, renameat(dir, tmp, dir, name) == 0 else { return false }
        } else {
            guard renameatx_np(dir, tmp, dir, name, UInt32(RENAME_EXCL)) == 0 else { return false }
        }
        current = versionAtDirectory(dir)
        return current != nil
    }

    private static func transfer(_ size: Int, _ part: (Int, Int) -> Int) -> Bool {
        var pos = 0
        while pos < size {
            let n = part(pos, size - pos)
            if n == -1 && errno == EINTR { continue }
            guard n > 0 else { return false }
            pos += n
        }
        return true
    }
}
