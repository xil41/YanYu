import AVFoundation
import Foundation
#if OFFLINE_CHECKS
import AppKit
#endif

// Stand-in for a microphone frame; Core Media owns the copied bytes.
func speechFrame(_ bytes: Data) -> CMBlockBuffer {
    var block: CMBlockBuffer?
    let code = CMBlockBufferCreateWithMemoryBlock(
        allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes.count,
        blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
        dataLength: bytes.count, flags: 0, blockBufferOut: &block
    )
    precondition(code == kCMBlockBufferNoErr)
    bytes.withUnsafeBytes { ptr in
        precondition(CMBlockBufferReplaceDataBytes(
            with: ptr.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0,
            dataLength: bytes.count
        ) == kCMBlockBufferNoErr)
    }
    return block!
}

#if !SPEECH_PERF
private func testUtterance(rate:Int) -> Data {
    let samples = (0..<(rate * 48 / 100)).map { i -> Int16 in
        let phase = 2 * Double.pi * 240 * Double(i) / Double(rate)
        return Int16(3000 * sin(phase)).littleEndian
    }
    return samples.withUnsafeBytes { Data($0) }
}

private func checkSilenceRecording() {
    for rate in [SpeechWire.rate, SpeechWire.liveRate] {
        let quiet = Data(count:rate * 4) // Exactly two seconds of mono PCM16.
        let voice = testUtterance(rate:rate)
        var streamed = Data()
        let stream: ((Data) -> Void)? = rate == SpeechWire.liveRate ? { streamed.append($0) } : nil
        let clip = SpeechWire.Recording(keywords:["QCD"],stream:stream,autoStop:true)
        precondition(clip.sampleRate == rate && clip.append(speechFrame(quiet)))
        precondition(!clip.silenceDetected)
        // Exercise odd byte splits across samples, 20 ms detection frames,
        // and 100 ms transport packets while preserving every original byte.
        precondition(clip.append(speechFrame(voice.prefix(13))))
        precondition(clip.append(speechFrame(voice.dropFirst(13))))
        precondition(clip.append(speechFrame(quiet.dropLast(1))))
        precondition(!clip.silenceDetected)
        precondition(clip.append(speechFrame(quiet.suffix(1))) && clip.silenceDetected)
        precondition(clip.append(speechFrame(voice)))
        let expected = quiet + voice + quiet
        precondition(clip.pcmBytes == expected.count)
        let body = try! clip.finish().get().httpBody!
        let header = SpeechWire.waveHeader(pcmBytes:expected.count,sampleRate:rate)
        precondition(body.range(of:header + expected) != nil)
        precondition(streamed == (stream == nil ? Data() : expected))

        // A substantive subtitle can confirm a quiet utterance below the
        // local threshold. Duplicate subtitle filtering is tested below.
        let soft = SpeechWire.Recording(keywords:[],stream:stream,autoStop:true)
        var weakSignal = Data(count:rate / 5)
        weakSignal[0] = 1
        precondition(soft.append(speechFrame(weakSignal)))
        precondition(soft.append(speechFrame(quiet)) && !soft.silenceDetected)
        soft.confirmSpeech()
        precondition(soft.append(speechFrame(quiet.prefix(rate * 2))) && !soft.silenceDetected)
        precondition(soft.append(speechFrame(quiet.suffix(rate * 2))) && soft.silenceDetected)
        _ = try! soft.finish().get()

        let manual = SpeechWire.Recording(keywords:[],stream:stream)
        manual.confirmSpeech()
        precondition(manual.append(speechFrame(voice + quiet)) && !manual.silenceDetected)
    }
}

#if OFFLINE_CHECKS
// Deliver through SpeechCapture, including its asynchronous end notification.
// No shortcuts to a synthetic endpoint decision are used in these tests.
@MainActor private func checkCapturedSpeech() {
    let cloud = DictationFixture(), s = Session(assistant:cloud), prefs = Options.shared
    let mic = s.speech
    let original = (prefs.key,prefs.autoStop,prefs.realtime,prefs.polishVoice,prefs.handsFree)
    precondition(!prefs.online)
    prefs.key = "voice-example"
    prefs.polishVoice = false
    prefs.handsFree = false
    defer {
        s.stop()
        (prefs.key,prefs.autoStop,prefs.realtime,prefs.polishVoice,prefs.handsFree) = original
    }
    var commits = [String]()
    s.onCommit = { commits.append($0) }
    func wait(_ ready: () -> Bool) {
        let end = Date().addingTimeInterval(2)
        while !ready() && Date() < end { RunLoop.main.run(until:Date().addingTimeInterval(0.003)) }
        precondition(ready())
    }
    func key(_ code:UInt16) {
        let chars = code == 49 ? " " : "\u{1b}"
        let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
            windowNumber:0,context:nil,characters:chars,charactersIgnoringModifiers:chars,
            isARepeat:false,keyCode:code)!
        precondition(s.handle(event))
    }
    func start(_ auto:Bool, live:Bool) {
        s.reset()
        prefs.autoStop = auto
        prefs.realtime = live
        s.voiceButton()
        precondition(mic.isRecording && mic.automaticStopEnabled == auto)
    }
    for live in [false,true] {
        let rate = live ? SpeechWire.liveRate : SpeechWire.rate
        let voice = speechFrame(testUtterance(rate:rate))
        let quiet = speechFrame(Data(count:rate * 4))
        let first = commits.count
        start(true,live:live)
        mic.simulatePCM(voice)
        mic.simulatePCM(quiet)
        wait { mic.simulatedPrepared }
        precondition(mic.awaitingVerification && !mic.isRecording && s.note.hasPrefix("已停录 · 校对中"))
        key(49)
        precondition(mic.awaitingVerification && commits.count == first)
        mic.simulateResult("整段校对完成。")
        precondition(s.buffer.voice && commits.count == first)
        key(49)
        precondition(commits.count == first + 1 && commits.last == "整段校对完成。")

        // With automatic stopping off, PCM silence does not submit anything.
        start(false,live:live)
        mic.simulatePCM(voice)
        mic.simulatePCM(quiet)
        RunLoop.main.run(until:Date().addingTimeInterval(0.01))
        precondition(mic.isRecording && !mic.atLimit && !mic.simulatedPrepared)
        key(49)
        wait { mic.simulatedPrepared }
        key(53)
        mic.simulateResult("已取消的手动转写")
        precondition(!mic.isBusy && !s.visible && commits.count == first + 1)

        // Space races an endpoint already enqueued on the main dispatch queue.
        start(true,live:live)
        mic.simulatePCM(voice)
        mic.simulatePCM(quiet)
        key(49)
        key(49)
        wait { mic.simulatedPrepared }
        precondition(mic.awaitingVerification && commits.count == first + 1)
        key(53)
        start(true,live:live)
        mic.simulatePCM(voice)
        mic.simulatePCM(quiet)
        key(53)
        start(true,live:live)
        RunLoop.main.run(until:Date().addingTimeInterval(0.01))
        precondition(mic.isRecording && !mic.atLimit && !mic.simulatedPrepared)
        key(53)
    }

    // No frame yet is not a dropout. Start the clock on the last valid frame.
    start(true,live:true)
    mic.simulateHeartbeat(atNanoseconds:4_000_000_000)
    mic.simulatePCM(speechFrame(testUtterance(rate:24_000)),atNanoseconds:5_000_000_000)
    mic.simulateHeartbeat(atNanoseconds:7_999_999_999)
    mic.simulatePCM(speechFrame(Data(count:480)),atNanoseconds:8_000_000_000)
    RunLoop.main.run(until:Date().addingTimeInterval(0.01))
    precondition(!mic.atLimit && mic.isRecording)
    mic.simulateHeartbeat(atNanoseconds:11_000_000_000)
    mic.simulateHeartbeat(atNanoseconds:12_000_000_000)
    wait { mic.interrupted }
    key(49)
    precondition(mic.atLimit && !mic.awaitingVerification && !mic.simulatedPrepared)
    s.voiceButton()
    wait { mic.simulatedPrepared }
    key(53)
    precondition(!mic.interrupted && !mic.isBusy && commits.count == 2)

    // Isolate subtitle progression from the semantic assistant. A new word
    // or a same-length correction must revoke a stale "continuing" hint.
    let subtitle = SpeechSession()
    var soft = Data(count:4800)
    soft[0] = 1
    let low = speechFrame(soft), pause = speechFrame(Data(count:96_000))
    subtitle.simulateRecording(live:true)
    subtitle.simulatePCM(low)
    subtitle.simulateCaption("  … ！")
    subtitle.simulatePCM(pause)
    RunLoop.main.run(until:Date().addingTimeInterval(0.01))
    precondition(subtitle.isRecording)
    subtitle.simulateCaption("你好")
    subtitle.setEndpointHint(.continuing)
    for text in ["你好","你 好。","你好！！"] { subtitle.simulateCaption(text) }
    subtitle.simulatePCM(pause)
    RunLoop.main.run(until:Date().addingTimeInterval(0.01))
    precondition(subtitle.isRecording)
    subtitle.cancel()
    for replacement in ["您好","你好，世界"] {
        subtitle.simulateRecording(live:true)
        subtitle.simulatePCM(low)
        subtitle.simulateCaption("你好")
        subtitle.setEndpointHint(.continuing)
        subtitle.simulateCaption(replacement)
        subtitle.simulatePCM(pause)
        wait { subtitle.simulatedPrepared }
        subtitle.cancel()
    }
    print("Capture queue, automatic/manual endpoint, Space, cancellation, interrupted audio and revised captions passed")
}

@MainActor private func checkSpeechStopRace() {
    let speech = SpeechSession()
    var results = [String](), status = [String]()
    speech.onResult = { results.append($0) }
    speech.onStatus = { status.append($0) }
    speech.simulateRecording()
    speech.simulateSilence()
    precondition(speech.awaitingVerification && !speech.isRecording && status.last?.contains("静音") == true)
    let count = status.count
    speech.finish()
    speech.simulateSilence()
    precondition(status.count == count)
    speech.simulateResult("校对完成")
    speech.simulateResult("重复回调")
    precondition(!speech.isBusy && results == ["校对完成"])
    speech.simulateRecording()
    speech.simulateLimit()
    speech.simulateSilence()
    precondition(speech.atLimit && !speech.awaitingVerification)
    speech.finish()
    precondition(speech.awaitingVerification)
    speech.cancel()
    speech.simulateResult("已取消")
    precondition(!speech.isBusy && results.count == 1)
    speech.simulateRecording()
    speech.canContinueVoice = { false }
    speech.simulateSilence()
    precondition(!speech.isBusy && !speech.canRetry)
    // A client check may re-enter the input method and change sessions.
    speech.simulateRecording()
    speech.canContinueVoice = { [weak speech] in speech?.simulateRecording(); return true }
    speech.simulateSilence()
    precondition(speech.isRecording && !speech.awaitingVerification)
    speech.cancel()
}
#endif

// Pure in-memory fixtures only. No audio device, network or account access.
func runSpeechChecks() {
    checkSilenceRecording()
    #if OFFLINE_CHECKS
    MainActor.assumeIsolated {
        checkCapturedSpeech()
        checkSpeechStopRace()
    }
    #endif
    let pcm = Data([0, 0, 0x01, 0, 0xff, 0x7f, 0, 0x80])
    let header = SpeechWire.waveHeader(pcmBytes: pcm.count)
    let expected = Data([
        82, 73, 70, 70, 44, 0, 0, 0, 87, 65, 86, 69, 102, 109, 116, 32,
        16, 0, 0, 0, 1, 0, 1, 0, 128, 62, 0, 0, 0, 125, 0, 0, 2, 0, 16, 0,
        100, 97, 116, 97, 8, 0, 0, 0
    ])
    precondition(header == expected)
    precondition(SpeechWire.maxSeconds == 300 && SpeechWire.maxBytes == 9_600_000)

    // Test the actual recorder and multipart framing, without a capture device.
    for bytes in [Data(repeating: 1, count: 3198), Data(count: 6400), Data(count: 3201)] {
        let bad = SpeechWire.Recording(keywords: [])
        precondition(bad.append(speechFrame(bytes)))
        if case .success = bad.finish() { preconditionFailure("Invalid clip accepted") }
    }

    let clip = SpeechWire.Recording(
        keywords: ["QCD", " 重整化 ", "<bad>", "bad\r\nterm", " ", String(repeating: "x", count: 129)]
    )
    let segment = Data(repeating: 0x2d, count: 3192)
    precondition(clip.append(speechFrame(pcm)))
    precondition(clip.append(speechFrame(segment)))
    let prepared = try! clip.finish().get()
    precondition(prepared.value(forHTTPHeaderField: "Authorization") == nil)
    let request = SpeechWire.authorized(prepared, apiKey: "in-memory-test-token")
    precondition(request.url?.absoluteString == "https://api.openai.com/v1/audio/transcriptions")
    precondition(request.httpMethod == "POST")
    precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer in-memory-test-token")
    let contentType = request.value(forHTTPHeaderField: "Content-Type")!
    let prefix = "multipart/form-data; boundary="
    precondition(contentType.hasPrefix(prefix))
    let boundary = contentType.dropFirst(prefix.count)
    let body = request.httpBody!
    let text = String(decoding: body, as: UTF8.self)
    precondition(text.hasPrefix("--\(boundary)\r\n"))
    precondition(text.hasSuffix("\r\n--\(boundary)--\r\n"))
    precondition(text.contains("name=\"model\"\r\n\r\ngpt-transcribe\r\n"))
    precondition(text.contains("name=\"languages[]\"\r\n\r\nzh\r\n"))
    precondition(text.contains("name=\"languages[]\"\r\n\r\nen\r\n"))
    precondition(!text.contains("name=\"language\"") && !text.contains("in-memory-test-token"))
    precondition(text.contains("name=\"keywords[]\"\r\n\r\nQCD\r\n"))
    precondition(text.contains("name=\"keywords[]\"\r\n\r\n重整化\r\n"))
    precondition(text.components(separatedBy: "name=\"keywords[]\"").count == 3)
    precondition(text.contains("name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n"))
    let full = pcm + segment
    precondition(body.range(of: SpeechWire.waveHeader(pcmBytes: full.count) + full) != nil)
    // The websocket receives every sample once, including the unaligned tail.
    var packets = [Data]()
    let live = SpeechWire.Recording(keywords:[],stream:{ packets.append($0) })
    let frames = Data((0..<10_018).map { UInt8(truncatingIfNeeded:$0) })
    for r in [0..<16,16..<4000,4000..<10_018] {
        precondition(live.append(speechFrame(frames.subdata(in:r))))
    }
    precondition(packets.count == 2 && packets.allSatisfy { $0.count == 4800 })
    let upload = try! live.finish().get().httpBody!
    precondition(packets.count == 3 && packets[2].count == 418 && packets.reduce(Data(),+) == frames)
    let liveHeader = SpeechWire.waveHeader(pcmBytes:frames.count,sampleRate:24000)
    precondition(upload.range(of:liveHeader+frames) != nil && live.capacity == 14_400_000)
    // Cross the limit mid-frame, then simulate extra delivery after the limit.
    let maxClip = SpeechWire.Recording(keywords: [])
    let block = speechFrame(Data(repeating: 18, count: 32_000))
    precondition(maxClip.append(speechFrame(pcm)))
    for _ in 0...300 { precondition(maxClip.append(block)) }
    precondition(maxClip.pcmBytes == SpeechWire.maxBytes)
    let maxBody = try! maxClip.finish().get().httpBody!
    let offset = maxBody.range(of: SpeechWire.waveHeader(pcmBytes: SpeechWire.maxBytes))!.lowerBound
    let end = offset + 44 + SpeechWire.maxBytes
    precondition(maxBody[end] == 13 && maxBody[end+1] == 10)
    precondition(maxBody[(offset+44)..<end].starts(with: pcm))
    precondition(maxBody[(offset+44+pcm.count)..<end].allSatisfy { $0 == 18 })
    let wav = maxBody.subdata(in: offset..<end)
    let decoder = try? AVAudioPlayer(data: wav, fileTypeHint: AVFileType.wav.rawValue)
    precondition(decoder?.duration == 300 && decoder?.numberOfChannels == 1)

    let json = Data(#"{"text":"  检查 QCD 的 running coupling。\n","languages":[{"code":"zh"},{"code":"en"}]}"#.utf8)
    let transcript = try? SpeechWire.transcript(json, status: 200)
    precondition(transcript == "检查 QCD 的 running coupling。")
    for status in [302, 400, 401, 403, 429, 500] {
        precondition((try? SpeechWire.transcript(json, status: status)) == nil)
    }
    for invalid in ["", "{}", #"{"text":"  "}"#, #"{"error":{"message":"private response"}}"#] {
        precondition((try? SpeechWire.transcript(Data(invalid.utf8), status: 200)) == nil)
    }
    precondition(SpeechWire.canRetry(error: URLError(.timedOut), status: nil))
    precondition(SpeechWire.canRetry(error: nil, status: 503))
    precondition(!SpeechWire.canRetry(error: URLError(.cancelled), status: nil))
    precondition(!SpeechWire.canRetry(error: URLError(.serverCertificateUntrusted), status: nil))
    precondition(!SpeechWire.canRetry(error: nil, status: 401))
    precondition(!SpeechWire.canRetry(error: nil, status: 429))
}
#endif
