import Foundation

enum AIError: LocalizedError {
    case noKey
    case noModel
    case badURL
    case insecure(String)
    case http(Int, String)
    case empty

    var errorDescription: String? {
        switch self {
        case .noKey:
            return "还没有保存 API Key（设置 → AI 辅导）"
        case .noModel:
            return "还没有填模型名（设置 → AI 辅导）"
        case .badURL:
            return "Base URL 不合法，检查一下有没有写错"
        case .insecure(let why):
            return why
        case .http(let code, let body):
            return "接口返回 HTTP " + String(code) + "：" + body
        case .empty:
            return "模型没有返回内容"
        }
    }
}

/// AI 接口客户端：网页版三种格式的移植（通用 OpenAI 兼容 / DeepSeek / 百炼 qwen 原生）。
///
/// API Key 由调用方从钥匙串取出后传入，客户端自己不碰钥匙串。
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
        if let why = NetSafety.plaintextBlockReason(u, label: "AI 接口地址") {
            throw AIError.insecure(why)
        }
        var req = URLRequest(url: u)
        req.timeoutInterval = timeout
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        return req
    }

    // MARK: - 模型列表

    /// 拉取可用模型名：先试 /models，非 qwen 再试 /v1/models（有的网关只认后者）。
    @MainActor
    func models() async throws -> [String] {
        if key.isEmpty { throw AIError.noKey }
        var paths = ["/models"]
        if !isQwen { paths.append("/v1/models") }
        var lastErr = "未知错误"
        for p in paths {
            guard let req = try? request(p, timeout: 25) else {
                lastErr = "Base URL 不合法"
                continue
            }
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code >= 400 {
                    lastErr = "HTTP " + String(code)
                    continue
                }
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    lastErr = "返回不是 JSON"
                    continue
                }
                var ids: [String] = []
                let arr = (obj["data"] as? [[String: Any]]) ?? (obj["models"] as? [[String: Any]]) ?? []
                for m in arr {
                    if let s = m["id"] as? String { ids.append(s) }
                    else if let s = m["model_id"] as? String { ids.append(s) }
                    else if let s = m["model"] as? String { ids.append(s) }
                    else if let s = m["name"] as? String { ids.append(s) }
                }
                if !ids.isEmpty { return ids.sorted() }
                lastErr = "返回里没有模型列表"
            } catch {
                lastErr = error.localizedDescription
            }
        }
        throw AIError.http(0, lastErr)
    }

    // MARK: - 对话

    /// 流式对话事件：SSE 增量 / 结束。
    enum StreamEvent: Sendable {
        case delta(String)
        case done
    }

    /// 事件流：SSE 读取与解析在后台任务完成，主线程只消费增量（避免每个 token 回主线程解析）。
    /// 取消迭代（任务取消 / 提前退出）会终止底层 URLSession 读取任务。
    nonisolated func streamChat(_ messages: [AIChatMessage]) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task.detached(priority: .userInitiated) { [self] in
                do {
                    try await self.runStream(messages) { event in
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 流式对话（兼容旧调用方）：内部消费事件流，onDelta 回到调用方所在的 MainActor。
    @MainActor
    func chat(_ messages: [AIChatMessage], onDelta: @escaping (String) -> Void) async throws {
        for try await event in streamChat(messages) {
            if Task.isCancelled { throw CancellationError() }
            if case .delta(let d) = event { onDelta(d) }
        }
    }

    private nonisolated func runStream(_ messages: [AIChatMessage],
                                       emit: @escaping @Sendable (StreamEvent) -> Void) async throws {
        if key.isEmpty { throw AIError.noKey }
        if model.isEmpty { throw AIError.noModel }

        let path = isQwen ? "/services/aigc/text-generation/generation" : "/chat/completions"
        var req = try request(path, timeout: 120)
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
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code >= 400 {
            var text = ""
            for try await line in bytes.lines { text += line }
            throw AIError.http(code, String(text.prefix(240)))
        }

        var accumulated = ""
        var plain = ""
        for try await line in bytes.lines {
            if Task.isCancelled { throw CancellationError() }
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("data:") {
                let payload = String(t.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                if let d = AIClient.delta(payload, format: cfg.format) {
                    accumulated += d
                    emit(.delta(d))
                }
            } else if !t.isEmpty {
                plain += line
            }
        }
        // 收到 [DONE] 不代表回答正文有效：累计正文必须非空才算成功（012）。
        if !accumulated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            emit(.done)
            return
        }
        // 有的网关不按 SSE 走：整段 JSON 也认。
        if let whole = AIClient.whole(plain, format: cfg.format),
           !whole.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            emit(.delta(whole))
            emit(.done)
            return
        }
        throw AIError.empty
    }

    /// 非流式一次性问答：批改只要三行结构化结论，不需要打字机效果。
    @MainActor
    func chatOnce(_ messages: [AIChatMessage]) async throws -> String {
        if key.isEmpty { throw AIError.noKey }
        if model.isEmpty { throw AIError.noModel }

        let path = isQwen ? "/services/aigc/text-generation/generation" : "/chat/completions"
        var req = try request(path, timeout: 90)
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
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(data: data, encoding: .utf8) ?? ""
        if code >= 400 { throw AIError.http(code, String(text.prefix(240))) }
        if let s = AIClient.whole(text, format: cfg.format),
           !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return s
        }
        throw AIError.empty
    }

    /// 设置页的连通性自检：模型肯回一句话就算通。
    @MainActor
    func ping() async throws -> String {
        var acc = ""
        try await chat([AIChatMessage("user", "只回复两个字：可用")]) { d in acc += d }
        let s = acc.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "（空回复）" : s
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
