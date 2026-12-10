//
//  ImportViewController.swift
//  智阅题库 · 旧版（iOS 12）· 导入题库
//
//  试卷名称 + 「文件」App 选择 + 粘贴文本导入 + 内置示例题库。
//  文件选择用 UIDocumentPickerViewController(documentTypes:in:)（iOS 11 API）。
//

import UIKit

/// 导入题库。
final class ImportViewController: ZYViewController {
    private var stack: UIStackView!
    private var builtThemeId = ""
    private let titleField = UITextField()
    private let textView = UITextView()
    private lazy var titleHeight = titleField.heightAnchor.constraint(equalToConstant: 40)
    private lazy var pasteHeight = textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 140)

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "导入题库"
        stack = makeScrollStack(spacing: 16,
                                inset: UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16)).stack
        titleHeight.isActive = true
        pasteHeight.isActive = true
        applyTheme()
    }

    override func applyTheme() {
        guard stack != nil else { return }
        styleInputs()
        // 只有换主题才重建卡片：数据变了不重排，输入框不会被打断。
        if builtThemeId != pal.id {
            builtThemeId = pal.id
            rebuild()
        }
    }

    // MARK: - 界面

    private func styleInputs() {
        titleField.translatesAutoresizingMaskIntoConstraints = false
        titleField.placeholder = "留空则用文件里的标题"
        titleField.font = UIFont.systemFont(ofSize: 15)
        titleField.textColor = ZYTheme.text(pal)
        titleField.backgroundColor = pal.surface2
        titleField.layer.cornerRadius = 10
        titleField.borderStyle = .none
        titleField.autocapitalizationType = .none
        titleField.autocorrectionType = .no
        titleField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        titleField.leftViewMode = .always

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.font = ZYText.mono(13)
        textView.textColor = ZYTheme.text(pal)
        textView.backgroundColor = pal.surface2
        textView.layer.cornerRadius = 10
        textView.isScrollEnabled = false
        textView.autocapitalizationType = .none
        textView.autocorrectionType = .no
    }

    private func rebuild() {
        stack.arrangedSubviews.forEach {
            stack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        stack.addArrangedSubview(group("试卷名称", [titleField]))
        stack.addArrangedSubview(group("从「文件」App 选择", [
            actionRow(.doc, "选择 JSON 或 CSV 文件", #selector(pickFile)),
            note("支持网页版导出的题库 JSON（含 papers 数组）与 CSV 表格；编码用 UTF-8。")
        ]))
        stack.addArrangedSubview(group("粘贴文本导入", [textView, buttonRow()]))
        stack.addArrangedSubview(group("示例", [
            actionRow(.sparkle, "载入内置示例题库", #selector(loadSamples))
        ]))
    }

    /// 一组：标题 + 卡片。
    private func group(_ title: String, _ views: [UIView]) -> UIView {
        let head = ZYText.label(title, size: 13, weight: .semibold, color: ZYTheme.subText(pal))
        let card = ZYCard(pal: pal, radius: 14, inset: 14, spacing: 12)
        views.forEach { card.add($0) }
        let out = UIStackView(arrangedSubviews: [head, card])
        out.axis = .vertical
        out.spacing = 8
        return out
    }

    private func note(_ text: String) -> UIView {
        ZYText.label(text, size: 12, color: ZYTheme.subText(pal))
    }

    /// 可点的一行：图标 + 标题 + 箭头。
    private func actionRow(_ icon: ZYIcon, _ title: String, _ action: Selector) -> UIView {
        let iv = UIImageView(image: icon.image(size: 18, color: pal.primary, weight: 2))
        let label = ZYText.label(title, size: 15, color: ZYTheme.text(pal))
        let chev = UIImageView(image: ZYIcon.chevronRight.image(size: 12, color: ZYTheme.subText(pal), weight: 2))
        chev.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [iv, label, chev])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false

        let tap = UIButton(type: .custom)
        tap.translatesAutoresizingMaskIntoConstraints = false
        tap.addTarget(self, action: action, for: .touchUpInside)

        let wrap = UIView()
        wrap.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(row)
        wrap.addSubview(tap)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -8),
            row.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
            tap.topAnchor.constraint(equalTo: wrap.topAnchor),
            tap.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
            tap.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
            tap.trailingAnchor.constraint(equalTo: wrap.trailingAnchor)
        ])
        return wrap
    }

    private func buttonRow() -> UIView {
        let json = ZYButton("按 JSON 导入", style: .prominent, pal: pal, fontSize: 15)
        json.addTarget(self, action: #selector(runJSON), for: .touchUpInside)
        let csv = ZYButton("按 CSV 导入", style: .plain, pal: pal, fontSize: 15)
        csv.addTarget(self, action: #selector(runCSV), for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [json, csv])
        buttons.axis = .horizontal
        buttons.distribution = .fillEqually
        buttons.spacing = 10

        let clear = ZYSmallButton("清空", pal: pal)
        clear.addTarget(self, action: #selector(clearText), for: .touchUpInside)
        let clearRow = UIStackView(arrangedSubviews: [clear])
        clearRow.axis = .horizontal
        clearRow.alignment = .trailing

        let out = UIStackView(arrangedSubviews: [buttons, clearRow])
        out.axis = .vertical
        out.spacing = 10
        return out
    }

    // MARK: - 粘贴导入

    @objc private func runJSON() {
        let name = titleField.text ?? ""
        let t = name.isEmpty ? "导入的试卷" : name
        let raw = textView.text ?? ""
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showResult("先粘贴 JSON 内容")
            return
        }
        showResult(store.importJSON(raw, fallbackTitle: t))
    }

    @objc private func runCSV() {
        let name = titleField.text ?? ""
        let t = name.isEmpty ? "CSV 导入的试卷" : name
        let raw = textView.text ?? ""
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showResult("先粘贴 CSV 内容")
            return
        }
        showResult(store.importCSV(raw, title: t))
    }

    @objc private func clearText() {
        textView.text = ""
    }

    /// 导入成功才返回题库：结果文案以「已导入」开头。
    private func showResult(_ message: String) {
        alert("导入结果", message, actions: [
            UIAlertAction(title: "好", style: .default) { [weak self] _ in
                if message.hasPrefix("已导入") {
                    self?.navigationController?.popViewController(animated: true)
                }
            }
        ])
    }

    // MARK: - 文件导入

    @objc private func pickFile() {
        let picker = UIDocumentPickerViewController(
            documentTypes: ["public.json", "public.comma-separated-values", "public.plain-text"],
            in: .import)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        present(picker, animated: true, completion: nil)
    }

    /// 读「文件」App 选中的文件：按扩展名决定走 CSV 还是 JSON。
    private func handlePicked(_ url: URL) {
        guard let data = try? Data(contentsOf: url) else {
            showResult("读不到文件内容")
            return
        }
        guard let body = String(data: data, encoding: .utf8) else {
            showResult("文件不是 UTF-8 文本，请另存为 UTF-8 再试")
            return
        }
        let name = url.deletingPathExtension().lastPathComponent
        let typed = titleField.text ?? ""
        let t = typed.isEmpty ? name : typed
        if url.pathExtension.lowercased() == "csv" {
            showResult(store.importCSV(body, title: t))
        } else {
            showResult(store.importJSON(body, fallbackTitle: t))
        }
    }

    // MARK: - 示例

    @objc private func loadSamples() {
        let samples = SampleBank.papers()
        for p in samples { store.addPaper(p) }
        store.toast("已载入 " + String(samples.count) + " 套示例试卷")
        navigationController?.popViewController(animated: true)
    }
}

// MARK: - 文件选择

extension ImportViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        handlePicked(url)
    }
}
