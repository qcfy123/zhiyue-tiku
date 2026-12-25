import SwiftUI
import UniformTypeIdentifiers

struct ImportView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ImportPage(store: store)
    }
}

/// 真正的导入页。store 来自环境、只能在 body 里拿到，由这一层把 store 交给 ViewModel；
/// @State 只认首次的初始值，之后视图结构体重建也不会丢掉已粘贴的内容。
private struct ImportPage: View {
    @State private var vm: ImportViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pal) private var pal
    @State private var showFilePicker = false

    @MainActor
    init(store: AppStore) {
        _vm = State(initialValue: ImportViewModel(store: store))
    }

    var body: some View {
        @Bindable var vm = vm
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GlassGroup(title: "试卷名称") {
                        GlassBlock(divider: false) {
                            TextField("留空则用文件里的标题", text: $vm.title)
                                .glassField(10)
                        }
                    }

                    GlassGroup(title: "从「文件」App 选择") {
                        GlassActionRow(icon: "folder", title: "选择 JSON 或 CSV 文件") { showFilePicker = true }
                            .disabled(vm.working)
                        NavigationLink {
                            DocumentImportView()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "doc.badge.plus")
                                Text("导入 PDF / Word / Excel 文档").font(.subheadline)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
                            }
                            .foregroundColor(pal.primary)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                        GlassNote(text: "支持网页版导出的题库 JSON（含 papers 数组）与 CSV 表格；编码用 UTF-8。PDF/DOCX/XLSX 先解析成可校对草稿再导入。", divider: true)
                    }

                    GlassGroup(title: "粘贴文本导入") {
                        GlassBlock {
                            TextEditor(text: $vm.text)
                                .frame(minHeight: 140)
                                .font(.system(.footnote, design: .monospaced))
                                .scrollContentBackground(.hidden)
                                .glassField(10)
                                .disabled(vm.working)
                        }
                        GlassBlock(divider: false) {
                            HStack(spacing: 10) {
                                Button("按 JSON 导入") { vm.runJSON() }
                                    .buttonStyle(GlassCTAStyle(prominent: true))
                                    .disabled(vm.working)
                                Button("按 CSV 导入") { vm.runCSV() }
                                    .buttonStyle(GlassCTAStyle(prominent: false))
                                    .disabled(vm.working)
                                Spacer()
                                GlassSmallButton(title: "清空", disabled: vm.working) { vm.clearText() }
                            }
                        }
                    }

                    // 解析在后台线程：导入期间给个进度，别让人以为界面卡死了。
                    if vm.working {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在解析并导入…")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .glassCard(12)
                    }

                    GlassGroup(title: "示例") {
                        GlassActionRow(icon: "sparkles", title: "载入内置示例题库", divider: false) {
                            vm.loadSamples()
                            dismiss()
                        }
                        .disabled(vm.working)
                    }
                }
                .padding(16)
            }
            .pageBG()
            .navigationTitle("导入题库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    GlassIconButton(system: "xmark", inToolbar: true) { dismiss() }
                }
            }
            .fileImporter(isPresented: $showFilePicker,
                          allowedContentTypes: [UTType.json, UTType.commaSeparatedText, UTType.plainText],
                          allowsMultipleSelection: false) { result in
                vm.handlePick(result)
            }
            .alert("导入结果", isPresented: Binding(get: { vm.message != nil }, set: { if !$0 { vm.message = nil } })) {
                Button("好") {
                    let m = vm.message ?? ""
                    vm.message = nil
                    if vm.isSuccess(m) { dismiss() }
                }
            } message: {
                Text(vm.message ?? "")
            }
        }
    }
}
