import Foundation

struct PendingDraftImage: Sendable {
    var draftIndex: Int
    var data: Data
    var mimeType: String
    var name: String
}

struct DocumentParseResult: Sendable {
    var format: String = ""
    var drafts: [ImportQuestionDraft] = []
    var warnings: [String] = []
    var pendingImages: [PendingDraftImage] = []
    var sheets: [XlsxSheet] = []
    var error: String? = nil
}

/// PDF / DOCX / XLSX 统一导入流水线：解析 → 草稿 → 用户校对 → 复用现有题库写入。
enum DocumentImporter {

    static func format(fileName: String) -> String {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "pdf": return "pdf"
        case "docx": return "docx"
        case "xlsx": return "xlsx"
        default: return ""
        }
    }

    @MainActor
    static func parse(data: Data, fileName: String) async -> DocumentParseResult {
        let fmt = format(fileName: fileName)
        if fmt == "pdf" { return await parsePDF(data: data, fileName: fileName) }
        if fmt == "docx" {
            return await Task.detached(priority: .userInitiated) {
                parseDOCX(data: data, fileName: fileName)
            }.value
        }
        if fmt == "xlsx" {
            return await Task.detached(priority: .userInitiated) {
                parseXLSXDefault(data: data, fileName: fileName)
            }.value
        }
        return DocumentParseResult(format: fmt, error: "仅支持 .pdf / .docx / .xlsx 文档（JSON / CSV 请走普通导入）")
    }

    @MainActor
    private static func parsePDF(data: Data, fileName: String) async -> DocumentParseResult {
        let (pages, err) = await PDFTextParser.parse(data: data)
        if let err {
            var r = DocumentParseResult(format: "PDF")
            r.error = err
            return r
        }
        var out = DocumentParseResult(format: "PDF")
        var ocrPages = 0
        var emptyPages = 0
        // 跨页题目延续（A57）：把所有页文本拼成一份连续文本统一解析，再按行号回填每页页码。
        var pageLineRanges: [(page: Int, start: Int, end: Int)] = []
        var lineCursor = 1
        for p in pages {
            let lineCount = max(1, p.text.components(separatedBy: "\n").count)
            pageLineRanges.append((p.pageIndex, lineCursor, lineCursor + lineCount - 1))
            lineCursor += lineCount
        }
        let combined = pages.map(\.text).joined(separator: "\n")
        var drafts = QuestionTextParser.parse(combined, sourceFileId: fileName)
        for i in drafts.indices {
            let sp = drafts[i].sourceParagraph ?? 0
            if let hit = pageLineRanges.first(where: { sp >= $0.start && sp <= $0.end }) {
                drafts[i].sourcePage = hit.page
            }
        }
        out.drafts = drafts
        for p in pages {
            if p.usedOCR { ocrPages += 1 }
            if drafts.isEmpty && !p.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { emptyPages += 1 }
            guard let img = p.imageData, !img.isEmpty else { continue }
            // 本页所有题目都带上页面快照（A56）：同一张图由资源层按 SHA 去重复用，
            // 不会为同页多题生成多份文件。本页无题目时绑定到最近的一道题。
            let pageRange = pageLineRanges.first { $0.page == p.pageIndex }
            let startLine = pageRange?.start ?? 0
            let endLine = pageRange?.end ?? 0
            var targets = drafts.indices.filter { i in
                let sp = drafts[i].sourceParagraph ?? 0
                return sp >= startLine && sp <= endLine
            }
            if targets.isEmpty {
                if let idx = drafts.firstIndex(where: { ($0.sourceParagraph ?? 0) >= startLine })
                    ?? drafts.lastIndex(where: { ($0.sourceParagraph ?? 0) <= endLine }) {
                    targets = [idx]
                }
            }
            for idx in targets where drafts.indices.contains(idx) {
                out.pendingImages.append(PendingDraftImage(draftIndex: idx, data: img,
                                                           mimeType: "image/jpeg",
                                                           name: "page-" + String(p.pageIndex) + ".jpg"))
            }
        }
        if ocrPages > 0 { out.warnings.append("有 " + String(ocrPages) + " 页为扫描页，已用 OCR 识别，请重点校对") }
        if emptyPages > 0 { out.warnings.append("有 " + String(emptyPages) + " 页未识别到题目，可检查原文") }
        if out.drafts.isEmpty {
            out.error = "没有从 PDF 中识别出题目。扫描件可尝试 iOS 端 Vision OCR，或使用「粘贴文本导入」手动整理"
        }
        return out
    }

    private static func parseDOCX(data: Data, fileName: String) -> DocumentParseResult {
        let parsed = DocxParser.parse(data: data)
        if let err = parsed.error {
            var r = DocumentParseResult(format: "DOCX")
            r.error = err
            return r
        }
        let text = parsed.paragraphs.joined(separator: "\n")
        // 段落下标从 1 开始对齐 DocxParser 的 0-based paragraphIndex + 1
        var drafts = QuestionTextParser.parse(text, sourceFileId: fileName, sourceParagraphBase: 0)
        var out = DocumentParseResult(format: "DOCX", drafts: drafts)
        for img in parsed.images {
            let pLine = img.paragraphIndex + 1
            var target = 0
            var found = false
            for (i, d) in drafts.enumerated() {
                if let sp = d.sourceParagraph, sp <= pLine { target = i; found = true }
            }
            if !found && drafts.isEmpty { continue }
            if !found { target = 0 }
            out.pendingImages.append(PendingDraftImage(draftIndex: target, data: img.data,
                                                       mimeType: img.mimeType, name: img.name))
        }
        if !parsed.images.isEmpty {
            let unsupported = parsed.images.filter { $0.mimeType == "application/octet-stream" }.count
            if unsupported > 0 {
                out.warnings.append("有 " + String(unsupported) + " 张矢量图（SVG/EMF/WMF）无法直接渲染，已保留资源但可能无法显示")
            }
            out.warnings.append("已提取 " + String(parsed.images.count) + " 张文档图片，关联到相邻题目，请在预览中确认")
        }
        if out.drafts.isEmpty {
            out.error = "没有从 DOCX 中识别出题目：请确认题目带有明确的题号（如 1. / 一、）与选项，或改用粘贴导入"
        }
        return out
    }

    private static func parseXLSXDefault(data: Data, fileName: String) -> DocumentParseResult {
        let parsed = XlsxParser.parse(data: data)
        if let err = parsed.error {
            var r = DocumentParseResult(format: "XLSX")
            r.error = err
            return r
        }
        var out = DocumentParseResult(format: "XLSX", sheets: parsed.sheets)
        let first = parsed.sheets.first
        if let sheet = first {
            let mapping = XlsxParser.defaultMapping(headers: sheet.rows.first ?? [])
            let (drafts, warns) = XlsxParser.drafts(from: sheet, headerRow: 0, mapping: mapping, sourceFileId: fileName)
            out.drafts = drafts
            out.warnings = warns
            if drafts.isEmpty { out.error = "没有从 XLSX 中解析出题目，请在映射界面选择工作表与表头" }
        }
        return out
    }

    static func parseXLSX(data: Data, fileName: String, sheetIndex: Int, headerRow: Int,
                          mapping: [String: String]) -> DocumentParseResult {
        let parsed = XlsxParser.parse(data: data)
        if let err = parsed.error {
            var r = DocumentParseResult(format: "XLSX")
            r.error = err
            return r
        }
        var out = DocumentParseResult(format: "XLSX", sheets: parsed.sheets)
        guard sheetIndex >= 0, sheetIndex < parsed.sheets.count else {
            out.error = "请选择工作表"
            return out
        }
        let sheet = parsed.sheets[sheetIndex]
        let (drafts, warns) = XlsxParser.drafts(from: sheet, headerRow: headerRow, mapping: mapping, sourceFileId: fileName)
        out.drafts = drafts
        out.warnings = warns
        if sheet.truncated { out.warnings.append("工作表超出安全行列上限（5000 行 / 200 列），已截断以防内存占用过大") }
        if drafts.isEmpty { out.error = "没有解析出题目，请调整表头行或字段映射" }
        return out
    }

    /// 后台解析 XLSX（A33 / #033：调整映射不在主线程重解析）。
    static func parseXLSXAsync(data: Data, fileName: String, sheetIndex: Int, headerRow: Int,
                               mapping: [String: String]) async -> DocumentParseResult {
        await Task.detached(priority: .userInitiated) {
            parseXLSX(data: data, fileName: fileName, sheetIndex: sheetIndex,
                      headerRow: headerRow, mapping: mapping)
        }.value
    }

    /// 把待附加图片登记为资源并写入草稿题干；返回更新后的草稿。
    @MainActor
    static func finalizeImages(_ result: DocumentParseResult, store: AppStore) -> [ImportQuestionDraft] {
        var drafts = result.drafts
        for (i, img) in result.pendingImages.enumerated() {
            guard drafts.indices.contains(img.draftIndex) else { continue }
            guard let meta = store.registerAsset(data: img.data, mimeType: img.mimeType,
                                                 ownerType: "import", ownerRef: result.format + ":" + String(i),
                                                 role: "questionImage", category: "questions") else { continue }
            var d = drafts[img.draftIndex]
            if !d.assetIds.contains(meta.assetId) { d.assetIds.append(meta.assetId) }
            let tag = "<img src=\"asset://" + meta.assetId + "\">"
            if !d.question.contains("asset://" + meta.assetId) {
                d.question += "\n" + tag
            }
            drafts[img.draftIndex] = d
        }
        return drafts
    }

    /// 把校对后的草稿写入题库；统一走 Question 模型与 addPapers。
    @MainActor
    static func apply(drafts: [ImportQuestionDraft], title: String, subject: String = "",
                      duration: Int = 30, store: AppStore) -> (added: Int, questions: Int, message: String) {
        var qs: [Question] = []
        var warnings: [String] = []
        var skipped = 0
        for d in drafts {
            let (qOpt, ws) = QuestionTextParser.makeQuestion(from: d)
            warnings.append(contentsOf: ws)
            guard let q = qOpt else { skipped += 1; continue }
            qs.append(q)
        }
        guard !qs.isEmpty else { return (0, 0, "没有可导入的题目：请检查题干是否为空") }
        let paperTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "文档导入的试卷" : title
        let paper = Paper(title: paperTitle, subject: subject, duration: max(5, duration), summary: "由文档导入",
                          questions: qs)
        let added = store.addPapers([paper])
        var msg = "已导入 " + String(added.added) + " 套试卷 / " + String(added.questions) + " 题"
        if skipped > 0 { msg += "；跳过 " + String(skipped) + " 道无效草稿" }
        let uniqWarn = Array(Set(warnings)).sorted()
        if !uniqWarn.isEmpty { msg += "\n⚠️ " + uniqWarn.prefix(8).joined(separator: "\n⚠️ ") }
        return (added.added, added.questions, msg)
    }

    /// 后台构建 Question 并写库（#062：导入应用不在主线程逐题转换）。
    @MainActor
    static func applyAsync(drafts: [ImportQuestionDraft], title: String, subject: String = "",
                           duration: Int = 30, store: AppStore) async -> (added: Int, questions: Int, message: String) {
        let built = await Task.detached(priority: .userInitiated) { () -> ([Question], [String], Int) in
            var qs: [Question] = []
            var warnings: [String] = []
            var skipped = 0
            for d in drafts {
                let (qOpt, ws) = QuestionTextParser.makeQuestion(from: d)
                warnings.append(contentsOf: ws)
                guard let q = qOpt else { skipped += 1; continue }
                qs.append(q)
            }
            return (qs, warnings, skipped)
        }.value
        let qs = built.0
        guard !qs.isEmpty else { return (0, 0, "没有可导入的题目：请检查题干是否为空") }
        let paperTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "文档导入的试卷" : title
        let paper = Paper(title: paperTitle, subject: subject, duration: max(5, duration), summary: "由文档导入",
                          questions: qs)
        let added = store.addPapers([paper])
        var msg = "已导入 " + String(added.added) + " 套试卷 / " + String(added.questions) + " 题"
        if built.2 > 0 { msg += "；跳过 " + String(built.2) + " 道无效草稿" }
        let uniqWarn = Array(Set(built.1)).sorted()
        if !uniqWarn.isEmpty { msg += "\n⚠️ " + uniqWarn.prefix(8).joined(separator: "\n⚠️ ") }
        return (added.added, added.questions, msg)
    }
}
