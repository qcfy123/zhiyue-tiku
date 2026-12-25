import CoreFoundation
import Foundation

/// 题库导入：JSON（试卷数组 / 单份试卷）与 CSV（表头自动识别）。
///
/// 解析全部是不碰 AppStore 的纯计算（Importer），放进后台线程跑，界面不会卡住；
/// 入库回到主线程，一次把全部试卷插进去、只写一次盘。
enum Importer {
    /// 解析结果：试卷 + 出错时给用户看的说明 + 不致命但需要告知的警告（跳题、列数不齐等）。
    struct Parsed: Sendable {
        var papers: [Paper] = []
        var error: String?
        var warnings: [String] = []
    }

    /// CSV 结构性错误：目前只有未闭合引号一种，直接拒绝整个文件而不是错位吞行。
    enum CSVError: LocalizedError {
        case unclosedQuote

        var errorDescription: String? {
            switch self {
            case .unclosedQuote:
                return "CSV 存在未闭合的双引号：文件末尾仍在引号内，后续行会被并进同一单元格。请补全引号后重新导入"
            }
        }
    }

    // MARK: - JSON

    static func parseJSON(_ text: String, fallbackTitle: String) -> Parsed {
        guard let raw = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: raw, options: [.fragmentsAllowed]) else {
            return Parsed(error: "内容不是合法 JSON")
        }
        var buckets: [Any] = []
        if let arr = obj as? [Any] {
            buckets = arr
        } else if let dict = obj as? [String: Any] {
            if let arr = dict["papers"] as? [Any] {
                buckets = arr
            } else if dict["questions"] != nil {
                buckets = [dict]
            }
        }
        var out: [Paper] = []
        var warnings: [String] = []
        for (bi, item) in buckets.enumerated() {
            guard let d = try? JSONSerialization.data(withJSONObject: item),
                  var p = try? JSONDecoder().decode(Paper.self, from: d) else {
                warnings.append("第 " + String(bi + 1) + " 套试卷格式无效，未导入")
                continue
            }
            guard !p.questions.isEmpty else {
                warnings.append("《" + (p.title.isEmpty ? "第 " + String(bi + 1) + " 套" : p.title) + "》没有题目，未导入")
                continue
            }
            if p.title == "未命名试卷" { p.title = fallbackTitle }
            // 同卷重复 question id：保留第一次，其余重新生成，避免引用冲突（A16）。
            var seen = Set<String>()
            var dup = 0
            for qi in p.questions.indices {
                let qid = p.questions[qi].id
                if qid.isEmpty || seen.contains(qid) {
                    p.questions[qi].id = "q-" + UUID().uuidString
                    dup += 1
                }
                seen.insert(p.questions[qi].id)
            }
            if dup > 0 { warnings.append("《" + p.title + "》有 " + String(dup) + " 个重复题号，已重新生成") }
            // 未知题型等解码失败的题被逐题跳过：必须告知用户，不能静默丢题。
            if !p.skippedQuestions.isEmpty {
                let stems = p.skippedQuestions.prefix(3).joined(separator: "、")
                let more = p.skippedQuestions.count > 3 ? " 等" : ""
                warnings.append("《" + p.title + "》跳过 " + String(p.skippedQuestions.count)
                                + " 题（题型无法识别等）：" + stems + more)
            }
            out.append(p)
        }
        if out.isEmpty { return Parsed(error: warnings.isEmpty ? "没有解析出有效试卷" : "没有解析出有效试卷：" + warnings.prefix(2).joined(separator: "；"), warnings: warnings) }
        return Parsed(papers: out, warnings: warnings)
    }

    // MARK: - CSV 解析

    /// 按表头自动识别分隔符（逗号 / 分号 / Tab / 竖线），与网页版同义。
    static func csvDelimiter(_ header: String) -> Character {
        var best: Character = ","
        var bestCount = -1
        let candidates: [Character] = [",", ";", "\t", "|"]
        for d in candidates {
            var count = 0
            var inQuote = false
            for ch in header {
                if ch == "\"" { inQuote.toggle() }
                else if ch == d && !inQuote { count += 1 }
            }
            if count > bestCount { bestCount = count; best = d }
        }
        return best
    }

    /// 完整 CSV 解析：支持引号包裹、转义引号 `""` 与单元格内换行；空行自动跳过。
    /// 文件结束时引号仍未闭合属于格式错误，抛 CSVError.unclosedQuote。
    static func parseCSVRows(_ text: String) throws -> [[String]] {
        var t = text
        if t.hasPrefix("\u{FEFF}") { t.removeFirst() }
        t = t.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        // 用第一条非空行识别分隔符：开头有空行也不会认错。
        let headLine = t.split(separator: "\n", omittingEmptySubsequences: true).first.map { String($0) } ?? ""
        let delim = csvDelimiter(headLine)

        var rows: [[String]] = []
        var row: [String] = []
        var cell = ""
        var inQuote = false
        var i = t.startIndex

        func endCell() {
            row.append(cell)
            cell = ""
        }
        func endRow() {
            endCell()
            if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                rows.append(row)
            }
            row = []
        }

        while i < t.endIndex {
            let ch = t[i]
            if inQuote {
                if ch == "\"" {
                    let next = t.index(after: i)
                    if next < t.endIndex && t[next] == "\"" {
                        cell.append("\"")
                        i = next
                    } else {
                        inQuote = false
                    }
                } else {
                    cell.append(ch)
                }
            } else if ch == "\"" {
                inQuote = true
            } else if ch == delim {
                endCell()
            } else if ch == "\n" {
                endRow()
            } else {
                cell.append(ch)
            }
            i = t.index(after: i)
        }
        if inQuote { throw CSVError.unclosedQuote }
        if !cell.isEmpty || !row.isEmpty { endRow() }
        return rows.map { $0.map { $0.trimmingCharacters(in: .whitespaces) } }
    }

    /// 单元格内多值拆分：分号优先（CSV 规范），其次竖线，最后换行。
    static func splitCellList(_ raw: String) -> [String] {
        for seps in [Set<Character>(";；"), Set<Character>("|｜"), Set<Character>("\n")] {
            if raw.contains(where: { seps.contains($0) }) {
                return raw.split(whereSeparator: { seps.contains($0) })
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
        }
        let one = raw.trimmingCharacters(in: .whitespaces)
        return one.isEmpty ? [] : [one]
    }

    /// 表头别名：规范字段 → 可接受的列名（英文 / 中文 / 常见变体）。
    static let csvAlias: [String: [String]] = [
        "paper": ["paper", "paperid", "试卷", "试卷编号", "分组", "类别"],
        "paperTitle": ["paper_title", "papertitle", "title", "name", "试卷标题", "试卷名称", "试卷名", "标题"],
        "duration": ["duration", "时长", "考试时长", "分钟"],
        "id": ["id", "qid", "no", "编号", "题号", "序号"],
        "type": ["type", "题型", "类型", "题目类型"],
        "question": ["question", "题目", "题干", "问题"],
        "options": ["options", "选项", "选择项"],
        "answer": ["answer", "答案", "正确答案", "参考答案"],
        "score": ["score", "分值", "分数", "得分"],
        "explanation": ["explanation", "解析", "答案解析", "说明"],
        "tags": ["tags", "标签", "知识点"],
        "subject": ["subject", "科目", "学科"]
    ]

    static func cellValue(_ cells: [String], _ map: [String: Int], _ key: String) -> String {
        guard let i = map[key], i < cells.count else { return "" }
        return cells[i]
    }

    static func csvKey(_ head: String) -> String? {
        let h = head.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for (key, names) in csvAlias where names.contains(h) { return key }
        return nil
    }

    // MARK: - CSV 导入

    /// 导入 CSV：paper 列相同的行归为一套卷，标题优先取 paper_title。试卷顺序与 CSV 里的一致。
    /// 文件字节解码：优先 UTF-8，失败后尝试 GB18030 / GBK / Big5 / Shift-JIS（A29）。
    static func decodeText(_ data: Data) -> (text: String, encoding: String)? {
        if let s = String(data: data, encoding: .utf8) { return (s, "UTF-8") }
        let candidates: [(String, String.Encoding)] = [
            ("GB18030", String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))),
            ("GBK", String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))),
            ("Big5", String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue)))),
            ("Shift-JIS", String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.shiftJIS.rawValue))))
        ]
        for (name, enc) in candidates {
            if let s = String(data: data, encoding: enc), !s.isEmpty { return (s, name) }
        }
        return nil
    }

    static func parseCSV(_ text: String, title: String) -> Parsed {
        let rows: [[String]]
        do { rows = try parseCSVRows(text) }
        catch { return Parsed(error: error.localizedDescription) }
        guard rows.count >= 2 else { return Parsed(error: "CSV 至少需要表头 + 一行数据") }
        var map: [String: Int] = [:]
        for (i, h) in rows[0].enumerated() {
            guard let k = csvKey(h), map[k] == nil else { continue }
            map[k] = i
        }
        guard map["question"] != nil else { return Parsed(error: "表头里找不到「题目 / question」列") }

        struct Group {
            var title: String
            var subject = ""
            var duration = 0
            var questions: [Question] = []
            var ids = Set<String>()
        }
        var groups: [String: Group] = [:]
        var order: [String] = []
        var warnings: [String] = []
        var skipped: [String] = []
        // 列数与表头不一致的行照常按列名取值，但要提醒用户可能有错位。
        let headCount = rows[0].count
        let ragged = rows.dropFirst().filter { $0.count != headCount }.count
        if ragged > 0 {
            warnings.append("有 " + String(ragged) + " 行列数与表头（" + String(headCount) + " 列）不一致，请核对是否错位")
        }

        for cells in rows.dropFirst() {
            let qText = cellValue(cells, map, "question")
            if qText.isEmpty { continue }
            // 未知题型显式跳过并记录，绝不静默按单选判分。
            guard let type = QType.parse(cellValue(cells, map, "type")) else {
                skipped.append(String(qText.prefix(30)))
                continue
            }
            let paperKey = cellValue(cells, map, "paper")
            let paperTitle = cellValue(cells, map, "paperTitle")
            let gk = paperKey.isEmpty ? (paperTitle.isEmpty ? "_default" : "t:" + paperTitle) : "p:" + paperKey

            var g: Group
            if let existing = groups[gk] {
                g = existing
            } else {
                let name = paperTitle.isEmpty ? (paperKey.isEmpty ? title : paperKey) : paperTitle
                g = Group(title: name.isEmpty ? "未命名试卷" : name)
                order.append(gk)
            }

            let opts = splitCellList(cellValue(cells, map, "options")).map { raw -> String in
                let chars = Array(raw)
                if chars.count >= 2, chars[0].isLetter, chars[0].isASCII, ".、．)）:：".contains(chars[1]) {
                    return String(chars.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                }
                return raw
            }.filter { !$0.isEmpty }
            let scoreText = cellValue(cells, map, "score").trimmingCharacters(in: .whitespaces)
            let parsedScore = Double(scoreText)
            let fallbackScore: Double = (type == .shortAnswer || type == .programming) ? 10 : (type == .multi ? 6 : 5)
            let score: Double
            if let v = parsedScore, v.isFinite, v > 0, v <= 100_000 { score = v }
            else { score = fallbackScore }
            if !scoreText.isEmpty && (parsedScore == nil || !(parsedScore?.isFinite ?? false) || score == fallbackScore && parsedScore != fallbackScore) {
                warnings.append("第 " + String(cells.first ?? "") + " 行分值无效，已回落默认分")
            }
            let tags = splitCellList(cellValue(cells, map, "tags"))
            var qid = cellValue(cells, map, "id")
            if qid.isEmpty || g.ids.contains(qid) { qid = UUID().uuidString }
            g.ids.insert(qid)
            g.questions.append(Question(id: qid, type: type, question: qText, options: opts,
                                        answer: cellValue(cells, map, "answer"), score: score,
                                        explanation: cellValue(cells, map, "explanation"), tags: tags))
            if g.subject.isEmpty { g.subject = cellValue(cells, map, "subject") }
            if g.duration <= 0, let d = Double(cellValue(cells, map, "duration")), d.isFinite, d > 0, d <= 1440 {
                g.duration = Int(d)
            }
            groups[gk] = g
        }

        var out: [Paper] = []
        for k in order {
            guard let g = groups[k], !g.questions.isEmpty else { continue }
            out.append(Paper(title: g.title, subject: g.subject, duration: g.duration > 0 ? g.duration : 30,
                             summary: "CSV 导入", questions: g.questions))
        }
        if !skipped.isEmpty {
            let stems = skipped.prefix(3).joined(separator: "、")
            let more = skipped.count > 3 ? " 等" : ""
            warnings.append("跳过 " + String(skipped.count) + " 题（题型无法识别）：" + stems + more)
        }
        if out.isEmpty { return Parsed(error: "没有解析出题目，检查是否有空行或分隔符不对") }
        return Parsed(papers: out, warnings: warnings)
    }
}

extension AppStore {
    /// 导入 JSON 文本：解析在后台线程，入库与写盘在主线程。返回给用户看的结果说明。
    func importJSON(_ text: String, fallbackTitle: String) async -> String {
        let r = await Task.detached(priority: .userInitiated) {
            Importer.parseJSON(text, fallbackTitle: fallbackTitle)
        }.value
        return finishImport(r)
    }

    /// 导入 CSV 文本：同上。
    func importCSV(_ text: String, title: String) async -> String {
        let r = await Task.detached(priority: .userInitiated) {
            Importer.parseCSV(text, title: title)
        }.value
        return finishImport(r)
    }

    private func finishImport(_ r: Importer.Parsed) -> String {
        if let e = r.error { return e }
        let added = addPapers(r.papers)
        guard added.added > 0 else { return "没解析出试卷：请确认包含 questions 数组" }
        var msg = "已导入 " + String(added.added) + " 套试卷 / " + String(added.questions) + " 题"
        if !r.warnings.isEmpty {
            msg += "\n⚠️ " + r.warnings.joined(separator: "\n⚠️ ")
        }
        return msg
    }
}
