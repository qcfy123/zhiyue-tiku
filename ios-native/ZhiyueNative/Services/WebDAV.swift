import Foundation

/// 同步失败的四类原因，按「用户能不能自己修好」分开：
/// 地址写错、凭据不对、服务器明确拒绝（带状态码和响应片段）、根本没连上。
enum DavError: LocalizedError {
    case badURL
    case auth
    case http(Int, String)
    case network(String)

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
        }
    }
}

/// WebDAV 客户端：把同步配置翻译成 HTTP 请求，自身不存任何状态。
///
/// 密码由调用方从 SecretStore 取出后传进来——这里不碰钥匙串，
/// 免得同一份凭据出现两处读写、也免得客户端意外把密码带进备份。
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

    func url(path: String) -> URL? {
        // 根地址尾部斜杠全部去掉，后面统一用 "/" 拼段，避免出现 "//"。
        var host = base
        while host.hasSuffix("/") { host.removeLast() }
        guard !host.isEmpty else { return nil }

        // root 在前、调用方给的路径在后；空段丢掉，"a//b" 与 "a/b" 落到同一个地址。
        var target = host
        for seg in (root.split(separator: "/") + path.split(separator: "/")) where !seg.isEmpty {
            target += "/" + WebDAVClient.enc(String(seg))
        }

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

    /// 发一个请求，返回（状态码，响应体）。
    private func send(_ method: String, _ path: String, body: Data?,
                      contentType: String?, timeout: TimeInterval) async throws -> (Int, Data) {
        guard let target = url(path: path) else { throw DavError.badURL }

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

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            // 只包传输层的失败。后面自己抛的 DavError 不经过这里，
            // 否则 401 会被误报成「连接失败」，用户就不知道该去改密码。
            throw DavError.network("连接失败：" + error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw DavError.network("没有拿到 HTTP 响应")
        }
        // 401 未认证、403 被拒：都归到凭据问题，提示语才指向正确的修法。
        if http.statusCode == 401 || http.statusCode == 403 { throw DavError.auth }
        return (http.statusCode, data)
    }

    /// 建目录。201 = 新建成功；405 / 301 = 目录已存在；200 / 204 / 409 也都放过——
    /// 各家服务端对「已存在」和「父目录还没建」的返回码并不统一，一律当成功处理。
    func mkcol(_ path: String) async throws {
        let (code, body) = try await send("MKCOL", path, body: nil, contentType: nil, timeout: 25)
        switch code {
        case 200, 201, 204, 301, 405, 409:
            return
        default:
            throw DavError.http(code, WebDAVClient.text(body))
        }
    }

    @discardableResult
    func put(_ path: String, _ text: String) async throws -> Int {
        let (code, body) = try await send("PUT", path, body: Data(text.utf8),
                                          contentType: "application/json; charset=utf-8", timeout: 60)
        guard (200..<300).contains(code) else {
            throw DavError.http(code, WebDAVClient.text(body))
        }
        return code
    }

    /// 读一个文件。404 返回 nil 而不是抛错：首次同步时远端本来就没有这些文件。
    func get(_ path: String) async throws -> String? {
        let (code, body) = try await send("GET", path, body: nil, contentType: nil, timeout: 60)
        if code == 404 { return nil }
        guard (200..<300).contains(code) else {
            throw DavError.http(code, WebDAVClient.text(body))
        }
        return String(data: body, encoding: .utf8)
    }

    /// 逐层建目录：root、root/papers、root/wrong、root/wrong/by-type、root/records。
    /// 必须自上而下：父目录不存在时 MKCOL 子目录会被服务端拒绝。
    func ensureDirs() async throws {
        for dir in ["", "papers", "wrong", "wrong/by-type", "records"] {
            try await mkcol(dir)
        }
    }

    /// 报错里附带的响应片段：只取前 300 字节，够看懂服务端说了什么，
    /// 又不会把整页 HTML 塞进提示框。
    static func text(_ data: Data) -> String {
        String(data: Data(data.prefix(300)), encoding: .utf8) ?? ""
    }

    /// 连通性自检：对 meta.json 发一次 PROPFIND。
    /// 207 是标准多状态响应，200 也算通；404 说明目录可达、只是还没有数据，同样算通。
    func probe() async throws -> String {
        guard let target = url(path: "meta.json") else { throw DavError.badURL }
        let (code, _) = try await send("PROPFIND", "meta.json", body: nil, contentType: nil, timeout: 25)
        if code == 207 || code == 200 || code == 404 { return "可达：" + target.absoluteString }
        return "响应 " + String(code) + "：" + target.absoluteString
    }
}
