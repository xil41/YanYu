#if OFFLINE_CHECKS
import AVFoundation
import Foundation

@MainActor func runSegmentedAudioChecks() {
    func wait(line:UInt=#line, _ predicate:()->Bool) {
        let end=Date().addingTimeInterval(6)
        while !predicate() && Date()<end {RunLoop.main.run(until:Date().addingTimeInterval(0.002))}
        precondition(predicate(), "timeout at line \(line)")
    }
    func pcm(_ value:Int16,_ n:Int)->Data {
        Array(repeating:value.littleEndian,count:n).withUnsafeBytes {Data($0)}
    }
    func wav(_ r:URLRequest)->Data {
        precondition(r.value(forHTTPHeaderField:"Authorization")==nil)
        let body=r.httpBody!, start=body.range(of:Data("RIFF".utf8))!.lowerBound
        let count=body.withUnsafeBytes{Int($0.loadUnaligned(fromByteOffset:start+40,as:UInt32.self))}
        return body.subdata(in:(start+44)..<(start+44+count))
    }
    // Thirty accelerated minutes, without accumulating audio or transcript.
    var bytes=0,pieces=0,packets=0
    let rate=24_000
    let audio=SegmentedAudio(keywords:[],frame:{ index,part in
        precondition(index==pieces && part.count==4800)
        packets+=1
        return true
    },chunk:{ part in
        precondition(part.sequence==pieces && part.seconds==45)
        let len=wav(part.request!).count
        precondition(len==rate*2*45+(pieces==0 ? 0:rate*2*4/10))
        bytes += len-(part.overlaps ? rate*2*4/10:0)
        pieces+=1
        return true
    })
    let second=speechFrame(pcm(470,rate))
    for i in 1...1800 {
        let end=autoreleasepool{audio.append(second)}
        if i<1800 {precondition(end==nil)}
        else {guard case .limit?=end else{preconditionFailure()}}
    }
    precondition(audio.finish() && pieces==40 && packets==18_000 && bytes==1800*rate*2)
    precondition(!audio.finish())
    precondition(SegmentedAudio.continuation("开发，明天上线。",after:"本周开发。",overlap:true)=="明天上线。")
    precondition(SegmentedAudio.continuation("开发完成",after:"本周开发",overlap:false)=="开发完成")
    precondition(SegmentedAudio.continuation("5毫秒",after:"0.5",overlap:true)=="5毫秒")

    precondition(SegmentedAudio.continuation("真的谢谢你",after:"真的。",overlap:true,
                                           unpaddedCaption:"真的谢谢你")=="真的谢谢你")
    precondition(SegmentedAudio.continuation("Python is easy",after:"I like Python",overlap:true,
                                           unpaddedCaption:"Python is easy")=="Python is easy")

    var cuts=[Double]()
    let streamCut=SegmentedAudio(keywords:[],frame:{_,_ in true},chunk:{c in cuts.append(c.seconds);return true})
    streamCut.recoverStream(at:0)
    for _ in 1...8 {precondition(streamCut.append(second)==nil)}
    precondition(cuts==[8.0])
    streamCut.recoverStream(at:0) // A late disconnect belongs to the preceding clip.
    for _ in 1...45 {precondition(streamCut.append(second)==nil)}
    precondition(cuts==[8.0,45.0] && streamCut.finish())
    precondition(SegmentedAudio.continuation("误差是0.12",after:"误差是0.1",overlap:true)=="误差是0.12")
    precondition(SegmentedAudio.continuation("Python3",after:"在 Python",overlap:true)=="Python3")
    // No transport work through a 30-minute pause. Keep a low-level voiced
    // onset and the pre-roll that includes an earlier unvoiced consonant.
    func tone(_ amplitude:Double,_ hz:Double)->Data {
        let v:[Int16]=(0..<rate).map{i in
            Int16(amplitude * sin(2 * .pi * Double(i)*hz/Double(rate))).littleEndian
        }
        return v.withUnsafeBytes{Data($0)}
    }
    var random:UInt32=87
    let noise=(0..<rate).map{ _ -> Int16 in
        random=random &* 1664525 &+ 1013904223
        return Int16(Int(random>>22)-512).littleEndian
    }.withUnsafeBytes{Data($0)}
    let hum=tone(350,60),soft=tone(8,220)
    let quietAudio=SegmentedAudio(keywords:[],frame:{_,_ in preconditionFailure()},
                                  chunk:{piece in precondition(piece.request==nil);return true})
    let ambient=[Data(count:2*rate),pcm(1,rate),tone(25,50),hum,noise].map(speechFrame)
    for i in 0..<1800 {
        let status=quietAudio.append(ambient[i%ambient.count])
        if i==1799 {guard case .limit?=status else{preconditionFailure()}}
        else {precondition(status==nil)}
    }
    precondition(quietAudio.finish() && quietAudio.idleBytes>1799*rate*2)
    let idleStop=SegmentedAudio(keywords:[],frame:{_,_ in preconditionFailure()},
                                 chunk:{piece in precondition(piece.request==nil);return true})
    precondition(idleStop.append(speechFrame(hum+hum.prefix(200)))==nil && idleStop.finish())
    var keepSoft=Data()
    let buried=SegmentedAudio(keywords:[],frame:{_,d in keepSoft.append(d);return true},
                               chunk:{ piece in precondition(piece.request != nil);return true })
    let combined:[Int16]=(0..<rate).map {i in
        Int16(350*sin(120 * Double.pi * Double(i)/Double(rate)) +
              18*sin(440 * Double.pi * Double(i)/Double(rate))).littleEndian
    }
    let weakInHum=combined.withUnsafeBytes{Data($0)}
    precondition(buried.append(speechFrame(hum+weakInHum))==nil && buried.finish())
    precondition(keepSoft.suffix(weakInHum.count)==weakInHum)
    var liveBytes=Data(),verifiedBytes=Data()
    let quietToVoice=SegmentedAudio(keywords:[],frame:{ _,frame in liveBytes.append(frame);return true },
                                    chunk:{ part in verifiedBytes=wav(part.request!);return true })
    let before = Data(count:rate*2)+hum+noise
    precondition(quietToVoice.append(speechFrame(before))==nil && liveBytes.isEmpty)
    precondition(quietToVoice.append(speechFrame(soft))==nil)
    precondition(quietToVoice.finish())
    let expected=before.suffix(rate*2*6/10)+soft
    precondition(liveBytes==expected && verifiedBytes==expected)
    var pauseLengths=[Double]()
    let noisy=SegmentedAudio(keywords:[],frame:{_,_ in true},chunk:{part in
        if part.request != nil {pauseLengths.append(part.seconds)}
        return true
    })
    let highFloor=speechFrame(hum)
    let talking=speechFrame(tone(2400,260))
    for _ in 0..<31 {precondition(noisy.append(talking)==nil)}
    for _ in 0..<10 {precondition(noisy.append(highFloor)==nil)}
    precondition(noisy.finish() && pauseLengths.count==1 && (31.5...32.0).contains(pauseLengths[0]))

    // One delivery crosses a hard boundary. Verify both sides, including
    // the deliberately overlapped audio, and an odd *sample* count.
    var bodies=[Data]()
    let crossing=SegmentedAudio(keywords:[],frame:nil){ part in
        bodies.append(wav(part.request!));return true
    }
    let left=pcm(310,16_000*45-37),right=pcm(820,37+5021)
    precondition(crossing.append(speechFrame(left))==nil)
    precondition(crossing.append(speechFrame(right))==nil && crossing.finish())
    let all=left+right
    precondition(bodies.count==2 && bodies[0]==all.prefix(16_000*2*45))
    precondition(bodies[1]==all.dropFirst(16_000*2*45-12_800))
    precondition(bodies[0]+bodies[1].dropFirst(12_800)==all)
    let silent=SegmentedAudio(keywords:[],frame:nil){ part in
        precondition(part.request==nil);return true
    }
    precondition(silent.append(speechFrame(Data(count:32_000*5)))==nil && silent.finish())
    let busy=SegmentedAudio(keywords:[],frame:{_,_ in false},chunk:{ _ in preconditionFailure() })
    guard case .backlog?=busy.append(second) else {preconditionFailure()}

    // Exercise the actual capture queue, delayed and stale replies and
    // end-of-session ordering without opening either a socket or a device.
    let mic=SpeechSession()
    typealias Callback = @MainActor (Result<String,SpeechWire.Failure>)->Void
    var calls=[Int](),callbacks=[Callback](),segments=[String](),ends=[String](),errors=[String]()
    mic.simulatedSegmentRequest={ i,r,cb in
        precondition(!wav(r).isEmpty)
        calls.append(i);callbacks.append(cb)
    }
    mic.onSegment={segments.append($0)}
    mic.onResult={ends.append($0)}
    mic.onFailure={errors.append($0)}
    let passage=speechFrame(pcm(1200,16_000*4)+Data(count:32_000))
    let tail=speechFrame(pcm(1200,16_000))
    mic.simulateRecording(longForm:true)
    mic.simulatePCM(passage)
    wait{calls.count==1}
    precondition(mic.isRecording && !mic.automaticStopEnabled)
    mic.simulateSilence()
    precondition(mic.isRecording)
    mic.simulatePCM(passage)
    mic.simulatePCM(tail)
    mic.finish()
    mic.finish()
    precondition(mic.awaitingVerification && ends.isEmpty)
    callbacks[0](.success("第一段"))
    wait {calls.count==2}
    callbacks[0](.success("不应重复"))
    callbacks[1](.success("第二段"))
    wait {calls.count==3}
    precondition(ends.isEmpty && calls==[0,1,2])
    callbacks[2](.success("结束"))
    wait {!mic.isBusy}
    precondition(segments==["第一段","第二段","结束"] && ends==[""] && errors.isEmpty)

    mic.simulateRecording(longForm:true)
    mic.simulatePCM(passage)
    wait {calls.count==4}
    callbacks[3](.success("保留"))
    precondition(mic.isRecording && segments.last=="保留")
    mic.simulatePCM(passage)
    wait {calls.count==5}
    callbacks[4](.failure(.http(0)))
    precondition(mic.isRecording && errors.isEmpty && !mic.canRetry)
    mic.finish()
    wait {!mic.isBusy}
    precondition(errors.first?.contains("1 段")==true)
    precondition(!mic.isBusy && !mic.canRetry && errors.count==1 && ends.count==1 && segments.last=="保留")
    mic.simulateRecording(longForm:true)
    mic.simulatePCM(passage)
    wait {calls.count==6}
    mic.cancel()
    mic.simulateRecording(longForm:true)
    callbacks[5](.success("已经失效"))
    precondition(mic.isRecording && segments.last=="保留")
    for _ in 0...SegmentedAudio.maxOutstanding {mic.simulatePCM(passage)}
    wait {!mic.isBusy}
    precondition(errors.count==2 && ends.count==1)
    mic.simulateRecording(longForm:true)
    let beforeLimit=callbacks.count
    mic.simulatePCM(tail)
    mic.simulateLimit()
    wait {calls.last==0 && mic.awaitingVerification && callbacks.count==beforeLimit+1}
    callbacks.last?(.success("自动收尾"))
    wait {ends.count==2}
    precondition(ends.last=="" && segments.last=="自动收尾" && !mic.isBusy)
    // A verified older clip must not erase captions already arriving for
    // the next turn. The last completed item is removed before republishing.
    let staged=SpeechSession()
    var events=[String](),waiting=[Callback]()
    staged.onPartial={events.append("临时"+$0)}
    staged.onSegment={events.append("确认"+$0)}
    staged.simulatedSegmentRequest={ _,_,cb in waiting.append(cb) }
    staged.simulateRecording(live:true,longForm:true)
    staged.simulateCaption("前段")
    staged.simulatePCM(speechFrame(pcm(900,24_000*4)+Data(count:48_000)))
    wait{waiting.count==1}
    precondition(events==["临时前段"])
    staged.simulateCaption("后段")
    precondition(events.last=="临时前段 后段")
    waiting[0](.success("前段已核对。"))
    precondition(events.suffix(2)==["确认前段已核对。","临时后段"])
    waiting[0](.success("重复晚回包"))
    precondition(events.last=="临时后段")
    staged.simulateLongStreamFailure(recoverable:true)
    precondition(staged.simulatedResumeAt==2 && events.last=="临时后段")
    staged.simulateSegment("后段")
    staged.simulateLongStreamFailure(recoverable:true)
    precondition(staged.simulatedResumeAt==3)
    staged.simulateSegment("下一段")
    staged.simulateLongStreamFailure(recoverable:true)
    precondition(staged.simulatedResumeAt==nil)
    staged.simulateRecording(live:true,longForm:true)
    staged.simulateLongStreamFailure(recoverable:false)
    precondition(staged.simulatedResumeAt==nil)
    staged.cancel()

    // Only an unambiguously unsent TLS handshake is replayable. No audio
    // or response is written to disk or given to a real URL handler here.
    func eligible(_ sent:Int64=0, received:Int64=0, retries:Int=0, error:Error=URLError(.secureConnectionFailed),
                  response:URLResponse?=nil, data:Data?=nil) -> Bool {
        SpeechWire.canRetryHandshake(error:error,status:response,data:data,sent:sent,received:received,retries:retries)
    }
    let header=HTTPURLResponse(url:URL(string:"yanyu-fixture://test/speech")!,statusCode:503,
                               httpVersion:nil,headerFields:nil)!
    precondition(eligible() && eligible(retries:1,data:Data()))
    precondition(!eligible(1) && !eligible(-1) && !eligible(received:1) && eligible(retries:3) && !eligible(retries:4))
    precondition(!eligible(error:URLError(.timedOut)) && !eligible(error:NSError(domain:"other",code:-1200)))
    precondition(!eligible(response:header) && !eligible(data:Data([1])))
    func eligibleHeld(_ sent:Int64=0,_ received:Int64=0,_ attempt:Int=4,
                      response:URLResponse?=nil,data:Data?=nil)->Bool {
        SpeechWire.canRetryHandshake(error:URLError(.secureConnectionFailed),status:response,data:data,
                                     sent:sent,received:received,retries:attempt,held:true)
    }
    precondition(eligibleHeld() && eligibleHeld(0,0,5) && !eligibleHeld(0,0,6))
    precondition(!eligibleHeld(1) && !eligibleHeld(-1) && !eligibleHeld(0,1) && !eligibleHeld(0,-1))
    precondition(!eligibleHeld(response:header) && !eligibleHeld(data:Data([1])))
    func handshake(_ failures:Int, cancel:Bool=false) {
        let source=SpeechSession()
        source.segmentProtocol=SpeechHandshakeFixture.self
        SpeechHandshakeFixture.begin(failures)
        source.simulatedFastRetries=failures>5
        var done=0, errors=0, messages=[String](), retries=[Double](), held=[Double]()
        source.onResult={ _ in done+=1 }
        source.onFailure={ _ in errors+=1 }
        source.onSegment={ messages.append($0) }
        source.onEvent={ event,value in
            if event=="verification-handshake-retry" {
                retries.append(value)
                if cancel {source.cancel()}
            }
            if event=="verification-hold-retry" {held.append(value)}
        }
        source.simulateRecording(longForm:true)
        source.simulatePCM(tail)
        source.finish()
        wait {!source.isBusy}
        if cancel {
            RunLoop.main.run(until:Date().addingTimeInterval(0.23))
            precondition(messages.isEmpty && errors==0 && done==0 && SpeechHandshakeFixture.count==1)
        } else {
            precondition(retries==Array([1.0,2.0,3.0,4.0].prefix(min(failures,4))))
            precondition(held==Array([1.0,2.0].prefix(max(0,min(failures-4,2)))))
            precondition(SpeechHandshakeFixture.count==min(failures+1,7))
            precondition(failures<7 ? done==1 && errors==0 && messages==["测试 Python"] :
                         errors==1 && messages.isEmpty && done==0)
            precondition(!source.simulatedHolding && source.simulatedQueued==0)
        }
        source.onEvent=nil
    }
    handshake(1)
    handshake(2)
    handshake(3)
    handshake(5)
    handshake(6)
    handshake(7)
    handshake(1,cancel:true)

    // TLS failed five times for the first clip. Meanwhile clip 2 already
    // has live words. The first HTTP request that succeeds must still contain
    // clip 1; clip 2 cannot supply a fallback for clip 1 or be submitted twice.
    func outage(_ failures:Int, expected:[String], late:String?=nil, fault:URLError.Code?=nil) {
        let test=SpeechSession()
        test.segmentProtocol=SpeechHandshakeFixture.self
        test.simulatedFastRetries=true
        SpeechHandshakeFixture.begin(failures,distinguish:true,fault:fault)
        var details=[String](), delivered=[String](), captions=[String](), ends=0
        test.onStatus={details.append($0)}
        test.onPartial={captions.append($0)}
        test.onSegment={delivered.append($0)}
        test.onUnverifiedSegment={delivered.append("审阅"+$0)}
        test.onMissingSegment={delivered.append("缺"+String($0))}
        test.onFailure={_ in preconditionFailure()}
        test.onResult={_ in ends+=1}
        test.simulateRecording(live:true,longForm:true)
        test.simulateLongStreamFailure(recoverable:true)
        test.simulatePCM(speechFrame(pcm(901,rate*4)+Data(count:rate*2)))
        wait{test.simulatedHolding}
        precondition(test.isRecording && delivered.isEmpty && test.simulatedQueued==1)
        if let late {
            test.simulateDrainingSegment(0)
            test.simulateDrainedCaption(late,number:0)
        }
        test.simulateCaption("后段正在输入")
        precondition(captions.last?.hasSuffix("后段正在输入")==true)
        test.simulatePCM(speechFrame(pcm(902,rate*4)+Data(count:rate*2)))
        wait{test.simulatedQueued==2}
        test.finish()
        wait{!test.isBusy}
        precondition(ends==1 && delivered==expected && !test.simulatedHolding && test.simulatedQueued==0)
        precondition(details.filter{$0.contains("已暂存")}.count==1)
        let status=late != nil ? "无法校对" : expected.first=="缺1" ? "无法转写":"已恢复"
        precondition(details.filter{$0.contains(status)}.count==1)
        precondition(SpeechHandshakeFixture.count==failures+(fault == nil ? 0:1)+expected.filter{$0.hasPrefix("音频")}.count)
    }
    outage(5,expected:["音频901","音频902"])
    outage(6,expected:["音频901","音频902"])
    outage(7,expected:["缺1","音频902"])
    outage(5,expected:["审阅第一段原话","音频902"],late:"第一段原话")
    outage(5,expected:["缺1","音频902"],fault:.networkConnectionLost)

    // A completely full FIFO during backoff releases only the idle,
    // unsent head. The other clips stay ordered, and its timer cannot
    // later submit a copy of that abandoned head.
    do {
        let test=SpeechSession()
        test.segmentProtocol=SpeechHandshakeFixture.self
        test.simulatedFastRetries=true
        SpeechHandshakeFixture.begin(5,distinguish:true)
        var delivered=[String](), events=[String](), ends=0
        test.onSegment={delivered.append($0)}
        test.onMissingSegment={delivered.append("缺"+String($0))}
        test.onStatus={events.append($0)}
        test.onResult={_ in ends+=1}
        test.onFailure={_ in preconditionFailure()}
        test.simulateRecording(live:true,longForm:true)
        for n in 1...4 {
            test.simulatePCM(speechFrame(pcm(Int16(900+n),rate*4)+Data(count:rate*2)))
            if n==1 {wait{test.simulatedHolding}}
            if n==3 {wait{test.simulatedQueued==SegmentedAudio.maxOutstanding}}
        }
        test.finish()
        wait{!test.isBusy}
        RunLoop.main.run(until:Date().addingTimeInterval(0.10))
        precondition(delivered==["缺1","音频902","音频903","音频904"] && ends==1)
        precondition(events.filter{$0.contains("无法转写")}.count==1 && !test.simulatedHolding)
        precondition(SpeechHandshakeFixture.count==8 && test.simulatedQueued==0)
    }

    // A 50 ms silent tail flushed by Stop owns no websocket. It must not
    // abort the previous clip's commit, even if verification already failed.
    do {
        let test=SpeechSession()
        var results=[String](),pending=[Callback](), ends=0
        test.simulatedSegmentRequest={i,_,cb in precondition(i==0);pending.append(cb)}
        test.onUnverifiedSegment={results.append($0)}
        test.onMissingSegment={_ in preconditionFailure()}
        test.onFailure={_ in preconditionFailure()}
        test.onResult={_ in ends+=1}
        test.simulateRecording(live:true,longForm:true)
        test.simulatePCM(speechFrame(pcm(901,rate*31/10)+Data(count:rate*19/10)))
        wait{pending.count==1}
        test.simulateDrainingSegment(0)
        pending[0](.failure(.http(503)))
        test.finish()
        RunLoop.main.run(until:Date().addingTimeInterval(0.08))
        precondition(test.isBusy && results.isEmpty)
        test.simulateDrainedCaption("停录前的末句",number:0)
        wait{!test.isBusy}
        test.simulateDrainedCaption("过期的末句",number:0)
        precondition(ends==1 && pending.count==1 && results==["停录前的末句"])
    }

    // A caption already present at fast retry exhaustion takes priority.
    // A cancelled/back-to-back recording cannot inherit the pending retry.
    for mode in ["caption","cancel","focus","new"] {
        let test=SpeechSession()
        test.segmentProtocol=SpeechHandshakeFixture.self
        test.simulatedFastRetries=true
        SpeechHandshakeFixture.begin(5)
        var held=0, words=[String](),lost=0
        test.onUnverifiedSegment={words.append($0)}
        test.onSegment={words.append($0)}
        test.onMissingSegment={_ in preconditionFailure()}
        test.onTargetLost={lost+=1}
        test.onEvent={event,_ in if event=="verification-hold-retry" {held+=1}}
        test.simulateRecording(live:true,longForm:true)
        if mode=="caption" {test.simulateCaption("保留字幕")}
        test.simulatePCM(speechFrame(pcm(777,rate*4)+Data(count:rate*2)))
        if mode=="caption" {
            wait{!words.isEmpty}
            precondition(held==0 && words==["保留字幕"])
            test.cancel()
        } else {
            wait{held==1}
            switch mode {
            case "cancel":test.cancel()
            case "focus":test.canContinueVoice={false};wait{lost==1}
            default:
                test.simulateRecording(longForm:true)
                test.simulatePCM(tail);test.finish()
                wait{!test.isBusy}
            }
        }
        RunLoop.main.run(until:Date().addingTimeInterval(0.10))
        precondition(!test.isBusy && !test.simulatedHolding && test.simulatedQueued==0)
        precondition(SpeechHandshakeFixture.count==(mode=="new" ? 6:5))
        if mode != "caption" {precondition(words==(mode=="new" ? ["测试 Python"]:[]))}
    }

    // A boundary outage must neither drop subsequent speech nor promote live
    // text into the verified command channel. Numeric tags are never text.
    let recovery=SpeechSession()
    var confirmed=[String](),unverified=[String](),notices=[String](),gaps=[String]()
    var pending=[Callback](),finalized=0
    recovery.simulatedSegmentRequest={_,_,cb in pending.append(cb)}
    recovery.onStatus={notices.append($0)}
    recovery.onSegment={confirmed.append($0)}
    recovery.onUnverifiedSegment={unverified.append($0)}
    recovery.onResult={_ in finalized+=1}
    recovery.onFailure={gaps.append($0)}
    let realCut=speechFrame(pcm(660,24_000*45))
    let lastPart=speechFrame(pcm(820,24_000))
    recovery.simulateRecording(live:true,longForm:true)
    recovery.simulateCaption("第一段的临时稿")
    recovery.simulatePCM(realCut)
    wait {pending.count==1}
    recovery.simulateDrainingSegment(0)
    pending[0](.failure(.http(0)))
    recovery.simulateCaption("下一段的字幕")
    precondition(recovery.isRecording && unverified.isEmpty)
    recovery.simulateDrainedCaption("第一段 Python 最终字幕",number:0)
    precondition(unverified==["第一段 Python 最终字幕"] && confirmed.isEmpty && recovery.isRecording)
    precondition(notices.last?.contains("实时字幕")==true)
    pending[0](.success("过期校对"))
    recovery.simulatePCM(lastPart)
    recovery.finish()
    wait {pending.count==2}
    pending[1](.success("最后一句。"))
    wait {!recovery.isBusy}
    precondition(confirmed==["最后一句。"] && gaps.isEmpty && finalized==1 && unverified.count==1)

    // With no socket final, allow a bounded grace period and retain the last
    // partial for review. A late response cannot overwrite the next segment.
    recovery.simulateRecording(live:true,longForm:true)
    recovery.simulateCaption("最后一版字幕")
    recovery.simulatePCM(realCut)
    wait {pending.count==3}
    recovery.simulateDrainingSegment(0)
    let started=ProcessInfo.processInfo.systemUptime
    pending[2](.failure(.http(503)))
    recovery.simulateCaption("第二段原话")
    wait {unverified.count==2}
    precondition(ProcessInfo.processInfo.systemUptime-started>=1.3)
    precondition(recovery.isRecording && unverified.last=="最后一版字幕")
    recovery.simulateDrainedCaption("已过期的第一段",number:0)
    recovery.simulatePCM(lastPart)
    recovery.finish()
    wait {pending.count==4}
    pending[3](.failure(.empty))
    wait {!recovery.isBusy}
    precondition(unverified==["第一段 Python 最终字幕","最后一版字幕","第二段原话"])
    precondition(finalized==2 && confirmed.count==1 && gaps.isEmpty)

    recovery.simulateRecording(live:true,longForm:true)
    recovery.simulateCaption("不得泄漏到下一次")
    recovery.simulatePCM(realCut)
    wait {pending.count==5}
    recovery.simulateDrainingSegment(0)
    pending[4](.failure(.empty))
    recovery.cancel()
    recovery.simulateRecording(live:true,longForm:true)
    recovery.simulateCaption("额度耗尽不能继续")
    recovery.simulatePCM(realCut)
    wait {pending.count==6}
    pending[5](.failure(.http(429)))
    precondition(!recovery.isBusy && gaps.count==1 && finalized==2 && unverified.count==3)
    precondition(gaps[0].contains("额度"))

    // A gap in ASR must not get a green success signal. Keep the preceding
    // verified text and advise review even when later segments succeed.
    let gap=SpeechSession()
    var gapNotice="",gapCalls=0,gapTexts=[String]()
    gap.onFailure={gapNotice=$0}
    gap.onResult={_ in preconditionFailure()}
    gap.onSegment={gapTexts.append($0)}
    gap.simulatedSegmentRequest={i,_,cb in
        gapCalls+=1
        if i==1 {cb(.failure(.empty))}
        else {cb(.success("中英混合 Python 第"+String(i)+"段"))}
    }
    gap.simulateRecording(longForm:true)
    for n in 1...3 {
        gap.simulatePCM(passage)
        wait {gapCalls==n}
    }
    gap.finish()
    wait {!gap.isBusy}
    precondition(!gapNotice.isEmpty && gapTexts==["中英混合 Python 第0段","中英混合 Python 第2段"])

    // Exercise the actual 30-minute session limit, not only its byte slicer.
    // Pace the fixture with one queue drain per piece instead of measuring
    // how many hours of audio can be dumped onto a stalled main actor.
    let full=SpeechSession()
    var finished=0,verified=0,ordered=0
    full.onFailure={_ in preconditionFailure()}
    full.simulatedSegmentRequest={ index,request,cb in
        precondition(index==verified && request.httpBody != nil)
        verified+=1
        cb(.success("第" + String(verified) + "段。"))
    }
    full.onSegment={ text in
        ordered+=1
        precondition(text=="第" + String(ordered) + "段。")
    }
    full.onResult={ t in
        precondition(t.isEmpty && verified==40 && ordered==verified)
        finished+=1
    }
    full.simulateRecording(live:true,longForm:true)
    for piece in 1...40 {
        precondition(full.isRecording)
        for _ in 1...45 {full.simulatePCM(second)}
        wait {verified==piece}
    }
    wait {finished==1}
    precondition(!full.isBusy && !full.canRetry)
    var lost=false
    mic.simulateRecording(longForm:true)
    mic.onTargetLost={lost=true}
    mic.canContinueVoice={false}
    mic.simulatePCM(passage)
    wait {lost}
    precondition(!mic.isBusy && segments.last=="自动收尾")
    print("Long audio: 1800 s, 40 bounded chunks, hard cut, pause, stop, backlog, failure, cancellation and focus passed")
}

private final class SpeechHandshakeFixture:URLProtocol {
    private static let lock=NSLock()
    private static var attempts=0
    private static var failures=0
    private static var distinguish=false
    private static var fault:URLError.Code?
    static var count:Int {lock.withLock{attempts}}
    static func begin(_ n:Int,distinguish:Bool=false,fault:URLError.Code?=nil) {
        lock.withLock{attempts=0;failures=n;Self.distinguish=distinguish;Self.fault=fault}
    }
    override class func canInit(with request: URLRequest) -> Bool {request.url?.scheme=="yanyu-fixture"}
    override class func canonicalRequest(for request: URLRequest) -> URLRequest {request}
    override func startLoading() {
        let (error,distinguish)=Self.lock.withLock {()->(URLError.Code?,Bool) in
            Self.attempts+=1
            if Self.attempts<=Self.failures {return (.secureConnectionFailed,false)}
            if Self.attempts==Self.failures+1, let fault=Self.fault {return (fault,false)}
            return (nil,Self.distinguish)
        }
        if let error {
            client?.urlProtocol(self,didFailWithError:URLError(error))
            return
        }
        var text="测试 Python"
        if distinguish {
            var body=request.httpBody ?? Data()
            if body.isEmpty,let stream=request.httpBodyStream {
                stream.open()
                defer {stream.close()}
                var bytes=[UInt8](repeating:0,count:16384)
                while true {
                    let count=stream.read(&bytes,maxLength:bytes.count)
                    if count<=0 {break}
                    body.append(contentsOf:bytes.prefix(count))
                }
            }
            let start=body.range(of:Data("RIFF".utf8))!.lowerBound+44
            let sample=body.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:start+48000,as:UInt16.self) }
            text="音频"+String(sample)
        }
        let r=HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!
        client?.urlProtocol(self,didReceive:r,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:try! JSONSerialization.data(withJSONObject:["text":text]))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
#endif
