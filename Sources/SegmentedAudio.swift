import AVFoundation
import Foundation

/// Captured on one serial queue. The microphone never gets restarted at a
/// paragraph boundary. Keep pre-roll and stop streaming through long pauses.
final class SegmentedAudio {
    static let maxSeconds = 30 * 60
    static let chunkSeconds = 45
    static let maxOutstanding = 3
    enum End { case limit, invalid, backlog }
    struct Chunk {
        let sequence: Int
        let seconds: Double
        let request: URLRequest? // No upload for digital silence.
        let overlaps: Bool
    }
    let rate: Int
    private let keywords: [String]
    private let frame: ((Int,Data) -> Bool)?
    private let chunk: (Chunk) -> Bool
    private(set) var totalBytes = 0
    private(set) var sequence = 0
    private var pcm = Data()
    private var sent = 0
    private var quietFrames = 0
    private var hasSound = false
    private let lowSlope: Double
    private let highSlope: Double
    // 600 ms of pre-roll at 24 kHz costs 28,800 bytes. Like Handy's
    // SmoothedVad, replay the retained lead once, only on a new onset.
    private static let preRollFrames = 6
    private(set) var idleBytes = 0
    private var noiseFloor = 0.0
    private var noiseFrames = 0
    private var floorIsHum = false
    private var overlap = Data()
    private var done = false
    private var stalledStream:Int?
    // Called only on the capture queue. A failed socket must not leave
    // the reader waiting for the regular 45-second hard boundary.
    func recoverStream(at index:Int) {
        if index==sequence && !done {stalledStream=index}
    }
    private var bytesPerSecond: Int { rate * 2 }
    private var stride: Int { bytesPerSecond / 10 }

    init(keywords: [String], frame: ((Int,Data) -> Bool)?, chunk: @escaping (Chunk) -> Bool) {
        self.rate = frame == nil ? SpeechWire.rate : SpeechWire.liveRate
        let angle = 2 * Double.pi / Double(rate)
        lowSlope = 2 * (1-cos(70*4*angle))
        highSlope = 2 * (1-cos(3600*angle))
        self.keywords = keywords
        self.frame = frame
        self.chunk = chunk
        pcm.reserveCapacity(rate * 2 * Self.chunkSeconds)
    }

    // A low level alone must not discard soft speech. Only reject digital
    // silence or a very low floor without in-band structure. Short voiced
    // onsets can arm the gate in a single frame. Once open, the gate keeps
    // every sample through the whole pause including unvoiced consonants.
    private func audible(_ bytes: UnsafeRawBufferPointer) -> Bool {
        let count=bytes.count/2
        guard count>0 else{return false}
        var power:Int64=0,sum:Int64=0,slope:Int64=0,slow:Int64=0,previous:Int64=0
        for i in 0..<count {
            let n=Int64(bytes.loadUnaligned(fromByteOffset:i*2,as:Int16.self))
            power += n*n
            sum += n
            if i>0 {let dy=n-previous;slope += dy*dy}
            if i>=4 {
                let prior=Int64(bytes.loadUnaligned(fromByteOffset:(i-4)*2,as:Int16.self))
                let dy=n-prior
                slow += dy*dy
            }
            previous=n
        }
        guard power>0 else{return false}
        let ac=Double(power-sum*sum/Int64(count))
        let level=Double(power)/Double(count)
        guard ac>0,count>=rate/50 else{return level>32*32}
        // A four-sample difference is less sensitive to 16-bit rounding of
        // quiet 50/60 Hz mains hum. The single-step difference detects hiss.
        let hum=Double(slow)<lowSlope*ac
        let hiss=Double(slope)>highSlope*ac
        guard hum || hiss else{return true}
        // Low-energy speech can be hidden by a stationary floor. Compare
        // short-window energy against uncorrelated hiss, and test for speech
        // above a periodic hum using the two common mains periods. This is
        // detection only: outgoing PCM is always the original recording.
        if count>=rate/20 {
            if hiss {
                let window=rate/2000
                var sums:Int64=0
                for start in Swift.stride(from:0,to:count-window+1,by:window) {
                    var partial:Int64=0
                    for i in start..<(start+window) {
                        partial+=Int64(bytes.loadUnaligned(fromByteOffset:i*2,as:Int16.self))
                    }
                    sums+=partial*partial
                }
                let mean=Double(sum)/Double(count)
                if Double(sums)-mean*mean*Double(window*count)>1.8*ac {return true}
            } else if hum {
                func residual(_ hz:Int)->Double {
                    let lag=(rate+hz/2)/hz
                    var value:Int64=0
                    for i in lag..<count {
                        let x=Int64(bytes.loadUnaligned(fromByteOffset:i*2,as:Int16.self))
                        let y=Int64(bytes.loadUnaligned(fromByteOffset:(i-lag)*2,as:Int16.self))
                        value += (x-y)*(x-y)
                    }
                    return Double(value)/Double(count-lag)
                }
                if min(residual(50),residual(60))>max(2.25,0.0004*level) {return true}
            }
        }
        if level<=32*32 {return false}
        // Adapt only to steady out-of-band sound. A quiet in-band onset
        // remains eligible regardless of the previous room noise floor.
        guard level<1_200*1_200 else{return true}
        if floorIsHum != hum || level<noiseFloor*0.78 || level>noiseFloor*1.24 {
            noiseFloor=level
            floorIsHum=hum
            noiseFrames=1
        } else {
            noiseFloor += (level-noiseFloor)*0.15
            noiseFrames+=1
        }
        // At the start of a piece the tentative floor is held in pre-roll.
        // Once speaking, require 300 ms of steady noise before counting quiet.
        return hasSound && noiseFrames<3
    }

    func append(_ block: CMBlockBuffer) -> End? {
        guard !done else {return .limit}
        let available = CMBlockBufferGetDataLength(block)
        guard available.isMultiple(of:2) else {return .invalid}
        let cap = Self.maxSeconds * bytesPerSecond
        var offset=0
        while offset < available && totalBytes < cap {
            let start=pcm.count
            let n=min(available-offset, stride-(start-sent), cap-totalBytes)
            pcm.count += n
            let copied=pcm.withUnsafeMutableBytes { b in
                CMBlockBufferCopyDataBytes(block,atOffset:offset,dataLength:n,
                    destination:b.baseAddress!.advanced(by:start))
            }
            guard copied == kCMBlockBufferNoErr else {return .invalid}
            totalBytes += n
            offset += n
            if pcm.count-sent == stride {
                guard drain() else {return .backlog}
                let frames=sent/stride
                // Favor a full trailing pause, then a shorter natural gap as
                // the budget shrinks. Never rewind or resend the live stream.
                let recovering=stalledStream==sequence
                let needed = recovering ? 3 : (frames<300 ? 9 : (frames<350 ? 5 : 3))
                let paused = frames>=40 && quietFrames>=needed
                if (paused && hasSound) || frames>=10*(recovering ? 8:Self.chunkSeconds) {
                    // Hard cuts may bisect a word. Give only the batch recognizer
                    // 400 ms of context when no usable pause was available.
                    guard seal(carry: !paused && quietFrames<2) else {return .backlog}
                }
            }
        }
        return totalBytes==cap ? .limit : nil
    }

    private func drain() -> Bool {
        guard sent<pcm.count else {return true}
        let wasOpen=hasSound
        // On a short final packet reuse the preceding *analysis* window.
        // Otherwise a few milliseconds of steady fan noise can look like
        // a fresh onset at Stop. No audio is replayed unless the gate opens.
        let analysisStart=wasOpen ? sent : max(0,pcm.count-stride)
        let voice=pcm.withUnsafeBytes { raw in
            audible(UnsafeRawBufferPointer(rebasing:raw[analysisStart...]))
        }
        if !wasOpen && !voice {
            let discard=pcm.count-Self.preRollFrames*stride
            if discard>0 {
                pcm.removeSubrange(0..<discard)
                idleBytes+=discard
                // A forced-cut prefix must not cross a subsequent long pause.
                overlap=Data()
            }
            sent=pcm.count
            return true
        }
        hasSound=true
        quietFrames = voice ? 0:quietFrames+1
        var offset=wasOpen ? sent : 0
        sent=pcm.count
        guard let frame else{return true}
        while offset<sent {
            let size=min(stride,sent-offset)
            let packet=pcm.withUnsafeBytes { raw in
                Data(bytes:raw.baseAddress!.advanced(by:offset),count:size)
            }
            guard frame(sequence,packet) else {return false}
            offset+=size
        }
        return true
    }

    private func seal(carry:Bool) -> Bool {
        guard !pcm.isEmpty else {return true}
        var request:URLRequest?
        if hasSound {
            let wav=SpeechWire.Recording(keywords:keywords,segmentRate:rate)
            wav.appendCollected(overlap)
            wav.appendCollected(pcm)
            // Pad a sub-100 ms final tail, never silently lose it at a split.
            if wav.pcmBytes<stride {wav.appendCollected(Data(count:stride-wav.pcmBytes))}
            guard case .success(let body)=wav.finish() else {return false}
            request=body
        }
        let value=Chunk(sequence:sequence,seconds:Double(pcm.count)/Double(bytesPerSecond),
                        request:request,overlaps:!overlap.isEmpty)
        guard chunk(value) else {return false}
        if carry && hasSound {
            // A slice could keep the entire 45-second allocation alive.
            let size=stride*4
            overlap=pcm.withUnsafeBytes { Data(bytes:$0.baseAddress!.advanced(by:$0.count-size),count:size) }
        } else {overlap=Data()}
        pcm.removeAll(keepingCapacity:true)
        sequence += 1
        sent=0
        hasSound=false
        quietFrames=0
        return true
    }

    func finish() -> Bool {
        guard !done else {return false}
        done=true
        return drain() && seal(carry:false)
    }

    // Remove an exact duplicated boundary from a forced cut only. A sole
    // syllable, a changed number or an ambiguous match is left for review.
    static func continuation(_ text:String, after previous:String, overlap:Bool,
                             unpaddedCaption:String="")->String {
        guard overlap,!previous.isEmpty else{return text}
        let marks=CharacterSet.whitespacesAndNewlines.union(.init(charactersIn:"。，、！？,.!?"))
        let left=previous.trimmingCharacters(in:marks)
        for n in (2...12).reversed() {
            guard left.count>=n,text.prefix(n).count==n else{continue}
            let piece=String(text.prefix(n))
            guard piece.contains(where:{$0.isLetter}),left.hasSuffix(piece) else {continue}
            // The live socket did NOT receive the overlap. An identical
            // opening there is evidence of an intentional repetition.
            if unpaddedCaption.trimmingCharacters(in:marks).hasPrefix(piece) {return text}
            if piece.utf8.allSatisfy({$0<128}) {
                guard n>=4,text.dropFirst(n).first?.isLetter != true,
                      left.dropLast(n).last?.isLetter != true else{continue}
            }
            let tail=text.dropFirst(n)
            // Two different numbers and two different identifiers must not
            // silently collapse into a synthetic value at a forced cut.
            if let end=piece.last, let next=tail.first,
               (end.isNumber && (next.isNumber || next==".")) ||
               (end.isASCII && end.isLetter && next.isASCII && (next.isLetter || next.isNumber)) {
                return text
            }
            return String(tail.drop(while:{ $0.isWhitespace || "。，、！？,.!?".contains($0) }))
        }
        return text
    }
}
