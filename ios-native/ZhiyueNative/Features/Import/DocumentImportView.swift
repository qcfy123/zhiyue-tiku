import SwiftUI
import UniformTypeIdentifiers

/// 文档导入向导：选择 PDF / DOCX / XLSX → 解析 → 校对草稿 → 导入题库。
struct DocumentImportView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var showPicker = false
    @State private var fileName = ""
    @State private var fileData = Data()
    @State private var result = DocumentParseResult()
    @State private var drafts: [ImportQuestionDraft] = []
    @State private var title = ""
    @State private var subject = ""
    @State private var busy = false
    @State private var message = ""
    @State private var showDone = false
    @State private var sheetIndex = 0
    @State private var headerRow = 0
    @State private var mapping: [String: String] = [:]
    @State private var templateName = ""

    private let fieldList: [(String, String)] = [
        ("question", "题目"), ("type", "题型"), ("options", "选项（合并列）"),
        ("optionA", "选项 A"), ("optionB", "选项 B"), ("optionC", "选项 C"), ("optionD", "选项 D"),
        ("answer", "答案"), ("explanation", "解析"), ("tags", "标签/知识点"), ("score", "分值")
    ]

    private var docTypes: [UTType] {
        var t: [UTType] = [.pdf, .plainText]
        if let d = UTType(filenameExtension: "docx") { t.append(d) }
        if let x = UTType(filenameExtension: "xlsx") { t.append(x) }
        return t
    }

    private var headers: [String] {
        guard sheetIndex < result.sheets.count else { return [] }
        let rows = result.sheets[sheetIndex].rows
        guard rows.indices.contains(headerRow) else { return [] }
        return rows[headerRow].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private var currentSheetRowCount: Int {
        guard result.sheets.indices.contains(sheetIndex) else { return 1 }
        return max(1, result.sheets[sheetIndex].rows.count)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                pickGroup
                if result.format == "XLSX" && !result.sheets.isEmpty { mappingGroup }
                if !drafts.isEmpty { infoGroup }
                if busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在解析文档…").font(.footnote).foregroundColor(.secondary)
                    }
                    .padding(12)
                    .glassCard(12)
                }
                if !message.isEmpty { GlassNote(text: message, divider: false) }
                if !result.warnings.isEmpty {
                    GlassNote(text: result.warnings.prefix(6).joined(separator: "\n"), divider: false)
                }
                if !drafts.isEmpty {
                    GlassGroup(title: "题目预览与校对（" + String(drafts.count) + " 题）") {
                        ForEach(drafts.indices, id: \.self) { i in
                            draftCard(i)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("文档导入")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                GlassSmallButton(title: "导入题库", icon: "checkmark", prominent: true,
                                 disabled: drafts.isEmpty || busy) { applyImport() }
            }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: docTypes) { res in
            handlePick(res)
        }
        .alert("导入完成", isPresented: $showDone) {
            Button("完成") { dismiss() }
        } message: {
            Text(message)
        }
    }

    private var pickGroup: some View {
        GlassGroup(title: "选择文档") {
            GlassBlock(divider: true) {
                VStack(alignment: .leading, spacing: 8) {
                    GlassSmallButton(title: busy ? "解析中…" : "选择 PDF / DOCX / XLSX 文件", icon: "doc.badge.plus",
                                     prominent: true, disabled: busy) { showPicker = true }
                    if !fileName.isEmpty {
                        Text("已选：" + fileName).font(.caption).foregroundColor(.secondary).lineLimit(1)
                    }
                    Text("PDF 支持文字型提取与扫描页 OCR（iOS Vision）；DOCX/XLSX 在端内解析，不把整份文档上传第三方 AI。解析结果先进入草稿，确认后才写入题库。")
                        .font(.caption2).foregroundColor(.secondary)
                }
            }
        }
    }

    private var mappingGroup: some View {
        GlassGroup(title: "工作表与表头映射") {
            GlassBlock(divider: true) {
                VStack(alignment: .leading, spacing: 8) {
                    if result.sheets.count > 1 {
                        Picker("工作表", selection: Binding(get: { sheetIndex }, set: { v in
                            sheetIndex = v
                            headerRow = 0
                            let sheet: XlsxSheet? = result.sheets.indices.contains(v) ? result.sheets[v] : nil
                            mapping = XlsxParser.defaultMapping(headers: sheet?.rows.first ?? [])
                            reparseXlsx()
                        })) {
                            ForEach(result.sheets.indices, id: \.self) { i in
                                Text(result.sheets[i].name).tag(i)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    HStack {
                        Text("表头行：第 " + String(headerRow + 1) + " 行").font(.caption)
                        Spacer()
                        Stepper("", value: Binding(get: { headerRow }, set: { v in
                            let maxRow = max(0, currentSheetRowCount - 1)
                            headerRow = min(max(0, v), maxRow)
                            let rows = result.sheets.indices.contains(sheetIndex) ? result.sheets[sheetIndex].rows : []
                            mapping = XlsxParser.defaultMapping(headers: rows.indices.contains(headerRow) ? rows[headerRow] : [])
                            reparseXlsx()
                        }), in: 0...max(0, currentSheetRowCount - 1))
                            .labelsHidden()
                    }
                    ForEach(fieldList, id: \.0) { field in
                        HStack(spacing: 8) {
                            Text(field.1).font(.caption).frame(width: 110, alignment: .leading)
                            Menu {
                                Button("未映射") { setMapping(field.0, "") }
                                ForEach(headers.filter { !$0.isEmpty }, id: \.self) { h in
                                    Button(h) { setMapping(field.0, h) }
                                }
                            } label: {
                                Text(mapping[field.0] ?? "未映射")
                                    .font(.caption)
                                    .foregroundColor(mapping[field.0] == nil ? .secondary : .primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 5).padding(.horizontal, 8)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
                            }
                        }
                    }
                }
            }
            GlassBlock(divider: true) {
                HStack(spacing: 8) {
                    TextField("模板名称", text: $templateName).glassField(10)
                    GlassSmallButton(title: "保存模板", icon: "square.and.arrow.down", disabled: templateName.trimmingCharacters(in: .whitespaces).isEmpty) {
                        store.saveImportTemplate(name: templateName, mapping: mapping)
                        store.toast("已保存映射模板：" + templateName)
                    }
                }
            }
            if !store.importTemplates.isEmpty {
                GlassBlock(divider: false) {
                    Menu {
                        ForEach(Array(store.importTemplates.keys).sorted(), id: \.self) { name in
                            Button(name) {
                                if let m = store.importTemplates[name] {
                                    mapping = m
                                    reparseXlsx()
                                }
                            }
                        }
                    } label: {
                        Label("应用已保存的映射模板", systemImage: "doc.on.doc")
                            .font(.footnote)
                    }
                }
            }
        }
    }

    private var infoGroup: some View {
        GlassGroup(title: "试卷信息") {
            GlassBlock(divider: true) {
                TextField("试卷名称（默认用文件名）", text: $title).glassField(10)
            }
            GlassBlock(divider: false) {
                TextField("科目（可选）", text: $subject).glassField(10)
            }
        }
    }

    private func draftCard(_ i: Int) -> some View {
        let d = drafts[i]
        return GlassBlock(divider: i != drafts.count - 1) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("#" + String(i + 1)).font(.caption.weight(.semibold))
                    if let page = d.sourcePage {
                        GlassTag(text: "第 " + String(page) + " 页")
                    }
                    if !d.sourceSheet.isEmpty {
                        GlassTag(text: d.sourceSheet)
                    }
                    GlassTag(text: "置信度 " + String(format: "%.0f%%", d.confidence * 100),
                             tone: d.confidence >= 0.8 ? .ok : .warn)
                    Spacer()
                    Button(role: .destructive) {
                        drafts.remove(at: i)
                    } label: {
                        Image(systemName: "trash").font(.caption)
                    }
                    .buttonStyle(.plain)
                }
                TextField("题干", text: bind(i).question, axis: .vertical)
                    .font(.subheadline)
                    .glassField(10)
                HStack(spacing: 8) {
                    Menu {
                        ForEach(QType.allCases) { t in
                            Button(t.label) { drafts[i].type = t.rawValue }
                        }
                    } label: {
                        Text(QType.parse(d.type)?.label ?? "题型")
                            .font(.caption)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12)))
                    }
                    TextField("分值", text: Binding(get: { String(format: "%.0f", drafts[i].score) }, set: { drafts[i].score = Double($0) ?? 5 }))
                        .font(.caption)
                        .frame(width: 64)
                        .glassField(8)
                    TextField("标签（; 分隔）", text: Binding(get: { d.tags.joined(separator: "; ") }, set: { drafts[i].tags = QuestionTextParser.splitList($0) }))
                        .font(.caption)
                        .glassField(8)
                }
                if QType.parse(d.type) == .single || QType.parse(d.type) == .multi {
                    TextField("选项（用 ; 或换行分隔）", text: Binding(get: { d.options.joined(separator: "; ") }, set: { drafts[i].options = QuestionTextParser.splitList($0) }), axis: .vertical)
                        .font(.caption)
                        .glassField(10)
                }
                TextField("答案", text: bind(i).answer).font(.caption).glassField(10)
                TextField("解析（可选）", text: bind(i).explanation, axis: .vertical).font(.caption).glassField(10)
                if !d.warnings.isEmpty {
                    Text(d.warnings.joined(separator: "；")).font(.caption2).foregroundColor(.orange)
                }
            }
        }
    }

    private func bind(_ i: Int) -> Binding<ImportQuestionDraft> {
        Binding(get: { drafts.indices.contains(i) ? drafts[i] : ImportQuestionDraft(question: "") },
                set: { if drafts.indices.contains(i) { drafts[i] = $0 } })
    }

    private func setMapping(_ field: String, _ header: String) {
        if header.isEmpty { mapping.removeValue(forKey: field) } else { mapping[field] = header }
        reparseXlsx()
    }

    private func handlePick(_ res: Result<[URL], Error>) {
        switch res {
        case .failure(let e): message = "选择文件失败：" + e.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { message = "读取文件失败"; return }
            fileData = data
            fileName = url.lastPathComponent
            title = url.deletingPathExtension().lastPathComponent
            message = ""
            drafts = []
            result = DocumentParseResult()
            sheetIndex = 0
            headerRow = 0
            mapping = [:]
            busy = true
            Task { @MainActor in
                var r = await DocumentImporter.parse(data: data, fileName: fileName)
                if r.error == nil {
                    drafts = DocumentImporter.finalizeImages(r, store: store)
                    if let first = r.sheets.first { mapping = XlsxParser.defaultMapping(headers: first.rows.first ?? []) }
                }
                result = r
                if let e = r.error { message = e }
                busy = false
            }
        }
    }

    private func reparseXlsx() {
        guard result.format == "XLSX", !fileData.isEmpty else { return }
        if mapping.isEmpty, result.sheets.indices.contains(sheetIndex) {
            let rows = result.sheets[sheetIndex].rows
            if rows.indices.contains(headerRow) { mapping = XlsxParser.defaultMapping(headers: rows[headerRow]) }
        }
        let r = DocumentImporter.parseXLSX(data: fileData, fileName: fileName, sheetIndex: sheetIndex,
                                           headerRow: headerRow, mapping: mapping)
        result.sheets = r.sheets
        result.warnings = r.warnings
        result.error = r.error
        drafts = r.drafts
        if let e = r.error { message = e } else { message = "" }
    }

    private func applyImport() {
        let msgTitle = title.isEmpty ? (fileName as NSString).deletingPathExtension : title
        let out = DocumentImporter.apply(drafts: drafts, title: msgTitle, subject: subject, store: store)
        message = out.message
        if out.added > 0 {
            showDone = true
            store.toast("已导入 " + String(out.questions) + " 题")
        } else {
            store.toast("导入失败：请检查草稿")
        }
    }
}
