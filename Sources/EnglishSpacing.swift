import Foundation

/// Optional fallback for English runs not covered by the small built-in vocabulary.
/// The system word list stays on disk. There is no spell checker process, download,
/// persistent cache of typed words or per-editor copy of the lexicon.
enum EnglishSpacing {
    private static let dictionary = try? NSData(contentsOf:URL(fileURLWithPath:"/usr/share/dict/words"),
                                               options:.alwaysMapped)

    // The macOS list is case-insensitively sorted, one entry per line.
    // Bounds move by complete lines. An unavailable list is a normal miss.
    private static func contains(_ key:ArraySlice<UInt8>) -> Bool {
        var viable=false
        return contains(key,&viable)
    }
    private static func contains(_ key:ArraySlice<UInt8>, _ viable:inout Bool) -> Bool {
        guard key.count >= 4, let data = dictionary else { return false }
        let b = data.bytes.assumingMemoryBound(to:UInt8.self)
        var lo = 0, hi = data.length
        while lo < hi {
            var start = lo + (hi-lo)/2
            while start > lo && b[start-1] != 10 { start -= 1 }
            var end = start
            var index = key.startIndex
            var order = 0
            // Only a lower bound needs the next line's address. A known
            // upper bound never needs to walk the remaining letters.
            while end < hi && b[end] != 10 {
                if index == key.endIndex {viable=true;order=1;break}
                let c=b[end]
                order=Int((65...90).contains(c) ? c+32:c) - Int(key[index])
                if order != 0 { break }
                index+=1
                end+=1
            }
            if order==0 && index==key.endIndex {viable=true;return true}
            if order>0 {hi=start}
            else {
                while end<hi && b[end] != 10 {end+=1}
                lo=end+1
            }
        }
        return false
    }

    static func isSingleWord(_ text:String) -> Bool {
        guard text.utf8.count <= 32 else { return false }
        return contains(Array(text.utf8)[...])
    }

    // Prefixes shared by successive keystrokes repeat nearly all English
    // lookups. Two bit masks per start offset cache only this composition.
    final class Lookups {
        private var previous=[UInt8]()
        private var rows=[(checked:UInt32,found:UInt32,deadAt:Int)]()
        func reset() {
            previous=[]
            rows.removeAll(keepingCapacity:true)
        }
        func prepare(_ bytes:[UInt8]) {
            if !bytes.starts(with:previous) {
                // A prefix miss only prunes a new lookup when every byte
                // that established the miss survived the edit.
                var keep=0
                let bound=min(bytes.count,previous.count)
                while keep<bound && bytes[keep]==previous[keep]{keep+=1}
                if rows.count>keep {rows.removeLast(rows.count-keep)}
                for i in max(0,keep-30)..<keep {
                    let length=keep-i
                    let mask=(UInt32(1) << (length+1)) &- 1
                    rows[i].checked &= mask
                    rows[i].found &= mask
                    if rows[i].deadAt>length {rows[i].deadAt=32}
                }
            }
            previous=bytes
            while rows.count<bytes.count {rows.append((0,0,32))}
        }
        @inline(__always) func limit(_ start:Int)->Int {rows[start].deadAt-1}
        func has(_ key:ArraySlice<UInt8>)->Bool {
            guard key.count<32, rows.indices.contains(key.startIndex) else {return EnglishSpacing.contains(key)}
            let i=key.startIndex, mask=UInt32(1)<<key.count
            // A miss after a real prefix (e.g. "compu") does not rule
            // out "computer". Only prune the row after a prefix miss.
            if key.count>=rows[i].deadAt {return false}
            if rows[i].checked & mask == 0 {
                var viable=false
                rows[i].checked |= mask
                if EnglishSpacing.contains(key,&viable) {rows[i].found |= mask}
                else if !viable && key.count>=4 {rows[i].deadAt=key.count}
            }
            return rows[i].found & mask != 0
        }
    }
    typealias Segment = (keys:String,literal:String?)

    /// Find one English run between valid pinyin boundaries. An exact word
    /// beats a decomposition (keyboard). Prefer a longer English span, then
    /// fewer spaces. The cap keeps this fallback off the path of long input.
    static func parts(_ token:String, engine:PinyinEngine, whole:Bool = false, cache:Lookups? = nil) -> [Segment]? {
        guard (4...64).contains(token.utf8.count), dictionary != nil,
              token.utf8.allSatisfy({ (97...122).contains($0) }) else { return nil }
        let bytes = Array(token.utf8), n = bytes.count
        let boundaries = engine.pinyinBoundaries(bytes)
        guard !boundaries[n] else { return nil }
        cache?.prepare(bytes)
        if cache?.has(bytes[...]) ?? contains(bytes[...]) { return [(token,token)] }
        // If the dictionary has no viable prefix at zero and no pinyin
        // boundary can start another English word, the DP is empty.
        if let cache,cache.limit(0)<4 && (whole || n<6 || !boundaries[2...(n-4)].contains(true)) {return nil}
        var cost = [Int](repeating:100,count:n+1)
        var previous = [Int](repeating:0,count:n+1)
        var origin = [Int](repeating:n+1,count:n+1)
        cost[0] = 0
        origin[0] = 0
        for start in 0...(n-4) {
            if !whole && start >= 2 && boundaries[start] && cost[start] == 100 {
                cost[start] = 0
                origin[start] = start
            }
            guard cost[start] < 8 else { continue }
            let last = min(n,start+min(20,cache?.limit(start) ?? 20))
            if last<start+4 {continue}
            for end in (start+4)...last where end != n-1 {
                guard origin[start] < origin[end] ||
                      (origin[start] == origin[end] && cost[start]+1 < cost[end]),
                      (cache?.has(bytes[start..<end]) ?? contains(bytes[start..<end])) else { continue }
                origin[end] = origin[start]
                cost[end] = cost[start]+1
                previous[end] = start
            }
        }
        var best:Int?
        var length = 0
        for end in (4...n).reversed() where cost[end] > 0 && cost[end] < 100 {
            let span = end-origin[end]
            guard span > length else { continue }
            if origin[end] > 0 || end < n {
                guard !whole, span >= 5,
                      end == n || engine.isFullPinyin(Array(bytes[end...])),
                      !engine.isFullPinyin(Array(bytes[origin[end]..<end])) else { continue }
            }
            best = end
            length = span
        }
        guard let finish = best else { return nil }
        var end = finish
        var words:[String] = []
        while end > origin[finish] {
            let start = previous[end]
            words.append(String(decoding:bytes[start..<end],as:UTF8.self))
            end = start
        }
        var result = [Segment]()
        if end > 0 { result.append((String(token.prefix(end)),nil)) }
        result.append((String(decoding:bytes[end..<finish],as:UTF8.self),words.reversed().joined(separator:" ")))
        if finish < n { result.append((String(token.dropFirst(finish)),nil)) }
        return result
    }
}
