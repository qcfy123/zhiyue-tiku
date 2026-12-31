import Foundation

enum AIError: LocalizedError {
    case noKey
    case noModel
    case badURL
    case http(Int, String)
    case empty
    case insecure(String)

    var errorDescription: String? {
        switch self {
        case .noKey:
            return "还没有保存 API Key（设置 → AI 辅导）"
        case .noModel:
            return "还没有填模型名（设置 → AI 辅导）"
        case .badURL:
            return "Base URL 不合法，检查一下有没有写错"
        case .http(let code, let body):
            return "接口返回 HTTP " + String(code) + "：" + body
        case .empty:
            return "模型没有返回内容"
        case .insecure(let why):
            return why
        }
    }
}

/// AI 接口客户端：网页版三种格式的移植（通用 OpenAI 兼容 / DeepSeek / 百炼 qwen 原生）。
///
/// API Key 由调用方从钥匙串取出后传入，客户端自己不碰钥匙串。
/// 所有回调（onDelta / completion）一律回到主线程，界面可以直接刷 UI。
struct AIClient {
    var cfg: AICfg
    var key: String

    /// 可选接口格式：id / 显示名 / 默认 Base URL。
    static let formats: [(id: String, name: String, base: String)] = [
        ("openai", "通用兼容（OpenAI 格式）", "https://api.openai.com/v1"),
        ("deepseek", "DeepSeek 官方", "https://api.deepseek.com/v1"),
        ("qwen", "百炼 qwen（DashScope 原生）", "https://dashscope.aliyuncs.com/api/v1")
    ]

    static func formatName(_ id: String) -> String {
        formats.first { $0.id == id }?.name ?? formats[0].name
    }

    static func defaultBase(_ id: String) -> String {
        formats.first { $0.id == id }?.base ?? formats[0].base
    }

    /// 实际使用的 Base URL：没填就用格式自带的默认地址，尾部斜杠去掉。
    var base: String {
        var s = cfg.base.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = AIClient.defaultBase(cfg.format) }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    var model: String {
        cfg.model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isQwen: Bool { cfg.format == "qwen" }

    private func url(_ path: String) -> URL? {
        URL(string: base + path)
    }

    private func request(_ path: String, timeout: TimeInterval) throws -> URLRequest {
        guard let u = url(path) else { throw AIError.badURL }
        // F-033：公网 http 明文会泄露 Bearer API Key，与原生版一致直接阻止（局域网 http 放行）
        if let why = NetSafety.plaintextBlockReason(u, label: "AI 接口地址") { throw AIError.insecure(why) }
        var req = URLRequest(url: u)
        req.timeoutInterval = timeout
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        return req
    }

    /// 结果统一回主线程：已经在主线程就直接回调。
    private func deliver<T>(_ result: Result<T, Error>, _ completion: @escaping (Result<T, Error>) -> Void) {
        if Thread.isMainThread {
            completion(result)
        } else {
            DispatchQueue.main.async { completion(result) }
        }
    }

    // MARK: - 模型列表

    /// 拉取可用模型名：先试 /models，非 qwen 再试 /v1/models（有的网关只认后者）。
    func models(_ completion: @escaping (Result<[String], Error>) -> Void) {
        if key.isEmpty { deliver(.failure(AIError.noKey), completion); return }
        var paths = ["/models"]
        if !isQwen { paths.append("/v1/models") }
        tryModels(paths, 0, "未知错误", completion)
    }

    private func tryModels(_ paths: [String], _ index: Int, _ lastErr: String,
                           _ completion: @escaping (Result<[String], Error>) -> Void) {
        guard index < paths.count else {
            deliver(.failure(AIError.http(0, lastErr)), completion)
            return
        }
        guard let req = try? request(paths[index], timeout: 25) else {
            tryModels(paths, index + 1, "Base URL 不合法", completion)
            return
        }
        URLSession.shared.dataTask(with: req) { data, resp, error in
            if let error = error {
                self.tryModels(paths, index + 1, error.localizedDescription, completion)
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code >= 400 {
                self.tryModels(paths, index + 1, "HTTP " + String(code), completion)
                return
            }
            guard let data = data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                self.tryModels(paths, index + 1, "返回不是 JSON", completion)
                return
            }
            var ids: [String] = []
            let arr = (obj["data"] as? [[String: Any]]) ?? (obj["models"] as? [[String: Any]]) ?? []
            for m in arr {
                if let s = m["id"] as? String { ids.append(s) }
                else if let s = m["model_id"] as? String { ids.append(s) }
                else if let s = m["model"] as? String { ids.append(s) }
                else if let s = m["name"] as? String { ids.append(s) }
            }
            if !ids.isEmpty {
                self.deliver(.success(ids.sorted()), completion)
            } else {
                self.tryModels(paths, index + 1, "返回里没有模型列表", completion)
            }
        }.resume()
    }

    // MARK: - 对话

    /// 流式对话（SSE）：逐帧 onDelta 回到主线程，结束 / 出错时 completion 回到主线程。
    func chat(_ messages: [AIChatMessage], onDelta: @escaping (String) -> Void,
              completion: @escaping (Result<Void, Error>) -> Void) {
        if key.isEmpty { deliver(.failure(AIError.noKey), completion); return }
        if model.isEmpty { deliver(.failure(AIError.noModel), completion); return }

        let path = isQwen ? "/services/aigc/text-generation/generation" : "/chat/completions"
        var req: URLRequest
        do {
            req = try request(path, timeout: 120)
        } catch {
            deliver(.failure(error), completion)
            return
        }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if isQwen { req.setValue("enable", forHTTPHeaderField: "X-DashScope-SSE") }

        let raw: [[String: Any]] = messages.map { ["role": $0.role, "content": $0.content] }
        var body: [String: Any] = ["model": model]
        if isQwen {
            body["input"] = ["messages": raw]
            body["parameters"] = [
                "result_format": "message",
                "incremental_output": true,
                "temperature": cfg.temperature
            ]
        } else {
            body["messages"] = raw
            body["stream"] = true
            body["temperature"] = cfg.temperature
        }
        do {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            deliver(.failure(error), completion)
            return
        }

        AIClientStream(format: cfg.format, onDelta: onDelta, onFinish: completion).start(req)
    }

    /// 非流式一次性问答：批改只要三行结构化结论，不需要打字机效果。
    func chatOnce(_ messages: [AIChatMessage], completion: @escaping (Result<String, Error>) -> Void) {
        if key.isEmpty { deliver(.failure(AIError.noKey), completion); return }
        if model.isEmpty { deliver(.failure(AIError.noModel), completion); return }

        let path = isQwen ? "/services/aigc/text-generation/generation" : "/chat/completions"
        var req: URLRequest
        do {
            req = try request(path, timeout: 90)
        } catch {
            deliver(.failure(error), completion)
            return
        }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let raw: [[String: Any]] = messages.map { ["role": $0.role, "content": $0.content] }
        var body: [String: Any] = ["model": model]
        if isQwen {
            body["input"] = ["messages": raw]
            body["parameters"] = ["result_format": "message", "temperature": cfg.temperature]
        } else {
            body["messages"] = raw
            body["stream"] = false
            body["temperature"] = cfg.temperature
        }
        do {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            deliver(.failure(error), completion)
            return
        }

        URLSession.shared.dataTask(with: req) { data, resp, error in
            if let error = error {
                self.deliver(.failure(error), completion)
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let text = String(data: data ?? Data(), encoding: .utf8) ?? ""
            if code >= 400 {
                self.deliver(.failure(AIError.http(code, String(text.prefix(240)))), completion)
                return
            }
            if let s = AIClient.whole(text, format: self.cfg.format),
               !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.deliver(.success(s), completion)
                return
            }
            self.deliver(.failure(AIError.empty), completion)
        }.resume()
    }

    /// 设置页的连通性自检：模型肯回一句话就算通。
    func ping(_ completion: @escaping (Result<String, Error>) -> Void) {
        var acc = ""
        chat([AIChatMessage("user", "只回复两个字：可用")], onDelta: { d in acc += d }) { result in
            switch result {
            case .success:
                let s = acc.trimmingCharacters(in: .whitespacesAndNewlines)
                completion(.success(s.isEmpty ? "（空回复）" : s))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    // MARK: - 响应解析

    /// SSE 一帧里的增量文本。
    static func delta(_ payload: String, format: String) -> String? {
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if format == "qwen" {
            guard let out = obj["output"] as? [String: Any] else { return nil }
            if let choices = out["choices"] as? [[String: Any]],
               let first = choices.first,
               let msg = first["message"] as? [String: Any],
               let c = msg["content"] as? String, !c.isEmpty { return c }
            if let text = out["text"] as? String, !text.isEmpty { return text }
            return nil
        }
        guard let choices = obj["choices"] as? [[String: Any]],
              let first = choices.first else { return nil }
        if let d = first["delta"] as? [String: Any],
           let c = d["content"] as? String, !c.isEmpty { return c }
        if let m = first["message"] as? [String: Any],
           let c = m["content"] as? String, !c.isEmpty { return c }
        return nil
    }

    /// 整段（非流式）响应里的正文。
    static func whole(_ text: String, format: String) -> String? {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if format == "qwen", let out = obj["output"] as? [String: Any] {
            // result_format=message 时正文在 output.choices[0].message.content，
            // 只看 output.text 会永远拿到空串。
            if let choices = out["choices"] as? [[String: Any]],
               let first = choices.first,
               let msg = first["message"] as? [String: Any],
               let c = msg["content"] as? String, !c.isEmpty { return c }
            if let s = out["text"] as? String, !s.isEmpty { return s }
        }
        if let choices = obj["choices"] as? [[String: Any]],
           let first = choices.first,
           let m = first["message"] as? [String: Any],
           let c = m["content"] as? String, !c.isEmpty { return c }
        return nil
    }
}

/// 手写的 SSE 读取：按行缓冲 data: 帧，逐帧解析增量。
///
/// 解析在 URLSession 的后台队列上做，onDelta / onFinish 一律派回主线程，
/// 主队列 FIFO 保证「所有增量都先于 completion 到达」。
private final class AIClientStream: NSObject, URLSessionDataDelegate {
    private let format: String
    private let onDelta: (String) -> Void
    private var onFinish: ((Result<Void, Error>) -> Void)?
    private var session: URLSession?
    private var task: URLSessionDataTask?

    /// 尚未凑成整行的字节；scan 之前的部分已经处理过。
    private var bytes: [UInt8] = []
    private var scan = 0
    private var status = 0
    private var plain = ""
    private var errorText = ""
    private var emitted = false
    private var finished = false

    init(format: String, onDelta: @escaping (String) -> Void,
         onFinish: @escaping (Result<Void, Error>) -> Void) {
        self.format = format
        self.onDelta = onDelta
        self.onFinish = onFinish
        super.init()
    }

    func start(_ request: URLRequest) {
        let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        session = s
        let t = s.dataTask(with: request)
        task = t
        t.resume()
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !finished else { return }
        bytes.append(contentsOf: data)
        while let nl = bytes[scan...].firstIndex(of: 0x0A) {
            let line = String(data: Data(bytes[scan..<nl]), encoding: .utf8) ?? ""
            scan = nl + 1
            handle(line: line)
            if finished { break }
        }
        if scan > 0 {
            bytes.removeFirst(scan)
            scan = 0
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !finished else { return }
        // 末尾没有换行的最后一行也要算进去。
        if scan < bytes.count {
            let line = String(data: Data(bytes[scan...]), encoding: .utf8) ?? ""
            scan = bytes.count
            handle(line: line)
            if finished { return }
        }
        if let error = error {
            complete(.failure(error))
            return
        }
        if status >= 400 {
            complete(.failure(AIError.http(status, String(errorText.prefix(240)))))
            return
        }
        if emitted {
            complete(.success(()))
            return
        }
        // 有的网关不按 SSE 走：整段 JSON 也认。
        if let whole = AIClient.whole(plain, format: format) {
            DispatchQueue.main.async { self.onDelta(whole) }
            complete(.success(()))
            return
        }
        complete(.failure(AIError.empty))
    }

    // MARK: - 逐行

    private func handle(line raw: String) {
        // CRLF 的行尾 \r 要先去掉，否则按空白裁剪认不出 "data:"。
        var line = raw
        if line.hasSuffix("\r") { line.removeLast() }
        if status >= 400 {
            errorText += line
            return
        }
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("data:") {
            let payload = String(t.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" {
                complete(.success(()))
                return
            }
            if let d = AIClient.delta(payload, format: format) {
                emitted = true
                DispatchQueue.main.async { self.onDelta(d) }
            }
        } else if !t.isEmpty {
            plain += line
        }
    }

    /// 只收尾一次：停掉剩余数据、释放 session（delegate 由 session 强引用），结果回主线程。
    private func complete(_ result: Result<Void, Error>) {
        guard !finished, let callback = onFinish else { return }
        finished = true
        onFinish = nil
        task?.cancel()
        session?.finishTasksAndInvalidate()
        session = nil
        DispatchQueue.main.async { callback(result) }
    }
}
