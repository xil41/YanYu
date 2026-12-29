import Foundation

func runRealtimeChecks() {
    typealias Object = [String:Any]
    func json(_ message:String) -> Object {
        try! JSONSerialization.jsonObject(with:Data(message.utf8)) as! Object
    }
    func event(_ type:String, _ args:Object = [:]) -> Data {
        var object = args
        object["type"] = type
        return try! JSONSerialization.data(withJSONObject:object)
    }
    func fails(_ effect:RealtimeTurn.Effect) -> Bool {
        if case .failure(let message) = effect { return !message.contains("sensitive") }
        return false
    }
    precondition(RealtimeWire.request("") == nil)
    precondition(RealtimeWire.request("test\r\nX-Test: invalid") == nil)
    let request = RealtimeWire.request(" test ")!
    precondition(request.url?.absoluteString == "wss://api.openai.com/v1/realtime?intent=transcription")
    precondition(request.value(forHTTPHeaderField:"Authorization") == "Bearer test")
    let config = json(RealtimeWire.setup(["Python","  砚语 ","","<tag>","a\nb"]))
    precondition(config["type"] as? String == "session.update")
    let session = config["session"] as! Object
    precondition(session["type"] as? String == "transcription")
    let input = (session["audio"] as! Object)["input"] as! Object
    let model = input["transcription"] as! Object
    precondition(input["turn_detection"] is NSNull)
    precondition((input["format"] as! Object)["rate"] as? Int == 24_000)
    precondition(model["model"] as? String == "gpt-live-transcribe")
    precondition(model["languages"] as? [String] == ["zh","en"] && model["language"] == nil)
    precondition(model["delay"] as? String == "low")
    precondition(model["keywords"] as? [String] == ["Python","砚语"])

    let created = event("session.created")
    let updated = event("session.updated",["session":session])
    let committed = event("input_audio_buffer.committed",["item_id":"one"])
    let prefix = "conversation.item.input_audio_transcription."
    let first = event(prefix+"delta",["item_id":"one","delta":"用 "])
    let second = event(prefix+"delta",["item_id":"one","delta":"Pyson"])
    let final = event(prefix+"completed",["item_id":"one","transcript":" 用 Python。",
                                         "usage":["type":"duration","seconds":2] as Object])
    let unrelated = event(prefix+"completed",["item_id":"two","transcript":"忽略"])
    let failed = event(prefix+"failed",["item_id":"one","error":["message":"sensitive"]])

    // Stop while connecting. The short final frame must precede the one commit.
    let frame = Data(repeating:77,count:4800)
    let tls = URLError(.secureConnectionFailed)
    var reconnect=RealtimeTurn()
    precondition(reconnect.enqueue(frame))
    precondition(reconnect.mayReconnect(tls,status:nil,attempts:0))
    precondition(reconnect.mayReconnect(tls,status:nil,attempts:1))
    precondition(reconnect.mayReconnect(tls,status:nil,attempts:3) && !reconnect.mayReconnect(tls,status:nil,attempts:4))
    precondition(!reconnect.mayReconnect(tls,status:401,attempts:0))
    precondition(RealtimeWire.transient(tls,status:nil) && RealtimeWire.transient(tls,status:503))
    precondition(!RealtimeWire.transient(tls,status:401) && !RealtimeWire.transient(tls,status:429))
    precondition(!RealtimeWire.transient(URLError(.serverCertificateUntrusted),status:nil))
    precondition(!reconnect.mayReconnect(URLError(.cancelled),status:nil,attempts:0))
    precondition(!reconnect.mayReconnect(URLError(.serverCertificateUntrusted),status:nil,attempts:0))
    precondition(reconnect.receive(created) == .configure)
    precondition(!reconnect.mayReconnect(tls,status:nil,attempts:0))
    precondition(reconnect.receive(updated) == .ready)
    precondition(reconnect.next() != nil && reconnect.next() == nil)
    precondition(!reconnect.mayReconnect(tls,status:nil,attempts:0))
    let tail = Data([0,1,2,3])
    var turn = RealtimeTurn()
    precondition(turn.enqueue(frame + tail))
    precondition(turn.finish() && !turn.enqueue(frame))
    precondition(turn.receive(updated) == .wait && turn.next() == nil)
    precondition(turn.receive(created) == .configure && turn.next() == nil)
    precondition(turn.receive(updated) == .ready)
    for expected in [frame, tail] {
        let message = json(turn.next()!)
        precondition(message["type"] as? String == "input_audio_buffer.append")
        precondition(Data(base64Encoded:message["audio"] as! String) == expected)
    }
    precondition(turn.receive(first) == .partial("用 "))
    precondition(turn.receive(second) == .partial("用 Pyson"))
    precondition(json(turn.next()!)["type"] as? String == "input_audio_buffer.commit")
    precondition(turn.next() == nil)
    let beforeAck = turn
    precondition(turn.receive(unrelated) == .wait)
    precondition(turn.receive(final) == .wait)
    precondition(turn.receive(committed) == .final("用 Python。",2))
    precondition(turn.receive(final) == .wait && turn.receive(first) == .wait)
    turn = beforeAck
    precondition(turn.receive(committed) == .wait)
    precondition(turn.receive(unrelated) == .wait)
    precondition(turn.receive(final) == .final("用 Python。",2))
    turn = beforeAck
    precondition(turn.receive(failed) == .wait && fails(turn.receive(committed)))
    turn = beforeAck
    precondition(fails(turn.receive(event(prefix+"delta",["item_id":"one","content_index":1,"delta":"x"]))))
    turn = beforeAck
    precondition(turn.receive(committed) == .wait)
    precondition(fails(turn.receive(event(prefix+"completed",["item_id":"one","transcript":"   "]))))
    turn = beforeAck
    precondition(turn.receive(committed) == .wait)
    precondition(turn.receive(event(prefix+"completed",["item_id":"one","transcript":"好",
                  "usage":["type":"tokens"]])) == .final("好",nil))

    turn = RealtimeTurn()
    precondition(fails(turn.receive(Data())))
    precondition(fails(turn.receive(event("error",["error":["message":"sensitive"]]))))
    precondition(turn.receive(created) == .configure)
    let badInput:Object = ["turn_detection":["type":"server_vad"]]
    precondition(fails(turn.receive(event("session.updated",["session":["audio":["input":badInput]]]))))
    precondition(!turn.finish() && !turn.enqueue(Data([1])))
    precondition(!turn.enqueue(Data(repeating:1,count:12*48_000+2)))
    for _ in 0..<128 { precondition(turn.enqueue(tail)) }
    precondition(!turn.enqueue(tail))

    // Continuous capture never builds up a full recording in the transport.
    turn = RealtimeTurn()
    precondition(turn.receive(created) == .configure && turn.receive(updated) == .ready)
    for _ in 0..<3000 { precondition(turn.enqueue(frame) && turn.next() != nil) }
    precondition(!turn.enqueue(frame) && turn.finish())
    precondition(json(turn.next()!)["type"] as? String == "input_audio_buffer.commit")
    precondition(turn.next() == nil)
}
