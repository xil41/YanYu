#if SPEECH_PERF
import AVFoundation
import Darwin
import Foundation

// Run in a fresh process for each length. No microphone, disk audio or network.
// swiftc -O -whole-module-optimization -D SPEECH_PERF Sources/Realtime.swift Sources/SpeechSilence.swift Sources/Speech.swift \
//     Tests/SpeechChecks.swift Tests/SpeechPerf.swift -o .build/SpeechPerf
// .build/SpeechPerf 300 [--live] [--auto-stop]
// For 0.1.0, use its Sources/Speech.swift and also pass -D SPEECH_BASELINE.
// Keep the two test files from this revision for both runs.
@main
struct SpeechPerf {
    static func main() {
        let seconds = Int(CommandLine.arguments.dropFirst().first ?? "300")!
        precondition((1...300).contains(seconds))
        let live = CommandLine.arguments.contains("--live")
        let rate = live ? 24_000 : 16_000
        let frameSize = rate * 2 / 100
        let frame = speechFrame(Data((0..<frameSize).map { UInt8(truncatingIfNeeded: $0) }))
        let count = seconds * 100
        let hints = ["FeynCalc", "LaTeX", "重整化", "QCD"]
        let key = "offline-fixture"
        let begin = DispatchTime.now().uptimeNanoseconds
        #if SPEECH_BASELINE
        // The capture loop and request construction in version 0.1.0.
        var pcm = Data()
        for _ in 0..<count {
            let n = min(CMBlockBufferGetDataLength(frame), SpeechWire.maxBytes - pcm.count)
            var bytes = Data(count: n)
            let status = bytes.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(frame, atOffset: 0, dataLength: n, destination: $0.baseAddress!)
            }
            precondition(status == kCMBlockBufferNoErr)
            pcm.append(bytes)
        }
        let captured = DispatchTime.now().uptimeNanoseconds
        precondition(pcm.count.isMultiple(of: 2) && pcm.count >= SpeechWire.bytesPerSecond / 10)
        precondition(pcm.contains(where: { $0 != 0 }))
        let req = SpeechWire.request(pcm: pcm, apiKey: key, keywords: hints)
        #else
        var packets = 0, sent = 0
        // Step through the real serializer in lockstep with the mock capture
        // queue. No socket, artificial backlog or network activity.
        var stream = RealtimeTurn()
        let consume: ((Data)->Void)? = live ? { packet in
            precondition(stream.enqueue(packet))
            guard let json = stream.next(), json.hasPrefix("{") else { preconditionFailure() }
            packets += 1
            sent += json.utf8.count
        } : nil
        if live {
            precondition(stream.receive(Data(#"{"type":"session.created"}"#.utf8)) == .configure)
            precondition(stream.receive(Data(#"{"type":"session.updated"}"#.utf8)) == .ready)
        }
        let recording = SpeechWire.Recording(keywords:hints,stream:consume,autoStop:CommandLine.arguments.contains("--auto-stop"))
        for _ in 0..<count { precondition(recording.append(frame)) }
        let captured = DispatchTime.now().uptimeNanoseconds
        let req = SpeechWire.authorized(try! recording.finish().get(), apiKey: key)
        #endif
        let done = DispatchTime.now().uptimeNanoseconds
        var usage = rusage()
        precondition(getrusage(RUSAGE_SELF, &usage) == 0)
        // Verify the entire payload after the timed region. The boundary is random.
        let body = req.httpBody!
        let expectedSize = count * frameSize
        #if SPEECH_BASELINE
        let riff = body.range(of: SpeechWire.waveHeader(pcmBytes: expectedSize))!
        #else
        if live {
            precondition(packets == seconds*10 && stream.finish())
            precondition(stream.next()?.contains("commit") == true)
            print("stream",packets,sent)
        }
        let riff = body.range(of: SpeechWire.waveHeader(pcmBytes:expectedSize,sampleRate:rate))!
        #endif
        let pcmEnd = riff.upperBound + expectedSize
        let bytes = body[riff.upperBound..<pcmEnd]
        precondition(bytes.enumerated().allSatisfy { i, byte in byte == UInt8(truncatingIfNeeded: i % frameSize) })
        let boundary = req.value(forHTTPHeaderField: "Content-Type")!.components(separatedBy: "boundary=").last!
        precondition(body[pcmEnd...] == Data("\r\n--\(boundary)--\r\n".utf8))
        precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer \(key)")
        print(seconds, body.count, usage.ru_maxrss, captured - begin, done - captured, done - begin)
    }
}
#endif
