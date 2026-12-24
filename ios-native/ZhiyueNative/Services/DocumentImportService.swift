import Foundation

struct PendingDraftImage: Sendable {
    var draftIndex: Int
    var data: Data
    var mimeType: String
    var name: String
}

struct DocumentParseResult {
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
        if fmt == "docx" { return parseDOCX(data: data, fileName: fileName) }
        if fmt == "xlsx" { return parseXLSXDefault(data: data, fileName: fileName) }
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
        for p in pages {
            let drafts = QuestionTextParser.parse(p.text, sourceFileId: fileName, sourcePage: p.pageIndex)
            let start = out.drafts.count
            out.drafts.append(contentsOf: drafts)
            if p.usedOCR { ocrPages += 1 }
            if drafts.isEmpty {
                if !p.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { emptyPages += 1 }
                continue
            }
            if let img = p.imageData, !img.isEmpty {
                out.pendingImages.append(PendingDraftImage(draftIndex: start, data: img,
                                                           mimeType: "image/jpeg", name: "page-" + String(p.pageIndex) + ".jpg"))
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
        if drafts.isEmpty { out.error = "没有解析出题目，请调整表头行或字段映射" }
        return out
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
}
