import Foundation
import Dispatch

private struct PinyinSample {
    let group: String
    let keys: String
    let target: String
}

private struct KeyUpdate {
    let nanos: UInt64
    let page: [String]
}

private struct PinyinTrial {
    let sample: PinyinSample
    let updates: [KeyUpdate]
    var firstFive: ArraySlice<String> { (updates.last?.page ?? []).prefix(5) }
    var topOne: Bool { firstFive.first == sample.target }
    var topFive: Bool { firstFive.contains(sample.target) }
    var relaxed: Bool {
        guard let first = firstFive.first else { return false }
        return first.filter { !$0.isWhitespace } == sample.target.filter { !$0.isWhitespace }
    }
}

private func benchmarkFailure(_ message: String) -> Never {
    FileHandle.standardError.write(Data("拼音基准测试失败：\(message)\n".utf8))
    exit(EXIT_FAILURE)
}

private func readPinyinSamples() -> [PinyinSample] {
    let input = URL(fileURLWithPath: #file).deletingLastPathComponent()
        .appendingPathComponent("Benchmark/pinyin.tsv")
    let urls = [URL(fileURLWithPath: "Tests/Benchmark/pinyin.tsv"), input]
    guard let file = urls.first(where: { FileManager.default.isReadableFile(atPath: $0.path) })
    else { benchmarkFailure("找不到 Tests/Benchmark/pinyin.tsv，请从项目根目录运行") }
    let contents: String
    do { contents = try String(contentsOf: file, encoding: .utf8) }
    catch { benchmarkFailure("\(file.lastPathComponent) 读取错误，\(error.localizedDescription)") }
    let lines = contents.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
    var samples: [PinyinSample] = []
    for (index, line) in lines.enumerated() {
        if line.isEmpty && index == lines.count - 1 { continue }
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard fields.count == 3 && fields.allSatisfy({ !$0.isEmpty }) else {
            benchmarkFailure("第 \(index + 1) 行应有三列非空字段")
        }
        samples.append(PinyinSample(group: String(fields[0]), keys: String(fields[1]),
                                    target: String(fields[2])))
    }
    guard !samples.isEmpty else { benchmarkFailure("无有效样本") }
    print("样本文件\t\(file.lastPathComponent)")
    return samples
}

private func benchMillis(_ nanos: UInt64) -> String {
    String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), Double(nanos) / 1_000_000)
}

private func printPinyinStats(_ label: String, _ trials: [PinyinTrial]) {
    let times = trials.flatMap { $0.updates.map(\.nanos) }.sorted()
    // Nearest rank over individual keystrokes, not a mean of per-prompt percentiles.
    func percentile(_ p: Int) -> String { benchMillis(times[(times.count * p + 99) / 100 - 1]) }
    func hits(_ test: (PinyinTrial) -> Bool) -> String {
        let n = trials.filter(test).count
        return "\(n)/\(trials.count) (" + String(format: "%.1f%%", 100 * Double(n) / Double(trials.count)) + ")"
    }
    print([label, hits(\.topOne), hits(\.topFive), hits(\.relaxed), String(times.count),
           percentile(50), percentile(95), percentile(99)].joined(separator: "\t"))
}

/// Run in a fresh, optimized process. Measures synchronous engine work, excluding UI and network.
func runBenchmarks() {
    let samples = readPinyinSamples()
    let start = DispatchTime.now().uptimeNanoseconds
    let engine = PinyinEngine()
    let engineReady = DispatchTime.now().uptimeNanoseconds
    let composition = Composition(engine: engine)
    let ready = DispatchTime.now().uptimeNanoseconds

    var trials: [PinyinTrial] = []
    trials.reserveCapacity(samples.count)
    for sample in samples {
        composition.cancel()
        composition.resetLearning()
        var updates: [KeyUpdate] = []
        updates.reserveCapacity(sample.keys.count)
        for key in sample.keys {
            let before = DispatchTime.now().uptimeNanoseconds
            composition.type(key)
            let page = composition.page
            let after = DispatchTime.now().uptimeNanoseconds
            updates.append(KeyUpdate(nanos: after - before, page: page))
        }
        trials.append(PinyinTrial(sample: sample, updates: updates))
    }
    composition.cancel()
    composition.resetLearning()

    print("初始化（毫秒）\t引擎 \(benchMillis(engineReady - start))\t含组字器 \(benchMillis(ready - start))")
    print("每键耗时从 type 调用前到读取 page 返回，含首次按键，不含界面绘制和网络。")
    print("类别\t首选\t前五\t首选忽略空白\t按键数\tp50(ms)\tp95(ms)\tp99(ms)")
    var seen = Set<String>()
    for sample in samples where seen.insert(sample.group).inserted {
        printPinyinStats(sample.group, trials.filter { $0.sample.group == sample.group })
    }
    printPinyinStats("合计", trials)

    print("首选未中\t键序\t目标\t目标排名\t实际候选（至多五项）")
    for trial in trials where !trial.topOne {
        let rank = trial.firstFive.firstIndex(of: trial.sample.target).map { String($0 + 1) } ?? "未进前五"
        let candidates = trial.firstFive.isEmpty ? "无候选" : trial.firstFive.joined(separator: " | ")
        print([trial.sample.group, trial.sample.keys, trial.sample.target, rank, candidates].joined(separator: "\t"))
    }
    if CommandLine.arguments.contains("--bench-trace") {
        print("题号\t类别\t已输入键序\t耗时(ns)\t更新后候选")
        for (index, trial) in trials.enumerated() {
            var prefix = ""
            for (key, update) in zip(trial.sample.keys, trial.updates) {
                prefix.append(key)
                print([String(index + 1), trial.sample.group, prefix, String(update.nanos),
                       update.page.joined(separator: " | ")].joined(separator: "\t"))
            }
        }
    }
}
