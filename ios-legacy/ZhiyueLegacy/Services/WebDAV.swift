import Foundation
import Darwin

/// 同步失败的四类原因，按「用户能不能自己修好」分开：
/// 地址写错、凭据不对、服务器明确拒绝（带状态码和响应片段）、根本没连上。
enum DavError: LocalizedError {
    case badURL
    case auth
    case http(Int, String)
    case network(String)
    case insecure(String)

    var errorDescription: String? {
        switch self {
        case .badURL:
            return "WebDAV 地址不合法，请检查服务器地址"
        case .auth:
            return "账号或应用密码不对（401）"
        case .http(let code, let detail):
            return "服务器返回 " + String(code) + (detail.isEmpty ? "" : "：" + detail)
        case .network(let detail):
            return detail
        case .insecure(let detail):
            return detail
        }
    }
}

/// 网络安全底线（与原生版同规则，F-033）：默认只走 HTTPS；http 明文仅放行明确的局域网地址
/// （RFC1918 私有 IPv4、回环、链路本地、IPv6 ULA/回环/链路本地、localhost、*.local、无点主机名）。
enum NetSafety {
    static func isLocalHost(_ host: String) -> Bool {
        var h = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("[") && h.hasSuffix("]") { h = String(h.dropFirst().dropLast()) }
        if let pct = h.firstIndex(of: "%") { h = String(h[..<pct]) }
        while h.hasSuffix(".") { h.removeLast() }
        guard !h.isEmpty else { return false }
        if h == "localhost" || h.hasSuffix(".local") { return true }
        if !h.contains(".") && !h.contains(":") { return true }
        if isIPv4Literal(h) { return isLocalIPv4(h) }
        if h.contains(":") { return isLocalIPv6(h) }
        return false
    }

    private static func isIPv4Literal(_ h: String) -> Bool {
        let parts = h.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { p in
            !p.isEmpty && p.count <= 3 && p.allSatisfy { $0.isASCII && $0.isNumber }
        }
    }

    private static func isLocalIPv4(_ host: String) -> Bool {
        var addr = in_addr()
        guard inet_pton(AF_INET, host, &addr) == 1 else { return false }
        let b = withUnsafeBytes(of: &addr) { Array($0) }
        guard b.count == 4 else { return false }
        switch b[0] {
        case 10: return true
        case 127: return true
        case 169: return b[1] == 254
        case 172: return (16...31).contains(b[1])
        case 192: return b[1] == 168
        default: return false
        }
    }

    private static func isLocalIPv6(_ host: String) -> Bool {
        var addr = in6_addr()
        guard inet_pton(AF_INET6, host, &addr) == 1 else { return false }
        let b = withUnsafeBytes(of: &addr) { Array($0) }
        guard b.count == 16 else { return false }
        if b[0...14].allSatisfy({ $0 == 0 }) && b[15] == 1 { return true }
        if b[0...9].allSatisfy({ $0 == 0 }), b[10] == 0xff, b[11] == 0xff {
            return isLocalIPv4("\(b[12]).\(b[13]).\(b[14]).\(b[15])")
        }
        if (b[0] & 0xfe) == 0xfc { return true }
        if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return true }
        return false
    }

    static func plaintextBlockReason(_ url: URL, label: String = "服务器地址") -> String? {
        guard url.scheme?.lowercased() == "http", let host = url.host, !isLocalHost(host) else { return nil }
        return label + "是公网 http 明文地址，账号密码会不加密传输，已阻止请求。请改用 https；局域网 IP 或 .local 地址可继续用 http。"
    }

    static func httpWarning(_ base: String) -> String? {
        let s = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: s), u.scheme?.lowercased() == "http", let host = u.host else { return nil }
        if isLocalHost(host) {
            return "当前为局域网 http 明文连接：密码不加密传输，请仅在可信局域网内使用。"
        }
        return "公网地址必须使用 https：http 明文会泄露账号密码，请求将被阻止。"
    }
}

/// WebDAV 客户端：把同步配置翻译成 HTTP 请求，自身不存任何状态。
///
/// 密码由调用方从 SecretStore 取出后传进来——这里不碰钥匙串，
/// 免得同一份凭据出现两处读写、也免得客户端意外把密码带进备份。
/// 所有回调一律回主线程。
struct WebDAVClient {
    /// 服务器根地址（已去首尾空白）。
    var base: String
    var user: String
    var pass: String
    /// 远端目录名，空则退回 zhiyue-tiku。
    var root: String
    /// 可选中转前缀：浏览器跨域访问不了 WebDAV 时，用它把目标地址包一层。
    var proxy: String

    init(_ cfg: SyncCfg, password: String) {
        base = cfg.davBase.trimmingCharacters(in: .whitespacesAndNewlines)
        user = cfg.davUser.trimmingCharacters(in: .whitespacesAndNewlines)
        pass = password
        root = cfg.davRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        proxy = cfg.davProxy.trimmingCharacters(in: .whitespacesAndNewlines)
        if root.isEmpty { root = "zhiyue-tiku" }
    }

    // MARK: - 地址与凭据

    /// 单个路径段的转义：按 URL path 规则编码，斜杠由调用方自己切分后再拼。
    static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? s
    }

    /// 路径段安全校验（F-034）：拒绝 .、..、反斜杠、百分号（编码后的分隔符）与控制字符。
    static func safeSegment(_ s: String) -> Bool {
        if s.isEmpty || s == "." || s == ".." { return false }
        if s.contains("\\") || s.contains("%") { return false }
        return !s.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    /// 目标服务器地址（不含代理包装），供明文检查用；任何路径段非法都整体拒绝。
    private func directURL(path: String) -> URL? {
        var host = base
        while host.hasSuffix("/") { host.removeLast() }
        guard !host.isEmpty else { return nil }

        var target = host
        for seg in (root.split(separator: "/") + path.split(separator: "/")) where !seg.isEmpty {
            guard WebDAVClient.safeSegment(String(seg)) else { return nil }
            target += "/" + WebDAVClient.enc(String(seg))
        }
        return URL(string: target)
    }

    func url(path: String) -> URL? {
        guard var target = directURL(path: path)?.absoluteString else { return nil }

        if !proxy.isEmpty {
            // 目标地址整体按 query 规则再转一次，否则代理会把其中的 & ? 当成自己的参数。
            let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? target
            if proxy.contains("{url}") {
                // 占位符写法：替换到模板指定的位置。
                target = proxy.replacingOccurrences(of: "{url}", with: encoded)
            } else if proxy.hasSuffix("/") || proxy.hasSuffix("=") {
                // 已经把分隔符写好了（路径式或查询参数式），直接接在后面。
                target = proxy + encoded
            } else {
                // 其它情况按最常见的 "?url=" 拼。
                target = proxy + "?url=" + encoded
            }
        }
        return URL(string: target)
    }

    /// Basic 认证头。没填账号就不带认证头：有些公共只读目录匿名也能访问。
    func auth() -> String? {
        guard !user.isEmpty else { return nil }
        let pair = user + ":" + pass
        return "Basic " + Data(pair.utf8).base64EncodedString()
    }

    // MARK: - 传输

    /// 结果统一回主线程：已经在主线程就直接回调。
    private func deliver<T>(_ result: Result<T, Error>, _ completion: @escaping (Result<T, Error>) -> Void) {
        if Thread.isMainThread {
            completion(result)
        } else {
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// 发一个请求，回调里给（状态码，响应体）。
    private func send(_ method: String, _ path: String, body: Data?,
                      contentType: String?, timeout: TimeInterval,
                      completion: @escaping (Result<(Int, Data), Error>) -> Void) {
        guard let direct = directURL(path: path) else {
            deliver(.failure(DavError.badURL), completion)
            return
        }
        // 明文阻止（F-033）：目标地址与代理地址都检查，Basic 凭据绝不经公网 http 发送
        if let why = NetSafety.plaintextBlockReason(direct) {
            deliver(.failure(DavError.insecure(why)), completion)
            return
        }
        guard let target = url(path: path) else {
            deliver(.failure(DavError.badURL), completion)
            return
        }
        if let why = NetSafety.plaintextBlockReason(target, label: proxy.isEmpty ? "服务器地址" : "代理地址") {
            deliver(.failure(DavError.insecure(why)), completion)
            return
        }

        var req = URLRequest(url: target, timeoutInterval: timeout)
        req.httpMethod = method
        if let a = auth() { req.setValue(a, forHTTPHeaderField: "Authorization") }
        if let ct = contentType { req.setValue(ct, forHTTPHeaderField: "Content-Type") }
        // PROPFIND 只探一层（meta.json 在不在），不需要整棵目录树。
        if method == "PROPFIND" { req.setValue("1", forHTTPHeaderField: "Depth") }
        if let body = body {
            req.httpBody = body
            req.setValue(String(body.count), forHTTPHeaderField: "Content-Length")
        }

        URLSession.shared.dataTask(with: req) { data, response, error in
            if let error = error {
                // 只包传输层的失败。后面自己抛的 DavError 不经过这里，
                // 否则 401 会被误报成「连接失败」，用户就不知道该去改密码。
                self.deliver(.failure(DavError.network("连接失败：" + error.localizedDescription)), completion)
                return
            }
            guard let http = response as? HTTPURLResponse else {
                self.deliver(.failure(DavError.network("没有拿到 HTTP 响应")), completion)
                return
            }
            // 401 未认证、403 被拒：都归到凭据问题，提示语才指向正确的修法。
            if http.statusCode == 401 || http.statusCode == 403 {
                self.deliver(.failure(DavError.auth), completion)
                return
            }
            self.deliver(.success((http.statusCode, data ?? Data())), completion)
        }.resume()
    }

    /// 建目录。201 = 新建成功；405 / 301 = 目录已存在；200 / 204 也算成功。
    /// F-029：409 表示上级目录不存在（或服务端拒绝创建），不再误报成功。
    func mkcol(_ path: String, completion: @escaping (Result<Void, Error>) -> Void) {
        send("MKCOL", path, body: nil, contentType: nil, timeout: 25) { result in
            switch result {
            case .success(let (code, body)):
                switch code {
                case 200, 201, 204, 301, 405:
                    completion(.success(()))
                case 409:
                    completion(.failure(DavError.http(409, "上级目录不存在或尚未创建")))
                default:
                    completion(.failure(DavError.http(code, WebDAVClient.text(body))))
                }
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    /// 上传一个文件；成功时带回状态码。
    func put(_ path: String, _ text: String, completion: @escaping (Result<Int, Error>) -> Void) {
        send("PUT", path, body: Data(text.utf8),
             contentType: "application/json; charset=utf-8", timeout: 60) { result in
            switch result {
            case .success(let (code, body)):
                guard (200..<300).contains(code) else {
                    completion(.failure(DavError.http(code, WebDAVClient.text(body))))
                    return
                }
                completion(.success(code))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    /// 读一个文件。404 回 success(nil) 而不是报错：首次同步时远端本来就没有这些文件。
    func get(_ path: String, completion: @escaping (Result<String?, Error>) -> Void) {
        send("GET", path, body: nil, contentType: nil, timeout: 60) { result in
            switch result {
            case .success(let (code, body)):
                if code == 404 {
                    completion(.success(nil))
                    return
                }
                guard (200..<300).contains(code) else {
                    completion(.failure(DavError.http(code, WebDAVClient.text(body))))
                    return
                }
                completion(.success(String(data: body, encoding: .utf8)))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    /// 逐层建目录：root、root/papers、root/wrong、root/wrong/by-type、root/records。
    /// 必须自上而下：父目录不存在时 MKCOL 子目录会被服务端拒绝。
    func ensureDirs(_ completion: @escaping (Result<Void, Error>) -> Void) {
        let dirs = ["", "papers", "wrong", "wrong/by-type", "records"]
        func step(_ index: Int) {
            guard index < dirs.count else {
                completion(.success(()))
                return
            }
            mkcol(dirs[index]) { result in
                switch result {
                case .success:
                    step(index + 1)
                case .failure(let error):
                    completion(.failure(error))
                }
            }
        }
        step(0)
    }

    /// 报错里附带的响应片段：只取前 300 字节，够看懂服务端说了什么，
    /// 又不会把整页 HTML 塞进提示框。
    static func text(_ data: Data) -> String {
        String(data: Data(data.prefix(300)), encoding: .utf8) ?? ""
    }

    /// 连通性自检：对 meta.json 发一次 PROPFIND。
    /// 207 是标准多状态响应，200 也算通；404 说明目录可达、只是还没有数据，同样算通。
    func probe(_ completion: @escaping (Result<String, Error>) -> Void) {
        guard let target = url(path: "meta.json") else {
            deliver(.failure(DavError.badURL), completion)
            return
        }
        send("PROPFIND", "meta.json", body: nil, contentType: nil, timeout: 25) { result in
            switch result {
            case .success(let (code, body)):
                if code == 207 || code == 200 || code == 404 {
                    completion(.success("可达：" + target.absoluteString))
                } else {
                    // F-030：非预期状态码一律报失败，UI 用实际状态码给出原因
                    completion(.failure(DavError.http(code, "探测失败：" + target.absoluteString)))
                }
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }
}
