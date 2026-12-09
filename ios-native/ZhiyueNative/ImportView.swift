import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ImportView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    @State private var message: String?
    @State private var showFilePicker = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GlassGroup(title: "试卷名称") {
                        GlassBlock(divider: false) {
                            TextField("留空则用文件里的标题", text: $title)
                                .glassField(10)
                        }
                    }

                    GlassGroup(title: "从「文件」App 选择") {
                        GlassBlock {
                            Button {
                                showFilePicker = true
                            } label: {
                                Label("选择 JSON 或 CSV 文件", systemImage: "folder")
                                    .font(.subheadline)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(store.pal.primary)
                        }
                        GlassBlock(divider: false) {
                            Text("支持网页版导出的题库 JSON（含 papers 数组）与 CSV 表格；编码用 UTF-8。")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }

                    GlassGroup(title: "粘贴文本导入") {
                        GlassBlock {
                            TextEditor(text: $text)
                                .frame(minHeight: 140)
                                .font(.system(.footnote, design: .monospaced))
                                .scrollContentBackground(.hidden)
                                .glassField(10)
                        }
                        GlassBlock(divider: false) {
                            HStack(spacing: 10) {
                                Button("按 JSON 导入") { runJSON() }
                                    .buttonStyle(GlassCTAStyle(prominent: true))
                                Button("按 CSV 导入") { runCSV() }
                                    .buttonStyle(GlassCTAStyle(prominent: false))
                                Spacer()
                                Button("清空") { text = "" }
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    GlassGroup(title: "示例") {
                        GlassBlock(divider: false) {
                            Button {
                                for p in SampleBank.papers() { store.addPaper(p) }
                                store.toast("已载入 2 套示例试卷")
                                dismiss()
                            } label: {
                                Label("载入内置示例题库", systemImage: "sparkles")
                                    .font(.subheadline)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .foregroundColor(store.pal.primary)
                        }
                    }
                }
                .padding(16)
            }
            .pageBG()
            .navigationTitle("导入题库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showFilePicker,
                          allowedContentTypes: [UTType.json, UTType.commaSeparatedText, UTType.plainText],
                          allowsMultipleSelection: false) { result in
                handlePick(result)
            }
            .alert("导入结果", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") {
                    let m = message ?? ""
                    message = nil
                    if m.hasPrefix("已导入") { dismiss() }
                }
            } message: {
                Text(message ?? "")
            }
        }
    }

    private func runJSON() {
        let t = title.isEmpty ? "导入的试卷" : title
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            message = "先粘贴 JSON 内容"
            return
        }
        message = store.importJSON(text, fallbackTitle: t)
    }

    private func runCSV() {
        let t = title.isEmpty ? "CSV 导入的试卷" : title
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            message = "先粘贴 CSV 内容"
            return
        }
        message = store.importCSV(text, title: t)
    }

    private func handlePick(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let e):
            message = "打开文件失败：" + e.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                message = "读不到文件内容"
                return
            }
            guard let body = String(data: data, encoding: .utf8) else {
                message = "文件不是 UTF-8 文本，请另存为 UTF-8 再试"
                return
            }
            let name = url.deletingPathExtension().lastPathComponent
            let t = title.isEmpty ? name : title
            if url.pathExtension.lowercased() == "csv" {
                message = store.importCSV(body, title: t)
            } else {
                message = store.importJSON(body, fallbackTitle: t)
            }
        }
    }
}
