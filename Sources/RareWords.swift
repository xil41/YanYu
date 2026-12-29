import Foundation

/// Immutable whole-word and one-letter completion table. See BuildRareWords.py.
/// The directory is shared: each word occurs once under the spelling minus
/// its last letter. A hash is only a directory key; check every letter against
/// the actual syllables of the selected word before returning anything.
enum RareWords {
    struct Hit: Equatable {
        let text: String
        /// Quantized 8 * ln(word count), on the same scale as Lattice.
        let score: Int
    }
    typealias Result = (exact: Hit?, tail: Hit?)

    private final class Map {
        let owner: NSData
        let index: UnsafePointer<Int32>
        let relative: UnsafePointer<UInt8>
        let symbols: UnsafePointer<UInt64>
        let body: UnsafeRawPointer
        let count: Int
        let length: Int

        init?() {
            let url: URL
            if let file = Bundle.main.url(forResource: "rare", withExtension: "bin") {
                url = file
            } else if Bundle.main.bundleURL.pathExtension != "app" {
                url = URL(fileURLWithPath: ".build/tables/rare.bin")
            } else { return nil }
            let start = 32 + 2048 * 4 + 131072
            guard let file = try? NSData(contentsOf: url, options: .alwaysMapped),
                  file.length >= start + 8 else { return nil }
            let h = file.bytes.assumingMemoryBound(to: UInt32.self)
            let n = Int(h[2]), bytes = Int(h[3])
            guard h[0] == 0x34575259, Int(h[1]) == file.length,
                  n > 0, n <= 8192, h[4] == 131072, h[6] == 64, h[7] == 8,
                  file.length == start + n * 8 + bytes + 8 else { return nil }
            owner = file
            index = (file.bytes + 32).assumingMemoryBound(to: Int32.self)
            relative = (file.bytes + 32 + 2048 * 4).assumingMemoryBound(to: UInt8.self)
            symbols = (file.bytes + start).assumingMemoryBound(to: UInt64.self)
            body = file.bytes + start + n * 8
            count = n
            length = bytes
        }
        @inline(__always) func offset(_ i: Int) -> Int {
            Int(index[i >> 6]) + Int(relative[i]) + 8 * (i & 63)
        }
        private static let pairScores: [Int] = [25,33,37,40,43,46,49,52,55,58,61,65,69,74,80,88]

        // Descriptors indexed by the seven low bits. Fields from bit zero:
        // bytes, length, subsequent ID width, ID start, first and later masks,
        // first ID width, score shift, score mask and score base.
        private static let formats: [UInt64] = [
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x341f6dffe7ff9c47,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x327f75ffffffbc36,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x00ff77ffffffcd48,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x00ffb7ffffffdd14,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x341f6dffe7ff9c47,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x327f75ffffffbc36,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x00ff77ffffffcd48,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x001ff7ffffffbd25,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x341f6dffe7ff9c47,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x327f75ffffffbc36,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x00ff77ffffffcd48,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x00ffb7ffffffdd14,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x341f6dffe7ff9c47,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x327f75ffffffbc36,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x00ff77ffffffcd48,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x321eecffe7ff7b35, 0x001ef5ffffff7c24,
            0x3302a47fe1ff3a34, 0x3502a83fe3ff3945, 0x3502ecffe7ff4b46, 0x327ff7ffffffdd37,
        ]

        @inline(__always) func find(_ low: UInt64, _ high: UInt64, _ bits: Int,
                                    _ hash: UInt64, _ extend: Bool) -> Hit? {
            let bucket = Int((hash ^ (hash >> 29)) >> 47)
            var pos = offset(bucket)
            let end = bucket == 131071 ? length : offset(bucket + 1)
            guard pos >= 0, end <= length, pos < end, end - pos <= 4096 else { return nil }
            rows: while pos < end {
                // The compiler adds an eight-byte zero pad after the last entry.
                let record = body.loadUnaligned(fromByteOffset: pos, as: UInt64.self)
                let desc = Self.formats[Int(record & 127)]
                pos += Int(desc & 15)
                guard pos <= end else { return nil }
                let n = Int((desc >> 4) & 15)
                var width = (desc >> 42) & 15
                var mask = (desc >> 16) & 8191
                var ids = record &>> ((desc >> 12) & 15)
                var lo = low, hi = high, left = bits, word: UInt64 = 0
                for j in 0..<n {
                    let id = Int(ids & mask)
                    guard id < count else { return nil }
                    let entry = symbols[id]
                    let size = Int((entry >> 32) & 31)
                    let take = extend && j == n - 1 ? size - 5 : size
                    guard size >= 5, size <= 30, take <= left,
                          (lo ^ entry) & ((UInt64(1) &<< take) &- 1) == 0 else { continue rows }
                    word |= (entry >> 48) &<< (j &* 16)
                    left -= take
                    lo = (lo &>> take) | ((hi &<< (60 - take)) & 0x0fffffffffffffff)
                    hi &>>= take
                    ids &>>= width
                    mask = (desc >> 29) & 8191
                    width = (desc >> 8) & 15
                }
                if left == 0 {
                    let score = (record &>> ((desc >> 46) & 7)) & ((desc >> 49) & 127)
                    let value = n == 2 ? Self.pairScores[Int(score)] : Int((desc >> 56) + score)
                    let text = withUnsafeBytes(of: word) {
                        String(decoding: $0.bindMemory(to: UInt16.self).prefix(n), as: UTF16.self)
                    }
                    return Hit(text: text, score: value)
                }
            }
            return nil
        }
    }
    private static let mapped = Map()
    static func lookup(_ raw: String) -> Result {
        let n = raw.utf8.count
        guard n >= 2, n <= 20, let map = mapped else { return (nil, nil) }
        var prev: UInt64 = 0, hash: UInt64 = 0, low: UInt64 = 0, high: UInt64 = 0, bits = 0
        for c in raw.utf8 {
            guard c >= 97 && c <= 122 else { return (nil, nil) }
            prev = hash
            hash = (hash &+ UInt64(c)) &* 0x9e3779b97f4a7c15
            if bits < 60 { low |= UInt64(c - 96) &<< bits }
            else { high |= UInt64(c - 96) &<< (bits - 60) }
            bits += 5
        }
        return (map.find(low,high,bits,prev,false), map.find(low,high,bits,hash,true))
    }
}
