import Foundation

func runSpeechSilenceChecks() {
    for rate in [16_000, 24_000] {
        let ms = rate / 1000
        func sound(_ duration: Int, _ amplitude: Double, hz: Double = 200) -> Data {
            var data = Data(capacity: duration * ms * 2)
            for i in 0..<(duration * ms) {
                let angle = 2.0 * Double.pi * hz * Double(i) / Double(rate)
                let word = UInt16(bitPattern: Int16(amplitude * sin(angle)))
                data.append(UInt8(truncatingIfNeeded: word))
                data.append(UInt8(truncatingIfNeeded: word >> 8))
            }
            return data
        }
        func silence(_ duration: Int) -> Data {
            Data(repeating: 0, count: duration * ms * 2)
        }
        let quiet = silence(2000), voice = sound(460, 3200), soft = sound(360, 38)

        // Startup, fan rumble, constant DC, full-scale clicks and a short
        // isolated tone must never be enough to start a countdown.
        var detector = SpeechSilence(rate: rate)
        var click = silence(40)
        click.replaceSubrange(0..<4, with: [0, 128, 255, 127])
        for input in [quiet, sound(1000, 300, hz: 50), quiet,
                      sound(1300, 650, hz: 60), quiet,
                      Data(repeating: 80, count: rate), quiet, click, quiet,
                      sound(60, 3100), quiet] {
            precondition(!detector.append(input))
        }

        // Pause to think, resume softly, then finish. Unaligned, odd-sized
        // slices exercise the same logic as a multipart body at any byte offset.
        let phrase = voice + silence(1700) + soft
        var bytes = Data([0xFF])
        bytes.append(phrase)
        bytes.append(quiet)
        let sizes = [1, 11, 2 * ms * 10, 127, 2 * ms * 33 + 1, 5]
        var cursor = 1, k = 0
        while cursor < bytes.count - 1 {
            let end = min(bytes.count - 1, cursor + sizes[k % sizes.count])
            precondition(!detector.append(bytes[cursor..<end]))
            cursor = end
            k += 1
        }
        precondition(!detector.append(Data()))
        let ended = bytes.withUnsafeBytes { (base: UnsafeRawBufferPointer) in
            detector.append(UnsafeRawBufferPointer(rebasing: base[cursor...]))
        }
        precondition(ended)
        detector.confirmSpeech()
        precondition(!detector.append(quiet))
        // Fresh speech rearms the same instance. A click during the tail
        // should not postpone the endpoint by another two seconds.
        precondition(!detector.append(voice + silence(1300) + click + silence(640)))
        precondition(detector.append(silence(20)))

        // A short/quiet transcript may arrive even if local energy alone
        // would not arm the detector. Deltas are not new acoustic events.
        var confirmed = SpeechSilence(rate: rate)
        precondition(!confirmed.append(quiet))
        confirmed.confirmSpeech()
        for _ in 0..<19 {
            precondition(!confirmed.append(silence(100)))
            confirmed.confirmSpeech()
        }
        precondition(confirmed.append(silence(100)))
        precondition(!confirmed.append(quiet))

        // A nonzero steady noise floor may persist after the speaker pauses.
        var noisy = SpeechSilence(rate: rate)
        let hum = sound(1000, 64, hz: 50)
        precondition(!noisy.append(hum + hum + hum))
        precondition(!noisy.append(voice + hum))
        precondition(noisy.append(hum))

        // Filtered, repeatable noise with energy inside the speech band.
        var fan = Data(), seed: UInt32 = 1789, last = 0
        for _ in 0..<rate {
            seed = seed &* 1664525 &+ 1013904223
            last = (last * 7 + Int(seed >> 24) - 128) / 8
            let word = UInt16(bitPattern: Int16(last * 8))
            fan.append(UInt8(truncatingIfNeeded: word))
            fan.append(UInt8(truncatingIfNeeded: word >> 8))
        }
        var room = SpeechSilence(rate: rate)
        precondition(!room.append(fan + fan + quiet))
        precondition(!room.append(voice + fan))
        precondition(room.append(fan))
    }
    print("PCM endpoint checks passed at 16 and 24 kHz")
}
