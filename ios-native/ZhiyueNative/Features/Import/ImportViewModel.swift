import Foundation

/// 导入页的视图模型：输入的试卷名 / 粘贴文本、导入结果与全部导入动作。
@MainActor
@Observable
final class ImportViewModel {
    private let store: AppStore

    /// 试卷名称：留空则用文件 / 内容里的标题。
    var title = ""
    /// 粘贴的 JSON / CSV 原文。
    var text = ""
    /// 导入结果说明；nil = 不弹提示。
    var message: String?
    /// 正在解析 / 入库：期间按钮禁用；解析放在后台线程，大文件也不会卡住界面。
    var working = false

    init(store: AppStore) {
        self.store = store
    }

    // MARK: - 粘贴导入

    func runJSON() {
        guard !working else { return }
        let t = title.isEmpty ? "导入的试卷" : title
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            message = "先粘贴 JSON 内容"
            return
        }
        let body = text
        working = true
        Task { @MainActor in
            message = await store.importJSON(body, fallbackTitle: t)
            working = false
        }
    }

    func runCSV() {
        guard !working else { return }
        let t = title.isEmpty ? "CSV 导入的试卷" : title
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            message = "先粘贴 CSV 内容"
            return
        }
        let body = text
        working = true
        Task { @MainActor in
            message = await store.importCSV(body, title: t)
            working = false
        }
    }

    func clearText() {
        text = ""
    }

    // MARK: - 文件导入

    /// 读「文件」App 选中的文件：按扩展名决定走 CSV 还是 JSON。
    /// 读文件与解析都在后台线程；沙箱外文件要显式申请访问权，用完立刻归还。
    func handlePick(_ result: Result<[URL], Error>) {
        guard !working else { return }
        switch result {
        case .failure(let e):
            message = "打开文件失败：" + e.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            let isCSV = url.pathExtension.lowercased() == "csv"
            let t = title.isEmpty ? url.deletingPathExtension().lastPathComponent : title
            working = true
            Task { @MainActor in
                let loaded = await Task.detached(priority: .userInitiated) { () -> (String?, String?) in
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    guard let data = try? Data(contentsOf: url) else { return (nil, "读不到文件内容") }
                    guard let decoded = Importer.decodeText(data) else {
                        return (nil, "文件编码无法识别，请另存为 UTF-8 或 GB18030 再试")
                    }
                    return (decoded.text, nil)
                }.value
                if let err = loaded.1 {
                    message = err
                } else if let body = loaded.0 {
                    // 024：TXT 按内容自动识别 JSON / CSV，而不是一律走 JSON。
                    let ext = url.pathExtension.lowercased()
                    let looksJSON = body.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
                        || body.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[")
                    let useCSV = isCSV || (ext == "txt" && !looksJSON)
                    message = useCSV ? await store.importCSV(body, title: t)
                                     : await store.importJSON(body, fallbackTitle: t)
                }
                working = false
            }
        }
    }

    // MARK: - 示例

    func loadSamples() {
        guard !working else { return }
        let n = store.loadSampleBankIfNeeded()
        store.toast(n > 0 ? "已载入 " + String(n) + " 套示例试卷" : "示例题库已经在题库中，无需重复载入")
    }

    /// 导入成功才关弹窗：结果文案以「已导入」开头。
    func isSuccess(_ message: String) -> Bool {
        message.hasPrefix("已导入")
    }

    /// 更换文件后重置上一个文件遗留的标题 / 学科状态（181）。
    func resetForNewFile() {
        title = ""
    }
}
