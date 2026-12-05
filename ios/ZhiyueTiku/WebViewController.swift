import UIKit
import WebKit

final class WebViewController: UIViewController, WKScriptMessageHandler {
    private var webView: WKWebView!
    private var server: LocalServer?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.websiteDataStore = .default()

        // 页面脚本调用 window.__icloud.postMessage(obj)，这里转接到原生处理器
        let shim = """
        window.__icloud = { postMessage: function (o) { window.webkit.messageHandlers.icloud.postMessage(o); } };
        window.__nativeInfo = { platform: "ios-app", version: "1.1" };
        """
        let script = WKUserScript(source: shim, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        cfg.userContentController.addUserScript(script)
        cfg.userContentController.add(self, name: "icloud")

        webView = WKWebView(frame: .zero, configuration: cfg)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.allowsBackForwardNavigationGestures = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.bounces = false
        webView.isOpaque = false
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        loadPage()
    }

    private func loadPage() {
        guard let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "www"),
              let html = try? Data(contentsOf: url) else {
            showFatal("安装包里没有网页文件（www/index.html）。请重新打包。")
            return
        }

        // 首选：本地 http 源，存储行为与浏览器一致
        let srv = LocalServer(html: html)
        if srv.start() {
            server = srv
            if let u = URL(string: "http://127.0.0.1:\(srv.port)/index.html") {
                webView.load(URLRequest(url: u))
                return
            }
        }

        // 兜底：直接读本地文件（此模式下 localStorage 可能不可靠）
        server = nil
        let readRoot = url.deletingLastPathComponent()
        webView.loadFileURL(url, allowingReadAccessTo: readRoot)
    }

    private func showFatal(_ msg: String) {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = .secondaryLabel
        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.text = msg
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])
    }

    override var prefersStatusBarHidden: Bool { false }
    override var preferredStatusBarStyle: UIStatusBarStyle { .default }

    // MARK: - 桥接
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let jsID = body["id"] as? String,
              let op = body["op"] as? String else { return }
        let root = (body["root"] as? String) ?? "智阅题库"
        let relPath = (body["path"] as? String) ?? ""
        let text = (body["text"] as? String) ?? ""

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var ok = true
            var payload: Any = [:]
            do {
                switch op {
                case "mkdir":
                    try CloudStore.shared.mkdir(root: root, path: relPath)
                    payload = ["ok": true, "mode": CloudStore.shared.modeText]
                case "write":
                    try CloudStore.shared.write(root: root, path: relPath, text: text)
                    payload = ["ok": true, "bytes": text.utf8.count]
                case "read":
                    if let s = CloudStore.shared.read(root: root, path: relPath) {
                        payload = ["text": s]
                    } else {
                        ok = false
                        payload = "文件不存在：\(relPath)"
                    }
                case "list":
                    payload = CloudStore.shared.list(root: root, path: relPath)
                case "mode":
                    payload = ["mode": CloudStore.shared.modeText]
                default:
                    ok = false
                    payload = "未知操作：\(op)"
                }
            } catch {
                ok = false
                payload = error.localizedDescription
            }
            self.reply(id: jsID, ok: ok, data: payload)
        }
    }

    private func reply(id: String, ok: Bool, data: Any) {
        let json = WebViewController.jsonString(data) ?? "{}"
        let okLiteral = ok ? "true" : "false"
        let safeID = id.replacingOccurrences(of: "\\", with: "")
            .replacingOccurrences(of: "\"", with: "")
        let js = "window.__icloudResolve(\"\(safeID)\", \(okLiteral), \(json));"
        DispatchQueue.main.async { [weak self] in
            self?.webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    static func jsonString(_ value: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(value) else {
            if let s = value as? String {
                let escaped = s.replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                    .replacingOccurrences(of: "\n", with: "\\n")
                    .replacingOccurrences(of: "\r", with: "\\r")
                    .replacingOccurrences(of: "\t", with: "\\t")
                return "\"" + escaped + "\""
            }
            return nil
        }
        guard let d = try? JSONSerialization.data(withJSONObject: value, options: []),
              let s = String(data: d, encoding: .utf8) else { return nil }
        return s
    }
}
