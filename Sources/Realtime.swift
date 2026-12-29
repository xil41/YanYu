import Foundation

// A new socket for each recording. No audio or transcript survives cancellation.
enum RealtimeWire {
    static let rate = 24_000
    static let bytesPerSecond = rate * 2
    static let frameBytes = bytesPerSecond / 10
    static func transient(_ error: Error, status: Int?) -> Bool {
        if let status, status != 101 { return (500...599).contains(status) }
        let issue = error as NSError
        if issue.domain != NSURLErrorDomain { return false }
        return [NSURLErrorSecureConnectionFailed, NSURLErrorNetworkConnectionLost,
                NSURLErrorCannotConnectToHost, NSURLErrorTimedOut, NSURLErrorNotConnectedToInternet,
                NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed].contains(issue.code)
    }
    static func request(_ token: String) -> URLRequest? {
        let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        var r = URLRequest(url: URL(string:"wss://api.openai.com/v1/realtime?intent=transcription")!)
        r.setValue("Bearer " + key, forHTTPHeaderField:"Authorization")
        return r
    }
    static func setup(_ keywords:[String]) -> String {
        let blocked = CharacterSet.controlCharacters.union(.newlines).union(.init(charactersIn:"<>"))
        let terms = keywords.prefix(32).compactMap { word -> String? in
            guard word.utf8.count <= 128,
                  word.rangeOfCharacter(from:blocked) == nil else { return nil }
            let clean = word.trimmingCharacters(in:.whitespaces)
            return clean.isEmpty ? nil : clean
        }
        var model:[String:Any] = [
            "model":"gpt-live-transcribe", "delay":"low", "languages":["zh","en"],
            "prompt":"中英文夹杂的口述草稿。可能包含科研缩写、软件名、数字、单位、口头更正和语音编辑命令。"
        ]
        if !terms.isEmpty { model["keywords"] = terms }
        let input:[String:Any] = [
            "format":["type":"audio/pcm","rate":rate] as [String:Any],
            "turn_detection":NSNull(), "transcription":model
        ]
        let session:[String:Any] = ["type":"transcription","audio":["input":input]]
        let object:[String:Any] = ["type":"session.update","session":session]
        return String(decoding:try! JSONSerialization.data(withJSONObject:object),as:UTF8.self)
    }
}

// Protocol state is independent of transport to allow deterministic ordering tests.
// 100 ms frames, bounded buffering during handshake or a slow network, one manual
// turn. Exact final text replaces, rather than appends to, the provisional text.
struct RealtimeTurn {
    enum Effect: Equatable {
        case wait, configure, ready, partial(String), final(String, Double?), failure(String)
    }
    private enum Phase { case connecting, configuring, streaming, committed, done }
    private var phase = Phase.connecting
    private var queue: [Data] = []
    private var queued = 0
    private var accepted = 0
    private var finishing = false
    private var item: String?
    private var previewID: String?
    private var preview = ""
    private var early: [String:Effect] = [:]

    // Once configuration has started, a different socket must never receive
    // this turn. Connecting means not a single message has been sent.
    func mayReconnect(_ error: Error, status: Int?, attempts: Int) -> Bool {
        phase == .connecting && queued == accepted && attempts < 4 && status == nil &&
            RealtimeWire.transient(error,status:status)
    }

    mutating func enqueue(_ pcm:Data) -> Bool {
        guard !finishing, phase != .done, pcm.count.isMultiple(of:2),
              pcm.count <= 12 * RealtimeWire.bytesPerSecond - queued,
              (pcm.count + RealtimeWire.frameBytes - 1) / RealtimeWire.frameBytes <= 128 - queue.count,
              pcm.count <= 300 * RealtimeWire.bytesPerSecond - accepted else { return false }
        queued += pcm.count
        accepted += pcm.count
        var offset = pcm.startIndex
        while offset < pcm.endIndex {
            let end = min(pcm.endIndex,offset + RealtimeWire.frameBytes)
            queue.append(pcm[offset..<end])
            offset = end
        }
        return true
    }
    mutating func finish() -> Bool {
        guard accepted >= RealtimeWire.frameBytes, phase != .done else { return false }
        finishing = true
        return true
    }

    // The caller waits for each send to complete before asking for another packet.
    mutating func next() -> String? {
        guard phase == .streaming else { return nil }
        if !queue.isEmpty {
            let frame = queue.removeFirst()
            queued -= frame.count
            return #"{"type":"input_audio_buffer.append","audio":"\#(frame.base64EncodedString())"}"#
        }
        if finishing {
            phase = .committed
            return #"{"type":"input_audio_buffer.commit"}"#
        }
        return nil
    }
    mutating func receive(_ data: Data) -> Effect {
        guard phase != .done else { return .wait }
        let invalid = Effect.failure("实时转写响应格式异常。")
        guard let obj = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let type = obj["type"] as? String else { return invalid }
        switch type {
        case "session.created":
            guard phase == .connecting else { return .wait }
            phase = .configuring
            return .configure
        case "session.updated":
            guard phase == .configuring else { return .wait }
            if let config = obj["session"] as? [String:Any] {
                if let kind = config["type"] as? String, kind != "transcription" { return invalid }
                if let audio = config["audio"] as? [String:Any], let input = audio["input"] as? [String:Any] {
                    if let format = input["format"] as? [String:Any],
                       let hz = format["rate"] as? Int, hz != RealtimeWire.rate { return invalid }
                    if let vad = input["turn_detection"], !(vad is NSNull) { return invalid }
                    if let asr = input["transcription"] as? [String:Any],
                       let model = asr["model"] as? String, !model.hasPrefix("gpt-live-transcribe") { return invalid }
                }
            }
            phase = .streaming
            return .ready
        case "input_audio_buffer.committed":
            guard phase == .committed, item == nil,
                  let id = obj["item_id"] as? String, !id.isEmpty else { return invalid }
            item = id
            if let result = early[id] { phase = .done; return result }
            if previewID != nil && previewID != id { previewID = nil; preview = ""; return .partial("") }
            return .wait
        case "error":
            let code = (obj["error"] as? [String:Any])?["code"] as? String
            switch code {
            case "invalid_api_key": return .failure("实时转写密钥无效。")
            case "insufficient_quota","rate_limit_exceeded","credit_balance_exhausted":
                return .failure("实时转写额度不足或请求过快。")
            case "model_not_found": return .failure("项目暂不可用实时转写模型。")
            default: return .failure("实时转写服务拒绝了请求。")
            }
        case "conversation.item.input_audio_transcription.delta",
             "conversation.item.input_audio_transcription.completed",
             "conversation.item.input_audio_transcription.failed":
            guard phase == .streaming || phase == .committed,
                  let id = obj["item_id"] as? String, !id.isEmpty,
                  (obj["content_index"] as? Int ?? 0) == 0 else { return invalid }
            if let item, id != item { return .wait }
            if type.hasSuffix(".delta") {
                guard let delta = obj["delta"] as? String else { return invalid }
                guard !delta.isEmpty, early[id] == nil, previewID == nil || previewID == id else { return .wait }
                guard preview.utf8.count + delta.utf8.count <= 128*1024 else { return invalid }
                previewID = id
                preview += delta
                return .partial(preview)
            }
            let response: Effect
            if type.hasSuffix(".failed") {
                response = .failure("实时转写未完成。")
            } else {
                guard let raw = obj["transcript"] as? String else { return invalid }
                let text = raw.trimmingCharacters(in:.whitespacesAndNewlines)
                let usage = obj["usage"] as? [String:Any]
                let duration = usage?["type"] as? String == "duration" ? usage?["seconds"] as? Double : nil
                response = text.isEmpty ? .failure("未识别到语音。") : .final(text,duration)
            }
            // A completion can race its commit acknowledgement. Do not use it
            // until the server confirms the committed item's identity.
            if item == id { phase = .done; return response }
            guard early.count < 4 else { return invalid }
            early[id] = response
            return .wait
        default: return .wait
        }
    }
}

private final class RealtimeEndpoint: NSObject, URLSessionWebSocketDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor final class RealtimeTranscriber {
    var onPartial: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onFailure: ((String) -> Void)?
    var onReady: (() -> Void)?
    var onUsage: ((Double) -> Void)?
    var onRetry: ((Int) -> Void)?
    private(set) var recoverable = false
    private var attempts = 0

    private var session:URLSession?
    private var socket:URLSessionWebSocketTask?
    private var turn = RealtimeTurn()
    private var setup = ""
    private var sending = false
    private var finishing = false
    private var timeout: Task<Void,Never>?

    deinit {
        timeout?.cancel()
        socket?.cancel(with:.goingAway,reason:nil)
        session?.invalidateAndCancel()
    }
    func start(apiKey:String, keywords:[String]) {
        cancel()
        recoverable = false
        attempts = 0
        #if OFFLINE_CHECKS
        failed("离线测试不连接实时语音服务。")
        #else
        guard let request = RealtimeWire.request(apiKey) else { failed("请先配置有效的项目密钥。"); return }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 330
        let network = URLSession(configuration:config,delegate:RealtimeEndpoint(),delegateQueue:nil)
        let task = network.webSocketTask(with:request)
        task.maximumMessageSize = 512*1024
        session = network
        socket = task
        setup = RealtimeWire.setup(keywords)
        armTimeout(10,task)
        task.resume()
        receive(task)
        #endif
    }
    func append(_ pcm:Data) {
        guard socket != nil, !finishing, !pcm.isEmpty else { return }
        guard turn.enqueue(pcm) else { failed("实时转写积压或音频格式异常。"); return }
        pump()
    }
    func finish() {
        guard let task = socket, !finishing else { return }
        guard turn.finish() else { failed("录音过短。"); return }
        finishing = true
        armTimeout(10,task)
        pump()
    }
    func cancel() {
        timeout?.cancel()
        timeout = nil
        let old = socket
        socket = nil
        old?.cancel(with:.goingAway,reason:nil)
        session?.invalidateAndCancel()
        session = nil
        turn = RealtimeTurn()
        sending = false
        finishing = false
        setup = ""
    }

    private func failed(_ status:String, recoverable: Bool = false) {
        self.recoverable = recoverable
        cancel()
        onFailure?(status)
    }
    private func armTimeout(_ seconds:Int,_ task:URLSessionWebSocketTask) {
        timeout?.cancel()
        // The original ten-second handshake deadline spans all attempts.
        guard socket === task, let current = session else { return }
        timeout = Task { [weak self, weak current] in
            do { try await Task.sleep(for:.seconds(seconds)) }
            catch { return }
            guard !Task.isCancelled, let self, let current, self.session === current else { return }
            self.failed("实时转写连接或收尾超时。", recoverable:true)
        }
    }
    private func pump() {
        guard !sending, let task = socket, let msg = turn.next() else { return }
        send(msg,task)
    }
    private func send(_ message:String,_ task:URLSessionWebSocketTask) {
        sending = true
        task.send(.string(message)) { [weak self,weak task] error in
            DispatchQueue.main.async {
                guard let self, let task, self.socket === task else { return }
                if error != nil { self.failed("实时音频发送失败。", recoverable:true); return }
                self.sending = false
                self.pump()
            }
        }
    }
    private func receive(_ task:URLSessionWebSocketTask) {
        task.receive { [weak self,weak task] result in
            DispatchQueue.main.async {
                guard let self, let task, self.socket === task else { return }
                switch result {
                case .failure(let error):
                    let code = (task.response as? HTTPURLResponse)?.statusCode
                    if self.turn.mayReconnect(error,status:code,attempts:self.attempts),
                       let request=task.originalRequest, let session=self.session {
                        self.attempts += 1
                        let delay = [120,360,800,1350][self.attempts-1]
                        self.onRetry?(self.attempts)
                        DispatchQueue.main.asyncAfter(deadline:.now() + .milliseconds(delay)) { [weak self,weak task,weak session] in
                            guard let self, let task, let session, self.socket === task, self.session === session else {return}
                            let next=session.webSocketTask(with:request)
                            next.maximumMessageSize=512*1024
                            self.socket=next
                            task.cancel(with:.goingAway,reason:nil)
                            next.resume()
                            self.receive(next)
                        }
                        return
                    }
                    let transient = code == 101 || RealtimeWire.transient(error,status:code)
                    self.failed(code == 401 ? "实时转写认证失败。" : "实时转写连接中断。", recoverable:transient)
                    return
                case .success(let message):
                    let data:Data
                    switch message {
                    case .data(let raw): data = raw
                    case .string(let s): data = Data(s.utf8)
                    @unknown default: self.failed("未知实时协议。"); return
                    }
                    switch self.turn.receive(data) {
                    case .configure: self.send(self.setup,task)
                    case .ready:
                        if !self.finishing { self.armTimeout(320,task) }
                        self.onReady?()
                        self.pump()
                    case .partial(let text): self.onPartial?(text)
                    case .final(let text, let seconds):
                        self.cancel()
                        if let seconds, seconds.isFinite, seconds >= 0 { self.onUsage?(seconds) }
                        self.onFinal?(text)
                    case .failure(let message): self.failed(message)
                    case .wait: break
                    }
                    if self.socket === task { self.receive(task) }
                }
            }
        }
    }
}
