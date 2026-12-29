import Foundation

/// One directional keyboard edit. Zero denotes a missing key on that side.
struct Slip: Hashable {
    enum Kind: UInt8 { case omit, extra, swap, replace }
    let kind: Kind
    let typed: UInt8
    let intended: UInt8

    // An exact key or ordered pair is shared across words. No general boost
    // for unrelated edits, even if the user frequently makes another typo.
    fileprivate var index: Int? {
        let a = Int(typed) - 97, b = Int(intended) - 97
        switch kind {
        case .omit: return typed == 0 && (0..<26).contains(b) ? b : nil
        case .extra: return intended == 0 && (0..<26).contains(a) ? 26 + a : nil
        case .swap, .replace:
            guard a != b, (0..<26).contains(a), (0..<26).contains(b) else { return nil }
            return 52 + (kind == .swap ? 0 : 26 * 26) + a * 26 + b
        }
    }
}

/// Owned by the input thread. A fixed table avoids per-candidate allocation.
/// Neither the spelling, its context nor the order of observations is stored.
final class TypoHistory {
    private static let size = 52 + 2 * 26 * 26
    private struct Snapshot: Codable {
        let version: Int
        let evidence: Data
    }
    private let store: CorrectionStore?
    private let corrections: CorrectionModel?
    private var votes = [Int8](repeating: 0, count: size)
    private var acceptsFeedback = true
    private var hasSnapshot = false
    private var invalidSnapshot = false
    var isPersistent: Bool { hasSnapshot && corrections?.enabled == true }
    var needsRepair: Bool { invalidSnapshot || (hasSnapshot && !isPersistent) }
    var enabled: Bool { acceptsFeedback && !needsRepair }
    private(set) var revision = 0
    var count: Int { votes.reduce(0) { $0 + ($1 == 0 ? 0 : 1) } }

    init() {
        store = nil
        corrections = nil
    }

    init(store: CorrectionStore, corrections: CorrectionModel) {
        self.store = store
        self.corrections = corrections
        guard let data = store.load() else { return }
        // A leftover slip file is never consent to restore or update it.
        guard corrections.enabled,
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.version == 1, snapshot.evidence.count == Self.size else {
            invalidSnapshot = true
            return
        }
        let values = snapshot.evidence.map(Int8.init(bitPattern:))
        guard values.enumerated().allSatisfy({ i, v in
            // An unchanged letter is never a swap or a substitution.
            if i >= 52 && (i - 52) % (26 * 26) % 27 == 0 { return v == 0 }
            return (-8...9).contains(v)
        }) else { invalidSnapshot = true; return }
        votes = values
        hasSnapshot = true
    }

    private static func encode(_ values: [Int8]) -> Data? {
        let bytes = values.withUnsafeBytes { Data($0) }
        return try? JSONEncoder().encode(Snapshot(version: 1, evidence: bytes))
    }

    @discardableResult func setEnabled(_ value: Bool) -> Bool {
        if !value {
            acceptsFeedback = false
            hasSnapshot = false
            votes = [Int8](repeating: 0, count: Self.size)
            revision &+= 1
            invalidSnapshot = !(store?.remove() ?? true)
            return !needsRepair
        }
        guard !needsRepair else { return false }
        if let store, !isPersistent {
            guard corrections?.enabled == true else { return false }
            // Start a new lifetime; do not backfill pre-consent observations.
            let empty = [Int8](repeating: 0, count: Self.size)
            guard let data = Self.encode(empty), store.enable(data) else { return false }
            votes = empty
            hasSnapshot = true
            revision &+= 1
        }
        acceptsFeedback = true
        return true
    }

    @discardableResult func clear() -> Bool {
        guard !needsRepair else { return false }
        let empty = [Int8](repeating: 0, count: Self.size)
        if isPersistent, let store {
            guard let data = Self.encode(empty) else { return false }
            store.save(data)
            guard store.flush() else { return false }
        }
        votes = empty
        revision &+= 1
        return true
    }

    @discardableResult func flush() -> Bool { store?.flush() ?? true }

    func bonus(_ edit: Slip) -> Int {
        guard enabled, let i = edit.index else { return 0 }
        return Int(votes[i]) * 4
    }

    func feedback(typed: String, intended: String, accepted: Bool) {
        guard enabled, let edit = Self.slip(typed: typed, intended: intended),
              let i = edit.index else { return }
        // Opposite evidence discounts a previously learned direction. A long
        // history of one slip should not require a long series of rejections.
        let old = votes[i]
        let prior = (accepted && old < 0) || (!accepted && old > 0) ? old / 2 : old
        let next = min(9, max(-8, prior + (accepted ? 1 : -1)))
        guard next != old else { return }
        votes[i] = next
        revision &+= 1
        if isPersistent, let store, let data = Self.encode(votes) { store.save(data) }
    }

    static func slip(typed: String, intended: String) -> Slip? {
        guard (1...96).contains(typed.utf8.count), (1...96).contains(intended.utf8.count),
              abs(typed.utf8.count - intended.utf8.count) <= 1, typed != intended,
              typed.utf8.allSatisfy({ (97...122).contains($0) }),
              intended.utf8.allSatisfy({ (97...122).contains($0) }) else { return nil }
        let a = Array(typed.utf8), b = Array(intended.utf8)
        var i = 0
        while i < min(a.count,b.count), a[i] == b[i] { i += 1 }
        if a.count < b.count {
            guard a[i...] == b[(i+1)...] else { return nil }
            return Slip(kind: .omit, typed: 0, intended: b[i])
        }
        if a.count > b.count {
            guard a[(i+1)...] == b[i...] else { return nil }
            return Slip(kind: .extra, typed: a[i], intended: 0)
        }
        if a[(i+1)...] == b[(i+1)...] {
            return Slip(kind: .replace, typed: a[i], intended: b[i])
        }
        guard i+1 < a.count, a[i] == b[i+1], a[i+1] == b[i],
              a[(i+2)...] == b[(i+2)...] else { return nil }
        return Slip(kind: .swap, typed: a[i], intended: a[i+1])
    }
}
