import SwiftUI
import UniformTypeIdentifiers

private struct SavedImportDraft: Codable {
    var drafts: [ImportQuestionDraft]
    var title: String
    var subject: String
    var fileName: String
}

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
    /// 草稿是否被手工修改（重新解析前提示确认，162）。
    @State private var draftsDirty = false
    @State private var applying = false
    @State private var showReparseConfirm = false
    @State private var loadedDraft = false
    @State private var appliedOK = false
    @State private var parseTask: Task<Void, Never>?
    @State private var saveDraftTask: Task<Void, Never>?
    @State private var showDiscardConfirm = false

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

    /// 表头选项：用列序号作 key，重复表头也能区分（085）。
    private var headerItems: [(key: String, label: String)] {
        headers.enumerated().map { idx, h in
            let label = "列 " + columnLetter(idx) + " · " + (h.isEmpty ? "（空表头）" : h)
            return (XlsxParser.columnKey(idx, h), label)
        }
    }

    private func columnLetter(_ index: Int) -> String {
        var n = index + 1
        var out = ""
        while n > 0 {
            let r = (n - 1) % 26
            out = String(UnicodeScalar(65 + r)!) + out
            n = (n - 1) / 26
        }
        return out
    }

    private func headerLabel(_ spec: String) -> String {
        if let i = XlsxParser.resolveColumn(spec, headers: headers) {
            let h = headers[i]
            return "列 " + columnLetter(i) + " · " + (h.isEmpty ? "（空表头）" : h)
        }
        return spec
    }

    private var draftFileURL: URL { DataFile.directory.appendingPathComponent("import-draft.json") }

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
                        ForEach(Array(drafts.enumerated()), id: \.element.draftId) { pair in
                            draftCard(pair.element, index: pair.offset)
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
                GlassSmallButton(title: applying ? "正在导入…" : "导入题库", icon: "checkmark", prominent: true,
                                 disabled: drafts.isEmpty || busy || applying) { applyImport() }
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
        .confirmationDialog("重新解析会覆盖手工修改的草稿", isPresented: $showReparseConfirm, titleVisibility: .visible) {
            Button("重新解析并覆盖", role: .destructive) { reparseXlsx() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前草稿里有手工校对内容，重新解析 XLSX 会按新映射重建草稿。")
        }
        .confirmationDialog("丢弃未导入的草稿？", isPresented: $showDiscardConfirm, titleVisibility: .visible) {
            Button("丢弃草稿", role: .destructive) { discardDraft() }
            Button("取消", role: .cancel) {}
        }
        .onAppear { loadSavedDraftIfNeeded() }
        .onDisappear {
            parseTask?.cancel()
            if !appliedOK { saveDraftNow() }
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
                    if !drafts.isEmpty && !appliedOK {
                        GlassSmallButton(title: "丢弃当前草稿", icon: "trash", destructive: true) {
                            showDiscardConfirm = true
                        }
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
                            requestReparse()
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
                            requestReparse()
                        }), in: 0...max(0, currentSheetRowCount - 1))
                            .labelsHidden()
                    }
                    ForEach(fieldList, id: \.0) { field in
                        HStack(spacing: 8) {
                            Text(field.1).font(.caption).frame(width: 110, alignment: .leading)
                            Menu {
                                Button("未映射") { setMapping(field.0, "") }
                                ForEach(headerItems, id: \.key) { item in
                                    Button(item.label) { setMapping(field.0, item.key) }
                                }
                            } label: {
                                Text(mapping[field.0].map { headerLabel($0) } ?? "未映射")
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
                        let actual = store.saveImportTemplate(name: templateName, mapping: mapping)
                        store.toast("已保存映射模板：" + actual)
                        templateName = ""
                    }
                }
            }
            if !store.importTemplates.isEmpty {
                GlassBlock(divider: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("已保存的映射模板").font(.caption).foregroundColor(.secondary)
                        ForEach(Array(store.importTemplates.keys).sorted(), id: \.self) { name in
                            HStack(spacing: 8) {
                                Button {
                                    if let m = store.importTemplates[name] {
                                        mapping = m
                                        requestReparse()
                                    }
                                } label: {
                                    Label(name, systemImage: "doc.on.doc").font(.footnote)
                                }
                                .buttonStyle(.plain)
                                Spacer()
                                Button(role: .destructive) {
                                    store.deleteImportTemplate(name: name)
                                    store.toast("已删除模板：" + name)
                                } label: {
                                    Image(systemName: "trash").font(.caption)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("删除模板 " + name)
                            }
                        }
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

    private func draftCard(_ d: ImportQuestionDraft, index i: Int) -> some View {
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
                        removeDraft(d.draftId)
                    } label: {
                        Image(systemName: "trash").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除这条草稿")
                }
                TextField("题干", text: bind(d.draftId).question, axis: .vertical)
                    .font(.subheadline)
                    .glassField(10)
                HStack(spacing: 8) {
                    Menu {
                        ForEach(QType.allCases) { t in
                            Button(t.label) { setType(d.draftId, t) }
                        }
                    } label: {
                        Text(QType.parse(d.type)?.label ?? "题型")
                            .font(.caption)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12)))
                    }
                    TextField("分值", text: Binding(get: { formatScore(d.score) }, set: { setScore(d.draftId, $0) }))
                        .font(.caption)
                        .frame(width: 64)
                        .glassField(8)
                    TextField("标签（; 分隔）", text: Binding(get: { currentDraft(d.draftId)?.tags.joined(separator: "; ") ?? "" },
                                                             set: { setTags(d.draftId, $0) }))
                        .font(.caption)
                        .glassField(8)
                }
                if QType.parse(d.type) == .single || QType.parse(d.type) == .multi {
                    TextField("选项（用 ; 或换行分隔）", text: Binding(get: { currentDraft(d.draftId)?.options.joined(separator: "; ") ?? "" },
                                                                     set: { setOptions(d.draftId, $0) }), axis: .vertical)
                        .font(.caption)
                        .glassField(10)
                }
                TextField("答案", text: bind(d.draftId).answer).font(.caption).glassField(10)
                TextField("解析（可选）", text: bind(d.draftId).explanation, axis: .vertical).font(.caption).glassField(10)
                if !d.warnings.isEmpty {
                    Text(d.warnings.joined(separator: "；")).font(.caption2).foregroundColor(.orange)
                }
            }
        }
    }

    private func currentDraft(_ id: String) -> ImportQuestionDraft? {
        drafts.first { $0.draftId == id }
    }

    private func bind(_ id: String) -> Binding<ImportQuestionDraft> {
        Binding(get: { self.currentDraft(id) ?? ImportQuestionDraft(question: "") },
                set: { newValue in
                    guard let i = drafts.firstIndex(where: { $0.draftId == id }) else { return }
                    drafts[i] = newValue
                    draftsDirty = true
                    scheduleSaveDraft()
                })
    }

    private func updateDraft(_ id: String, _ body: (inout ImportQuestionDraft) -> Void) {
        guard let i = drafts.firstIndex(where: { $0.draftId == id }) else { return }
        body(&drafts[i])
        draftsDirty = true
        scheduleSaveDraft()
    }

    private func removeDraft(_ id: String) {
        drafts.removeAll { $0.draftId == id }
        draftsDirty = true
        scheduleSaveDraft()
    }

    private func setType(_ id: String, _ t: QType) {
        updateDraft(id) { d in
            d.type = t.rawValue
            // 切换成非选择题时清空旧选项，避免残留（182）。
            if t != .single && t != .multi { d.options = [] }
        }
    }

    private func formatScore(_ score: Double) -> String {
        if score == score.rounded() { return String(format: "%.0f", score) }
        return String(format: "%g", score)
    }

    private func setScore(_ id: String, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard let v = Double(t), v.isFinite, v > 0, v <= 100_000 else { return }
        updateDraft(id) { $0.score = v }
    }

    private func setTags(_ id: String, _ text: String) {
        updateDraft(id) { $0.tags = QuestionTextParser.splitList(text) }
    }

    private func setOptions(_ id: String, _ text: String) {
        updateDraft(id) { $0.options = QuestionTextParser.splitList(text) }
    }

    private func setMapping(_ field: String, _ header: String) {
        if header.isEmpty { mapping.removeValue(forKey: field) } else { mapping[field] = header }
        requestReparse()
    }

    private func requestReparse() {
        if draftsDirty && !drafts.isEmpty {
            showReparseConfirm = true
        } else {
            reparseXlsx()
        }
    }

    private func handlePick(_ res: Result<URL, Error>) {
        guard !busy, !applying else { return }
        switch res {
        case .failure(let e): message = "选择文件失败：" + e.localizedDescription
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { message = "读取文件失败"; return }
            parseTask?.cancel()
            fileData = data
            fileName = url.lastPathComponent
            title = url.deletingPathExtension().lastPathComponent
            subject = ""
            message = ""
            drafts = []
            draftsDirty = false
            appliedOK = false
            result = DocumentParseResult()
            sheetIndex = 0
            headerRow = 0
            mapping = [:]
            busy = true
            let fname = fileName
            parseTask = Task { @MainActor in
                var r = await DocumentImporter.parse(data: data, fileName: fname)
                guard !Task.isCancelled else { return }
                if r.error == nil {
                    drafts = DocumentImporter.finalizeImages(r, store: store)
                    if let first = r.sheets.first { mapping = XlsxParser.defaultMapping(headers: first.rows.first ?? []) }
                }
                result = r
                if let e = r.error { message = e }
                draftsDirty = false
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
        parseTask?.cancel()
        busy = true
        let data = fileData
        let fname = fileName
        let si = sheetIndex
        let hr = headerRow
        let map = mapping
        parseTask = Task { @MainActor in
            let r = await DocumentImporter.parseXLSXAsync(data: data, fileName: fname, sheetIndex: si,
                                                          headerRow: hr, mapping: map)
            guard !Task.isCancelled else { return }
            result.sheets = r.sheets
            result.warnings = r.warnings
            result.error = r.error
            drafts = r.drafts
            draftsDirty = false
            if let e = r.error { message = e } else { message = "" }
            busy = false
        }
    }

    private func applyImport() {
        guard !applying, !busy, !drafts.isEmpty else { return }
        let msgTitle = title.isEmpty ? (fileName as NSString).deletingPathExtension : title
        let snap = drafts
        let subj = subject
        applying = true
        busy = true
        Task { @MainActor in
            let out = await DocumentImporter.applyAsync(drafts: snap, title: msgTitle, subject: subj, store: store)
            applying = false
            busy = false
            message = out.message
            if out.added > 0 {
                appliedOK = true
                try? FileManager.default.removeItem(at: draftFileURL)
                showDone = true
                store.toast("已导入 " + String(out.questions) + " 题")
            } else {
                store.toast("导入失败：请检查草稿")
            }
        }
    }

    // MARK: - 草稿持久化（208）

    private func scheduleSaveDraft() {
        saveDraftTask?.cancel()
        saveDraftTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            saveDraftNow()
        }
    }

    private func saveDraftNow() {
        guard !appliedOK, !drafts.isEmpty else { return }
        let saved = SavedImportDraft(drafts: drafts, title: title, subject: subject, fileName: fileName)
        guard let d = try? JSONEncoder().encode(saved) else { return }
        try? d.write(to: draftFileURL, options: .atomic)
    }

    private func loadSavedDraftIfNeeded() {
        guard !loadedDraft else { return }
        loadedDraft = true
        guard drafts.isEmpty,
              let d = try? Data(contentsOf: draftFileURL),
              let saved = try? JSONDecoder().decode(SavedImportDraft.self, from: d),
              !saved.drafts.isEmpty else { return }
        drafts = saved.drafts
        title = saved.title
        subject = saved.subject
        fileName = saved.fileName
        draftsDirty = true
        message = "已恢复上次未导入的草稿（" + String(saved.drafts.count) + " 题）"
    }

    private func discardDraft() {
        parseTask?.cancel()
        drafts = []
        draftsDirty = false
        title = ""
        subject = ""
        fileName = ""
        result = DocumentParseResult()
        message = ""
        try? FileManager.default.removeItem(at: draftFileURL)
    }
}
