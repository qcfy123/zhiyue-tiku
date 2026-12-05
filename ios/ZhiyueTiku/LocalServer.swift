import Foundation
import Network

/// 在 127.0.0.1 上起一个只读的本地 HTTP 服务，把包内的 www/index.html 用真正的 http 源提供出来。
/// 为什么不用 file://：WKWebView 里 file:// 是不透明源，localStorage 可能抛 SecurityError 或被系统清理，
/// 而题库、记录、错题全都存在 localStorage；换成 http://127.0.0.1 后存储与剪贴板都是正常行为。
final class LocalServer {
    static let fixedPort: UInt16 = 47100

    private var listener: NWListener?
    private let html: Data
    private let lock = NSLock()
    private(set) var port: UInt16 = 0

    init(html: Data) {
        self.html = html
    }

    /// 启动服务；成功返回 true。端口固定，保证每次启动都是同一个源（换了端口 localStorage 就换了）。
    func start() -> Bool {
        for attempt in 0..<3 {
            if startOnce() { return true }
            if attempt < 2 { Thread.sleep(forTimeInterval: 0.3) }
        }
        return false
    }

    private func startOnce() -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: LocalServer.fixedPort) else { return false }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredInterfaceType = .loopback

        let l: NWListener
        do {
            l = try NWListener(using: params, on: nwPort)
        } catch {
            return false
        }

        let ready = DispatchSemaphore(value: 0)
        var ok = false

        l.stateUpdateHandler = { state in
            switch state {
            case .ready:
                ok = true
                ready.signal()
            case .failed, .cancelled:
                ready.signal()
            default:
                break
            }
        }
        l.newConnectionHandler = { [weak self] conn in
            self?.handle(conn)
        }
        l.start(queue: DispatchQueue.global(qos: .userInitiated))

        _ = ready.wait(timeout: .now() + 3)
        if ok {
            listener = l
            port = l.port?.rawValue ?? LocalServer.fixedPort
            return true
        }
        l.cancel()
        return false
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: DispatchQueue.global(qos: .userInitiated))
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self = self else { conn.cancel(); return }
            var path = "/"
            if let data = data, let head = String(data: data, encoding: .utf8) {
                let firstLine = head.components(separatedBy: "\r\n").first ?? ""
                let parts = firstLine.components(separatedBy: " ")
                if parts.count >= 2 { path = parts[1] }
            }

            var status = "200 OK"
            var mime = "text/html; charset=utf-8"
            var body = Data()

            let clean = path.components(separatedBy: "?").first ?? path
            if clean == "/" || clean == "/index.html" {
                body = self.html
            } else if clean == "/favicon.ico" {
                status = "204 No Content"
                mime = "text/plain; charset=utf-8"
            } else {
                status = "404 Not Found"
                mime = "text/plain; charset=utf-8"
                body = Data("404".utf8)
            }

            var header = "HTTP/1.1 \(status)\r\n"
            header += "Content-Type: \(mime)\r\n"
            header += "Content-Length: \(body.count)\r\n"
            header += "Cache-Control: no-store\r\n"
            header += "Connection: close\r\n\r\n"

            var out = Data(header.utf8)
            out.append(body)
            conn.send(content: out, completion: .contentProcessed { _ in
                conn.cancel()
            })
        }
    }
}
