import Foundation

// A generation-checked text judgment can shorten or extend a pause, but
// cannot finalize any audio or authorize insertion on its own.
enum EndpointHint { case waiting, finished, continuing, unknown }

/// Local end-of-utterance hint. Time is measured in captured samples, never in
/// websocket updates. The capture queue owns this state and the PCM it borrows.
struct SpeechSilence {
    private let frameSize: Int
    private let lowSlope: Double
    private let highSlope: Double
    private var lowByte: UInt8?
    private var count = 0, previous = 0
    private var sum = 0, power = 0, slope = 0
    private var minimum = 32767, maximum = -32768
    private var steady = 0, lowest = 0.0, highest = 0.0
    private var background = 0.0
    private var activity = 0, quiet = 0
    private var armed = false, awaitingNewSpeech = false
    private var hint: EndpointHint = .unknown
    private var sinceCaption = Int.max
    private var voicedPower = 0.0
    private var noiseLike = 0
    private var spectralLow=0.0, spectralHigh=0.0
    private var lastSpeech = 500
    private var onset = 0
    private var rampMin = 0.0, rampMax = 0.0
    private var noiseSlope=0.0
    private var weakActivity=0, tailHold=0, weakBudget=0
    private var shortPower=0.0, shortSlope=0.0
    private var lowContrast=0, strongRun=0
    private var dominantPause=0
    private var lastPeak=0.0
    private var resumed=0

    mutating func setEndpointHint(_ value:EndpointHint) {
        hint = value
    }

    init(rate: Int) {
        precondition(rate > 0 && rate.isMultiple(of: 50))
        frameSize = rate / 50 // 20 ms, including a full cycle of 50 Hz hum.
        // Approximate frequency limits for the ratio of difference power
        // to AC power. Reject low rumble and broadband hiss as speech onsets.
        let scale = 2 * Double.pi / Double(rate)
        lowSlope = (80 * scale) * (80 * scale)
        highSlope = (2700 * scale) * (2700 * scale)
    }

    /// A partial transcript can arm the detector for a quiet or short phrase.
    /// Revisions to a subtitle never restart an existing quiet interval.
    mutating func confirmSpeech() {
        hint = .unknown
        sinceCaption = 0
        weakBudget=0
        guard !armed, !awaitingNewSpeech else { return }
        armed = true
        quiet = 0
    }

    mutating func append(_ pcm: Data) -> Bool {
        pcm.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in append(bytes) }
    }

    mutating func append(_ bytes: UnsafeRawBufferPointer) -> Bool {
        guard !bytes.isEmpty else { return false }
        var offset = 0, ended = false
        if let first = lowByte {
            lowByte = nil
            let word = UInt16(first) | (UInt16(bytes[0]) << 8)
            ended = sample(Int(Int16(bitPattern: word)))
            offset = 1
        }
        while offset + 1 < bytes.count {
            let word = bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self)
            if sample(Int(Int16(littleEndian: word))) { ended = true }
            offset += 2
        }
        if offset < bytes.count { lowByte = bytes[offset] }
        return ended
    }

    // The largest intermediate is (480 * 32768)^2, well within a 64-bit Int.
    @inline(__always) private mutating func sample(_ value: Int) -> Bool {
        if count > 0 {
            let delta = value - previous
            slope += delta * delta
        }
        previous = value
        minimum = min(minimum, value)
        maximum = max(maximum, value)
        sum += value
        power += value * value
        count += 1
        guard count == frameSize else { return false }
        let ac = Double(power - sum * sum / count)
        let level = ac / Double(count)
        let inBand = Double(slope) > lowSlope * ac && Double(slope) < highSlope * ac
        let span = Double(maximum - minimum)
        let lowTone = Double(slope) < 4 * lowSlope * ac
        let timbre = Double(slope)/max(1,ac)
        minimum = 32767
        maximum = -32768
        count = 0
        power = 0
        slope = 0
        sum = 0

        // Model background power even for steady tones within the voice
        // band. Peak-to-peak amplitude alone cannot identify a motor or hum.
        if sinceCaption != .max { sinceCaption += 1 }
        let noise = span*span>16*level || lowTone
        let threshold = armed ? max(6,background*1.8) : max(16,background*3.5)
        let audible = inBand && level > threshold
        if armed {
            // A separate clock is reset only by sustained, foreground-level
            // audio. A stable caption with no new syllables can then end a
            // turn even when microphone gain raises the noise floor.
            dominantPause+=1
            let foreground = inBand && level>max(6,lastPeak*0.065)
            if foreground {
                resumed=min(8,resumed+1)
                if resumed>=4 && dominantPause>20 {hint = .unknown}
                if resumed>=4 || dominantPause<10 {
                    dominantPause=0
                }
            } else { resumed=max(0,resumed-2) }
            if foreground && resumed>=2 { lastPeak=max(lastPeak,level) }
            lastPeak *= 0.998
            quiet+=1
            lowContrast+=1
            let relative = voicedPower * 0.045
            strongRun = (level>relative && inBand) ? min(6,strongRun+1) : 0
            if strongRun>=4 || (lowContrast<9 && inBand && level>relative) {
                lowContrast=0
            }
            // A quiet voice over air noise may barely raise overall power.
            // Confirm a sustained change of spectral balance and loudness
            // before extending the pause. Keep the reference frozen on speech.
            shortPower += 0.32*(level-shortPower)
            shortSlope += 0.32*(timbre-shortSlope)
            let broadband = noiseSlope > lowSlope*110
            if weakBudget<34 && (quiet>55 || tailHold>0) && broadband && inBand && shortSlope<noiseSlope*0.87
                && shortPower>max(6,background*1.12) && shortPower<background*3.5 {
                weakActivity=min(8,weakActivity+1)
            } else {weakActivity=max(0,weakActivity-2)}
            if tailHold>0 {tailHold-=1}
            if weakActivity>=4 {
                if weakBudget==0 {dominantPause=0}
                quiet=0
                lowContrast=0
                tailHold=10
                weakBudget+=1
            }
        }
        lastSpeech = min(500,lastSpeech+1)
        voicedPower *= 0.995
        if audible {
            if steady == 0 || max(highest, level) > 2.6 * min(lowest, level) {
                lowest = level
                highest = level
                steady = 0
                noiseLike = 0
                spectralLow=timbre
                spectralHigh=timbre
            }
            lowest = min(lowest, level)
            highest = max(highest, level)
            steady += 1
            spectralLow=min(spectralLow,timbre)
            spectralHigh=max(spectralHigh,timbre)
            if noise {noiseLike+=1}
            // A sustained vowel can have almost flat energy while its
            // spectrum moves. Do not learn that syllable as the room floor.
            let stationary = spectralHigh < 2.5*spectralLow
            if (steady>=8 && stationary && (noiseLike>=steady-1 || (highest<1.5*lowest && span*span>9*level))) || (steady>=33 && stationary) {
                background = (lowest+highest)*0.5
                if armed {quiet=max(quiet,steady)}
                steady=0
                activity=0
                onset=0
            } else {
                activity = min(10,activity+1)
                if onset==0 {rampMin=level;rampMax=level}
                rampMin=min(rampMin,level)
                rampMax=max(rampMax,level)
                onset += 1
                let changing = highest>lowest*1.7 || steady<7
                if (activity>=8 && (changing || span*span<=9*level)) ||
                    (onset>=5 && !noise && level>64 && rampMax>1.6*rampMin) {
                    armed=true
                }
                let strong = level>voicedPower*0.015 || background<1
                if (onset>=4 || lastSpeech<10 || (onset>=2 && !noise && level>voicedPower*0.12)) && (strong || (!noise && level>background*3.5)) {
                    if background<1 && !noise && level>6 {lowContrast=0;dominantPause=0}
                    if resumed>=6 && !noise && level>lastPeak*0.12 {weakBudget=0}
                    awaitingNewSpeech=false
                    quiet=0
                    lastSpeech=0
                    voicedPower=max(voicedPower,level)
                }
            }
        } else {
            steady=0
            if tailHold==0 {noiseSlope += 0.05 * (timbre-noiseSlope)}
            let adjustment=(level-background)*(tailHold==0 ? 0.10 : 0.01)
            background += min(adjustment, max(36,background*0.2))
            activity=max(0,activity-2)
            onset=0
        }
        guard armed else {return false}
        if onset>0 && onset<4 && quiet>=90 {return false}
        // Capped hysteresis avoids repeatedly extending the same pause.
        // If the last sustained foreground sound has already faded, ignore
        // a few clicks or automatic gain changes in the background.
        // At 50 frames/s, an unfinished thought gets 3.4s, a finished
        // one 1.9s. A delayed model can add at most 0.4s to a normal pause.
        let thresholdFrames:Int
        switch hint {
        case .finished: thresholdFrames=95
        case .continuing: thresholdFrames=170
        case .waiting: thresholdFrames=120
        case .unknown: thresholdFrames=100
        }
        if sinceCaption<25 && inBand && level>threshold {return false}
        let pause = quiet>=thresholdFrames && (hint != .finished || sinceCaption>=80)
            && (dominantPause>=thresholdFrames-8 || lastPeak<100 || quiet>=thresholdFrames+20)
        let fallback = lowContrast>=max(115,thresholdFrames) && sinceCaption>=80 && voicedPower>100 && strongRun==0
        let stable = sinceCaption != .max && sinceCaption >= (hint == .finished ? 86 : 115)
        let speechEnded = stable && dominantPause >= thresholdFrames && lastPeak>100 && resumed==0
            && (weakBudget==0 || quiet>=90 || dominantPause>=145)
        guard pause || fallback || speechEnded else {return false}
        dominantPause=0;lastPeak=0;resumed=0;sinceCaption = .max
        armed=false
        awaitingNewSpeech=true
        quiet=0
        hint = .unknown
        lowContrast=0
        voicedPower=0
        weakActivity=0;tailHold=0;weakBudget=0;shortSlope=0;shortPower=0
        return true
    }
}
