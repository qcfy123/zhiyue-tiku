import Darwin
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

/// 网络安全底线：默认只走 HTTPS；http 明文仅放行明确的局域网地址
/// （RFC1918 私有 IPv4、回环、链路本地、IPv6 ULA / 回环 / 链路本地、localhost、*.local、无点主机名）。
/// AI 接口与 WebDAV 共用，避免 API Key / Basic 密码经公网明文传输。
enum NetSafety {
    /// 是否局域网主机。不能只看「长得像 IP」：公网 IPv4 / 全球单播 IPv6 一律不算局域网。
    static func isLocalHost(_ host: String) -> Bool {
        var h = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("[") && h.hasSuffix("]") { h = String(h.dropFirst().dropLast()) }
        // IPv6 区域 id（fe80::1%en0）不参与地址段判断
        if let pct = h.firstIndex(of: "%") { h = String(h[..<pct]) }
        while h.hasSuffix(".") { h.removeLast() }
        guard !h.isEmpty else { return false }
        if h == "localhost" || h.hasSuffix(".local") { return true }
        // 无点无冒号的内网主机名（如群晖的 nas）仍按局域网处理
        if !h.contains(".") && !h.contains(":") { return true }
        if isIPv4Literal(h) { return isLocalIPv4(h) }
        if h.contains(":") { return isLocalIPv6(h) }
        return false
    }

    /// 四段纯数字（是否合法由 inet_pton 再判）：999.1.1.1 这类非法串不算局域网。
    private static func isIPv4Literal(_ h: String) -> Bool {
        let parts = h.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { p in
            !p.isEmpty && p.count <= 3 && p.allSatisfy { $0.isASCII && $0.isNumber }
        }
    }

    /// 仅 RFC1918 私有段、回环 127/8、链路本地 169.254/16 算局域网。
    private static func isLocalIPv4(_ host: String) -> Bool {
        var addr = in_addr()
        guard inet_pton(AF_INET, host, &addr) == 1 else { return false }
        let b = withUnsafeBytes(of: &addr) { Array($0) }
        guard b.count == 4 else { return false }
        switch b[0] {
        case 10: return true                                   // 10.0.0.0/8
        case 127: return true                                  // 127.0.0.0/8 回环
        case 169: return b[1] == 254                           // 169.254.0.0/16 链路本地
        case 172: return (16...31).contains(b[1])              // 172.16.0.0/12
        case 192: return b[1] == 168                           // 192.168.0.0/16
        default: return false
        }
    }

    /// 仅 IPv6 ULA（fc00::/7）、回环（::1）、链路本地（fe80::/10）与映射到局域网的 IPv4 算局域网。
    private static func isLocalIPv6(_ host: String) -> Bool {
        var addr = in6_addr()
        guard inet_pton(AF_INET6, host, &addr) == 1 else { return false }
        let b = withUnsafeBytes(of: &addr) { Array($0) }
        guard b.count == 16 else { return false }
        // ::1 回环
        if b[0...14].allSatisfy({ $0 == 0 }) && b[15] == 1 { return true }
        // ::ffff:a.b.c.d：按内嵌的 IPv4 地址段判断
        if b[0...9].allSatisfy({ $0 == 0 }), b[10] == 0xff, b[11] == 0xff {
            return isLocalIPv4("\(b[12]).\(b[13]).\(b[14]).\(b[15])")
        }
        // fc00::/7 唯一本地地址（ULA）
        if (b[0] & 0xfe) == 0xfc { return true }
        // fe80::/10 链路本地
        if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return true }
        return false
    }

    /// http 且非局域网 → 返回阻止原因；其余（https / 局域网 http）放行。
    static func plaintextBlockReason(_ url: URL, label: String = "服务器地址") -> String? {
        guard url.scheme?.lowercased() == "http", let host = url.host, !isLocalHost(host) else { return nil }
        return label + "是公网 http 明文地址，账号密码会不加密传输，已阻止请求。请改用 https；局域网 IP 或 .local 地址可继续用 http。"
    }

    /// 设置页实时警示：局域网 http 提示风险，公网 http 提示会被阻止。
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

    /// 路径段安全校验：拒绝 .、..、反斜杠、百分号（防编码后的分隔符）与控制字符。
    /// 不能只靠 URL 编码——服务端解码后 ".." 照样穿越目录，必须在拼接前拒绝。
    static func safeSegment(_ s: String) -> Bool {
        if s.isEmpty || s == "." || s == ".." { return false }
        if s.contains("\\") || s.contains("%") { return false }
        return !s.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    /// 目标服务器地址（不含代理包装），供明文检查用。
    private func directURL(path: String) -> URL? {
        // 根地址尾部斜杠全部去掉，后面统一用 "/" 拼段，避免出现 "//"。
        var host = base
        while host.hasSuffix("/") { host.removeLast() }
        guard !host.isEmpty else { return nil }

        // root 在前、调用方给的路径在后；空段丢掉，"a//b" 与 "a/b" 落到同一个地址。
        // 任何一段不安全（.. / \ / % 等）整体拒绝，宁可同步失败也不越出根目录。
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

    /// 发一个请求，返回（状态码，响应体）。
    private func send(_ method: String, _ path: String, body: Data?,
                      contentType: String?, timeout: TimeInterval) async throws -> (Int, Data) {
        guard let target = url(path: path) else { throw DavError.badURL }
        // 明文阻止：目标地址与代理地址都要查——Basic 认证头会原样发给代理。
        if let direct = directURL(path: path), let why = NetSafety.plaintextBlockReason(direct) {
            throw DavError.network(why)
        }
        if let why = NetSafety.plaintextBlockReason(target, label: proxy.isEmpty ? "服务器地址" : "代理地址") {
            throw DavError.network(why)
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

    /// 建目录（RFC 4918）：201 新建成功；405 = 该地址已有资源，须 PROPFIND 确认确实是目录；
    /// 409 = 上级目录不存在，必须立刻报错——假装成功会把真正的失败拖到后面 PUT 才暴露。
    func mkcol(_ path: String) async throws {
        let (code, body) = try await send("MKCOL", path, body: nil, contentType: nil, timeout: 25)
        switch code {
        case 200, 201, 204, 301:
            return
        case 405:
            let (pcode, pbody) = try await send("PROPFIND", path, body: nil, contentType: nil, timeout: 25)
            let xml = String(data: pbody, encoding: .utf8)?.lowercased() ?? ""
            if pcode == 207 && xml.contains("collection") { return }
            throw DavError.http(code, path + "（该地址已存在且不是目录，请更换根目录名）")
        case 409:
            throw DavError.http(code, path + "（上级目录不存在，请检查服务器地址与根目录设置）")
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
    /// 非 UTF-8 响应明确报错，不再和「文件不存在」混为一谈（A31）。
    func get(_ path: String) async throws -> String? {
        let (code, body) = try await send("GET", path, body: nil, contentType: nil, timeout: 60)
        if code == 404 { return nil }
        guard (200..<300).contains(code) else {
            throw DavError.http(code, WebDAVClient.text(body))
        }
        if body.isEmpty { return "" }
        guard let s = String(data: body, encoding: .utf8) else {
            throw DavError.network("云端文件不是 UTF-8 文本：" + path)
        }
        return s
    }

    /// 上传二进制资源（图片 / 附件）。
    @discardableResult
    func putData(_ path: String, _ data: Data, contentType: String = "application/octet-stream") async throws -> Int {
        let (code, body) = try await send("PUT", path, body: data, contentType: contentType, timeout: 120)
        guard (200..<300).contains(code) else {
            throw DavError.http(code, WebDAVClient.text(body))
        }
        return code
    }

    /// 下载二进制资源；404 返回 nil。
    func getData(_ path: String) async throws -> Data? {
        let (code, body) = try await send("GET", path, body: nil, contentType: nil, timeout: 120)
        if code == 404 { return nil }
        guard (200..<300).contains(code) else {
            throw DavError.http(code, WebDAVClient.text(body))
        }
        return body
    }

    /// 逐层建目录：root（可能多级）、papers、wrong、wrong/by-type、records、chats、attempts、study。
    /// 必须自上而下逐级创建并验证：父目录不存在时 MKCOL 子目录会被服务端 409 拒绝。
    func ensureDirs() async throws {
        // root 可能是 "a/b" 这样的多级路径：用空 root 的副本从第一级开始建。
        var up = self
        up.root = ""
        var prefix = ""
        for seg in root.split(separator: "/") where !seg.isEmpty {
            prefix += (prefix.isEmpty ? "" : "/") + seg
            try await up.mkcol(prefix)
        }
        for dir in ["papers", "wrong", "wrong/by-type", "records", "chats", "attempts", "study",
                    "assets", "assets/questions", "assets/answers", "assets/attachments", "assets/thumbnails"] {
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
        let (code, body) = try await send("PROPFIND", "meta.json", body: nil, contentType: nil, timeout: 25)
        if code == 207 || code == 200 || code == 404 { return "可达：" + target.absoluteString }
        // 非预期状态码必须作为失败抛出，不能再显示“连接成功”（A30）。
        throw DavError.http(code, WebDAVClient.text(body))
    }
}
