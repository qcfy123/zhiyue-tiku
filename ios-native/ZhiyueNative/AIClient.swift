import Foundation
import Security

struct AIChatMessage: Codable, Equatable, Hashable {
    var role: String
    var content: String

    init(_ role: String, _ content: String) {
        self.role = role
        self.content = content
    }
}

enum AIError: LocalizedError {
    case noKey
    case noModel
    case badURL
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
        case .http(let code, let body):
            return "接口返回 HTTP " + String(code) + "：" + body
        case .empty:
            return "模型没有返回内容"
        }
    }
}

/// API Key 存系统钥匙串，不写进 data.json，导出备份也不会带出去。
enum AIKeyStore {
    private static let service = "com.zhiyue.tiku.ai"
    private static let account = "apiKey"

    static func load() -> String {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let s = String(data: data, encoding: .utf8) else { return "" }
        return s
    }

    @discardableResult
    static func save(_ value: String) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(base as CFDictionary)
        if value.isEmpty { return true }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

/// 网页版三种接口格式的移植：通用 OpenAI 兼容 / DeepSeek / 百炼 qwen 原生。
struct AIClient {
    var cfg: AICfg
    var key: String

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

    var base: String {
        var s = cfg.base.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = AIClient.defaultBase(cfg.format) }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    var model: String {
        cfg.model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func url(_ path: String) -> URL? {
        URL(string: base + path)
    }

    // MARK: 模型列表

    @MainActor
    func models() async throws -> [String] {
        if key.isEmpty { throw AIError.noKey }
        var paths = ["/models"]
        if cfg.format != "qwen" { paths.append("/v1/models") }
        var lastErr = "未知错误"
        for p in paths {
            guard let u = url(p) else {
                lastErr = "Base URL 不合法"
                continue
            }
            var req = URLRequest(url: u)
            req.timeoutInterval = 25
            req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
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

    // MARK: 对话（流式）

    /// 标 @MainActor：await 回来之后 onDelta 仍在主线程调用，调用方可以直接改 @Published。
    @MainActor
    func chat(_ messages: [AIChatMessage], onDelta: @escaping (String) -> Void) async throws {
        if key.isEmpty { throw AIError.noKey }
        if model.isEmpty { throw AIError.noModel }

        let qwen = cfg.format == "qwen"
        let path = qwen ? "/services/aigc/text-generation/generation" : "/chat/completions"
        guard let u = url(path) else { throw AIError.badURL }

        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if qwen { req.setValue("enable", forHTTPHeaderField: "X-DashScope-SSE") }

        let raw: [[String: Any]] = messages.map { ["role": $0.role, "content": $0.content] }
        var body: [String: Any] = ["model": model]
        if qwen {
            body["input"] = ["messages": raw]
            let params: [String: Any] = [
                "result_format": "message",
                "incremental_output": true,
                "temperature": cfg.temperature
            ]
            body["parameters"] = params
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

        var emitted = false
        var plain = ""
        for try await line in bytes.lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("data:") {
                let payload = String(t.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { return }
                if let d = AIClient.delta(payload, format: cfg.format) {
                    emitted = true
                    onDelta(d)
                }
            } else if !t.isEmpty {
                plain += line
            }
        }
        if emitted { return }
        if let whole = AIClient.whole(plain, format: cfg.format) {
            onDelta(whole)
            return
        }
        throw AIError.empty
    }

    /// 非流式一次性问答：批改只要三行结构化结论，不需要打字机效果。
    @MainActor
    func chatOnce(_ messages: [AIChatMessage]) async throws -> String {
        if key.isEmpty { throw AIError.noKey }
        if model.isEmpty { throw AIError.noModel }

        let qwen = cfg.format == "qwen"
        let path = qwen ? "/services/aigc/text-generation/generation" : "/chat/completions"
        guard let u = url(path) else { throw AIError.badURL }

        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let raw: [[String: Any]] = messages.map { ["role": $0.role, "content": $0.content] }
        var body: [String: Any] = ["model": model]
        if qwen {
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

    /// 设置页的连通性自检：只要模型肯回一句话就算通。
    @MainActor
    func ping() async throws -> String {
        var acc = ""
        try await chat([AIChatMessage("user", "只回复两个字：可用")]) { d in acc += d }
        let s = acc.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "（空回复）" : s
    }

    // MARK: 解析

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

    static func whole(_ text: String, format: String) -> String? {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if format == "qwen",
           let out = obj["output"] as? [String: Any] {
            // result_format=message 时非流式响应在 output.choices[0].message.content，
            // 只看 output.text 会永远拿到空串（练习模式 AI 复核失效的根因）。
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
