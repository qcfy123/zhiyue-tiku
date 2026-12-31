import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

struct XlsxSheet: Sendable {
    var name: String
    var rows: [[String]]
    /// 超出安全行列上限被截断（防止稀疏表 OOM，A15）。
    var truncated: Bool = false
}

/// XLSX 解析：多工作表、共享字符串、行内字符串、合并单元格左上值（首期支持 .xlsx）。
enum XlsxParser {

    private final class WorkbookDelegate: NSObject, XMLParserDelegate {
        var sheets: [(name: String, rid: String)] = []
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if name == "sheet" {
                let nm = attributeDict["name"] ?? "Sheet"
                let rid = attributeDict["r:id"] ?? attributeDict["id"] ?? ""
                sheets.append((nm, rid))
            }
        }
    }

    private final class RelDelegate: NSObject, XMLParserDelegate {
        var map: [String: String] = [:]
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if name == "Relationship", let id = attributeDict["Id"], let t = attributeDict["Target"] {
                map[id] = t
            }
        }
    }

    private final class SharedStringsDelegate: NSObject, XMLParserDelegate {
        var items: [String] = []
        var inSi = false
        var inT = false
        var current = ""
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if name == "si" { inSi = true; current = "" }
            if name == "t" && inSi { inT = true }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inSi && inT { current += string }
        }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if name == "t" { inT = false }
            if name == "si" { items.append(current); inSi = false; current = "" }
        }
    }

    private final class SheetDelegate: NSObject, XMLParserDelegate {
        static let maxRows = 5000
        static let maxCols = 200
        static let maxCells = 200_000
        var cells: [Int: [Int: String]] = [:]
        var merges: [String] = []
        var currentRow = -1
        var nextRow = 0
        var cellRef = ""
        var cellType = ""
        var inValue = false
        var inInline = false
        var inT = false
        var valueText = ""
        var inlineText = ""
        /// 解析阶段就实施行列与单元格总数上限（F-052）：超出范围/总量的单元格不再收集，防内存峰值。
        var truncated = false
        var abortedByLimit = false
        var storedCells = 0
        var skipCell = false

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
            switch name {
            case "row":
                if let r = attributeDict["r"], let n = Int(r) { currentRow = n - 1 } else { currentRow = nextRow }
                nextRow = currentRow + 1
            case "c":
                cellRef = attributeDict["r"] ?? ""
                cellType = attributeDict["t"] ?? ""
                valueText = ""
                inlineText = ""
                if !cellRef.isEmpty, let rn = Int(cellRef.filter { $0.isNumber }) { currentRow = rn - 1 }
                let col = XlsxParser.columnIndex(of: cellRef)
                skipCell = currentRow < 0 || currentRow >= SheetDelegate.maxRows || col < 0 || col >= SheetDelegate.maxCols
                if skipCell { truncated = true }
                if !skipCell && storedCells >= SheetDelegate.maxCells {
                    truncated = true
                    abortedByLimit = true
                    parser.abortParsing()
                }
            case "v":
                inValue = true
            case "is":
                inInline = true
            case "t":
                if inInline { inT = true }
            case "mergeCell":
                if let ref = attributeDict["ref"] { merges.append(ref) }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if skipCell || abortedByLimit { return }
            if inValue { valueText += string }
            if inInline && inT { inlineText += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
            switch name {
            case "v":
                inValue = false
            case "t":
                inT = false
            case "is":
                inInline = false
            case "c":
                if skipCell || abortedByLimit {
                    skipCell = false
                    cellRef = ""
                    valueText = ""
                    inlineText = ""
                    return
                }
                guard currentRow >= 0, currentRow < SheetDelegate.maxRows else { cellRef = ""; return }
                let col = XlsxParser.columnIndex(of: cellRef)
                guard col >= 0, col < SheetDelegate.maxCols else { cellRef = ""; return }
                var val = cellType == "inlineStr" ? inlineText : valueText
                if cellType == "s", let idx = Int(valueText.trimmingCharacters(in: .whitespaces)), idx >= 0,
                   !pendingShared.isEmpty {
                    val = pendingShared[min(idx, pendingShared.count - 1)]
                }
                if cellType == "b" { val = valueText == "1" ? "TRUE" : "FALSE" }
                cells[currentRow, default: [:]][col] = val.trimmingCharacters(in: .whitespacesAndNewlines)
                storedCells += 1
                cellRef = ""
            default:
                break
            }
        }

        var pendingShared: [String] = []
    }

    static func columnIndex(of ref: String) -> Int {
        var n = 0
        for ch in ref.uppercased() {
            if ch.isLetter, let ascii = ch.asciiValue {
                n = n * 26 + Int(ascii - 64)
            } else if ch.isNumber {
                break
            }
        }
        return max(0, n - 1)
    }

    private static func splitCellRef(_ ref: String) -> (col: Int, row: Int)? {
        var letters = ""
        var digits = ""
        for ch in ref {
            if ch.isLetter { letters.append(ch) }
            else if ch.isNumber { digits.append(ch) }
        }
        guard let r = Int(digits) else { return nil }
        return (columnIndex(of: letters), max(0, r - 1))
    }

    static func parse(data: Data) -> (sheets: [XlsxSheet], error: String?) {
        let entries: [ZipEntry]
        do { entries = try ZipArchive.read(data) } catch {
            return ([], "XLSX 读取失败：" + error.localizedDescription)
        }
        var map: [String: Data] = [:]
        for e in entries { map[e.name.lowercased()] = e.data }
        guard let wbData = map["xl/workbook.xml"] else {
            return ([], "不是有效的 XLSX：缺少 xl/workbook.xml")
        }
        let wbDel = WorkbookDelegate()
        let wbParser = XMLParser(data: wbData)
        wbParser.delegate = wbDel
        guard wbParser.parse(), !wbDel.sheets.isEmpty else {
            return ([], "XLSX 工作簿解析失败")
        }
        var shared: [String] = []
        if let ssData = map["xl/sharedstrings.xml"] {
            let d = SharedStringsDelegate()
            let p = XMLParser(data: ssData)
            p.delegate = d
            // F-051：子部件 XML 解析失败必须拒绝导入并指出具体文件，不能带着不完整的共享字符串继续
            guard p.parse() else {
                return ([], "XLSX 的 xl/sharedStrings.xml 解析失败，文件可能已损坏")
            }
            shared = d.items
        }
        var rels: [String: String] = [:]
        if let relData = map["xl/_rels/workbook.xml.rels"] {
            let d = RelDelegate()
            let p = XMLParser(data: relData)
            p.delegate = d
            guard p.parse() else {
                return ([], "XLSX 的 xl/_rels/workbook.xml.rels 解析失败，文件可能已损坏")
            }
            rels = d.map
        }
        var out: [XlsxSheet] = []
        for s in wbDel.sheets {
            var path = rels[s.rid] ?? ("worksheets/sheet" + String(out.count + 1) + ".xml")
            if path.hasPrefix("/") { path.removeFirst() }
            if !path.lowercased().hasPrefix("xl/") { path = "xl/" + path }
            var parts: [String] = []
            for comp in path.split(separator: "/") {
                if comp == ".." { if !parts.isEmpty { parts.removeLast() } }
                else if comp != "." { parts.append(String(comp)) }
            }
            let key = parts.joined(separator: "/").lowercased()
            guard let sheetData = map[key] else { continue }
            let sd = SheetDelegate()
            sd.pendingShared = shared
            let sp = XMLParser(data: sheetData)
            sp.delegate = sd
            let sheetOK = sp.parse()
            if !sheetOK && !sd.abortedByLimit {
                // F-051：工作表 XML 损坏直接拒绝，不生成半张表
                return ([], "XLSX 工作表「" + s.name + "」XML 解析失败，文件可能已损坏")
            }
            let rawMaxRow = (sd.cells.keys.max() ?? -1) + 1
            var rawMaxCol = 0
            for (_, row) in sd.cells { rawMaxCol = max(rawMaxCol, (row.keys.max() ?? -1) + 1) }
            // 稀疏表格防御：限制最大行列数与单元格总数，避免异常表格把内存撑爆（A15）。
            let maxRow = min(rawMaxRow, SheetDelegate.maxRows)
            let maxCol = min(rawMaxCol, SheetDelegate.maxCols)
            let truncated = sd.truncated || maxRow != rawMaxRow || maxCol != rawMaxCol
            var rows: [[String]] = []
            for r in 0..<maxRow {
                var row = [String](repeating: "", count: maxCol)
                if let c = sd.cells[r] {
                    for (col, v) in c where col >= 0 && col < maxCol { row[col] = v }
                }
                rows.append(row)
            }
            // 合并单元格：左上角值填满空白格
            for ref in sd.merges {
                let parts2 = ref.split(separator: ":")
                guard parts2.count == 2, let a = splitCellRef(String(parts2[0])), let b = splitCellRef(String(parts2[1])),
                      a.row < rows.count, a.col < maxCol else { continue }
                let val = rows[a.row][a.col]
                if val.isEmpty { continue }
                for r in a.row...min(max(a.row, b.row), rows.count - 1) {
                    for c in a.col...min(max(a.col, b.col), maxCol - 1) where rows[r][c].isEmpty {
                        rows[r][c] = val
                    }
                }
            }
            out.append(XlsxSheet(name: s.name, rows: rows, truncated: truncated))
        }
        if out.isEmpty { return ([], "XLSX 中没有可读取的工作表") }
        return (out, nil)
    }

    // MARK: 表头映射 → 草稿

    static let fieldAliases: [String: [String]] = [
        "question": ["question", "题目", "题干", "问题", "内容", "stem"],
        "type": ["type", "题型", "类型", "题目类型"],
        "options": ["options", "选项", "选择项", "选项列表"],
        "answer": ["answer", "答案", "正确答案", "参考答案", "标准答案"],
        "explanation": ["explanation", "解析", "答案解析", "分析", "说明"],
        "tags": ["tags", "标签", "知识点", "考点", "章节"],
        "score": ["score", "分值", "分数", "得分"],
        "id": ["id", "qid", "no", "编号", "题号", "序号"],
        "paperTitle": ["paper_title", "papertitle", "title", "试卷标题", "试卷名称", "标题"],
        "subject": ["subject", "科目", "学科"]
    ]

    /// 列映射值：优先使用不依赖表头重名的列序号编码（@col:index），读取时兼容旧模板里的表头名。
    static func columnKey(_ index: Int, _ header: String) -> String {
        "@col:" + String(index) + ":" + header
    }

    static func resolveColumn(_ spec: String, headers: [String]) -> Int? {
        if spec.hasPrefix("@col:") {
            let rest = spec.dropFirst(5)
            if let n = Int(String(rest.split(separator: ":", maxSplits: 1).first ?? "")) {
                return n >= 0 && n < headers.count ? n : nil
            }
        }
        let low = spec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return headers.firstIndex { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == low }
    }

    /// 根据表头自动猜测字段映射（target → 列标识）；单字母 A-Z 列作为选项列（A24 / 085）。
    static func defaultMapping(headers: [String]) -> [String: String] {
        var out: [String: String] = [:]
        for (idx, raw) in headers.enumerated() {
            let h = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let low = h.lowercased()
            if low.isEmpty { continue }
            if low.count == 1, let ch = low.first, ch.isLetter, ch.isASCII, out["option" + low.uppercased()] == nil {
                out["option" + low.uppercased()] = columnKey(idx, h)
                continue
            }
            for (field, names) in fieldAliases where out[field] == nil {
                if names.contains(low) { out[field] = columnKey(idx, h); break }
            }
        }
        return out
    }

    static func drafts(from sheet: XlsxSheet, headerRow: Int = 0, mapping: [String: String] = [:],
                       sourceFileId: String = "") -> (drafts: [ImportQuestionDraft], warnings: [String]) {
        guard headerRow >= 0, headerRow < sheet.rows.count else { return ([], ["工作表为空"]) }
        let headers = sheet.rows[headerRow].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var map = mapping
        if map.isEmpty { map = defaultMapping(headers: headers) }
        var colIndex: [String: Int] = [:]
        for (field, spec) in map {
            if let i = resolveColumn(spec, headers: headers) { colIndex[field] = i }
        }
        guard colIndex["question"] != nil else {
            return ([], ["表头映射里缺少「题目 / question」列，请手动指定"])
        }
        func cell(_ row: [String], _ field: String) -> String {
            guard let i = colIndex[field], i < row.count else { return "" }
            return row[i].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var drafts: [ImportQuestionDraft] = []
        var warnings: [String] = []
        var skipped = 0
        for r in (headerRow + 1)..<sheet.rows.count {
            let row = sheet.rows[r]
            if row.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { continue }
            let stem = cell(row, "question")
            if stem.isEmpty { skipped += 1; continue }
            var opts: [String] = []
            let optCell = cell(row, "options")
            if !optCell.isEmpty {
                opts = QuestionTextParser.splitList(optCell).map { DedupCheck.stripOptionPrefix($0) }.filter { !$0.isEmpty }
            } else {
                for ch in ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M",
                           "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z"] {
                    let v = cell(row, "option" + ch)
                    if !v.isEmpty { opts.append(DedupCheck.stripOptionPrefix(v)) }
                }
                // 只保留连续到最后一个非空选项之外的空占位（避免 A、C 时中间空项造成答案错位）。
                while opts.last == "" { opts.removeLast() }
            }
            let scoreRaw = Double(cell(row, "score"))
            let score = (scoreRaw?.isFinite == true && (scoreRaw ?? 0) > 0 && (scoreRaw ?? 0) <= 100_000) ? (scoreRaw ?? 5) : 5
            var d = ImportQuestionDraft(sourceFileId: sourceFileId, sourceSheet: sheet.name,
                                        sourceParagraph: r + 1, type: cell(row, "type"),
                                        question: stem, options: opts, answer: cell(row, "answer"),
                                        explanation: cell(row, "explanation"), score: score,
                                        tags: QuestionTextParser.splitList(cell(row, "tags")), confidence: 0.9)
            if d.type.isEmpty {
                d.type = opts.isEmpty ? "fill" : (DedupCheck.normalizedAnswerLetters(d.answer).count > 1 ? "multi" : "single")
            } else if QType.parse(d.type) == nil {
                d.warnings.append("题型无法识别：" + d.type)
                d.type = opts.isEmpty ? "fill" : "single"
            } else {
                d.type = QType.parse(d.type)?.rawValue ?? d.type
            }
            if d.answer.isEmpty {
                d.warnings.append("缺少答案")
                d.confidence = min(d.confidence, 0.5)
            }
            d.answer = QuestionTextParser.canonicalAnswer(type: d.type, raw: d.answer, options: opts)
            if opts.isEmpty && d.type == "single" {
                d.type = "short_answer"
                d.warnings.append("单选题但缺少选项，已按简答题处理")
            }
            drafts.append(d)
        }
        if skipped > 0 { warnings.append("有 " + String(skipped) + " 行缺少题干，已跳过") }
        if drafts.isEmpty { warnings.append("没有解析出有效题目，请检查工作表与表头映射") }
        return (drafts, warnings)
    }
}
