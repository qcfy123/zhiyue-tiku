import Foundation
import Security

/// WebDAV 密码存系统钥匙串：不进 data.json、不进导出备份、不随云同步外传。
enum WebDAVKeyStore {
    private static let service = "com.zhiyue.tiku.webdav"
    private static let account = "password"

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

enum DavError: LocalizedError {
    case badURL
    case auth
    case http(Int, String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "WebDAV 地址不合法，请检查服务器地址"
        case .auth: return "账号或应用密码不对（401）"
        case let .http(code, msg): return "服务器返回 " + String(code) + (msg.isEmpty ? "" : "：" + msg)
        case let .network(msg): return msg
        }
    }
}

struct WebDAVClient {
    var base: String
    var user: String
    var pass: String
    var root: String
    var proxy: String

    init(_ cfg: SyncCfg, password: String) {
        base = cfg.davBase.trimmingCharacters(in: .whitespacesAndNewlines)
        user = cfg.davUser.trimmingCharacters(in: .whitespacesAndNewlines)
        pass = password
        root = cfg.davRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        proxy = cfg.davProxy.trimmingCharacters(in: .whitespacesAndNewlines)
        if root.isEmpty { root = "zhiyue-tiku" }
    }

    static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }

    func url(path: String) -> URL? {
        var b = base
        while b.hasSuffix("/") { b.removeLast() }
        if b.isEmpty { return nil }
        var full = b
        for seg in root.split(separator: "/") where !seg.isEmpty {
            full += "/" + WebDAVClient.enc(String(seg))
        }
        for seg in path.split(separator: "/") where !seg.isEmpty {
            full += "/" + WebDAVClient.enc(String(seg))
        }
        if !proxy.isEmpty {
            if proxy.contains("{url}") {
                let enc = full.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? full
                full = proxy.replacingOccurrences(of: "{url}", with: enc)
            } else if proxy.hasSuffix("/") || proxy.hasSuffix("=") {
                let enc = full.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? full
                full = proxy + enc
            } else {
                let enc = full.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? full
                full = proxy + "?url=" + enc
            }
        }
        return URL(string: full)
    }

    func auth() -> String? {
        guard !user.isEmpty else { return nil }
        let raw = user + ":" + pass
        return "Basic " + Data(raw.utf8).base64EncodedString()
    }

    private func send(_ method: String, _ path: String, body: Data?, contentType: String?, timeout: TimeInterval) async throws -> (Int, Data) {
        guard let u = url(path: path) else { throw DavError.badURL }
        var req = URLRequest(url: u, timeoutInterval: timeout)
        req.httpMethod = method
        if let a = auth() { req.setValue(a, forHTTPHeaderField: "Authorization") }
        if let ct = contentType { req.setValue(ct, forHTTPHeaderField: "Content-Type") }
        if method == "PROPFIND" { req.setValue("1", forHTTPHeaderField: "Depth") }
        if let body = body {
            req.httpBody = body
            req.setValue(String(body.count), forHTTPHeaderField: "Content-Length")
        }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw DavError.network("没有拿到 HTTP 响应")
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                throw DavError.auth
            }
            return (http.statusCode, data)
        } catch let e as DavError {
            throw e
        } catch {
            throw DavError.network("连接失败：" + error.localizedDescription)
        }
    }

    /// 建目录：201 新建成功，405/301 已存在，都算成功
    func mkcol(_ path: String) async throws {
        let (code, body) = try await send("MKCOL", path, body: nil, contentType: nil, timeout: 25)
        if code == 201 || code == 200 || code == 204 || code == 405 || code == 301 || code == 409 {
            return
        }
        throw DavError.http(code, WebDAVClient.text(body))
    }

    @discardableResult
    func put(_ path: String, _ text: String) async throws -> Int {
        let (code, body) = try await send("PUT", path, body: Data(text.utf8), contentType: "application/json; charset=utf-8", timeout: 60)
        if code >= 200 && code < 300 { return code }
        throw DavError.http(code, WebDAVClient.text(body))
    }

    func get(_ path: String) async throws -> String? {
        let (code, body) = try await send("GET", path, body: nil, contentType: nil, timeout: 60)
        if code == 404 { return nil }
        if code >= 200 && code < 300 { return String(data: body, encoding: .utf8) }
        throw DavError.http(code, WebDAVClient.text(body))
    }

    /// 逐层建目录：root、root/papers、root/wrong、root/wrong/by-type、root/records
    func ensureDirs() async throws {
        for p in ["", "papers", "wrong", "wrong/by-type", "records"] {
            try await mkcol(p)
        }
    }

    static func text(_ data: Data) -> String {
        let head = data.prefix(300)
        return String(data: Data(head), encoding: .utf8) ?? ""
    }

    func probe() async throws -> String {
        guard let u = url(path: "meta.json") else { throw DavError.badURL }
        let (code, _) = try await send("PROPFIND", "meta.json", body: nil, contentType: nil, timeout: 25)
        if code == 207 || code == 200 || code == 404 { return "可达：" + u.absoluteString }
        return "响应 " + String(code) + "：" + u.absoluteString
    }
}
