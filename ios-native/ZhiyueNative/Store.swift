import Foundation
import SwiftUI

@MainActor
final class Store: ObservableObject {
    @Published var papers: [Paper] = []
    @Published var wrong: [WrongItem] = []
    @Published var records: [ExamRecord] = []
    @Published var chats: [String: ChatSession] = [:]
    @Published var attempts: [String: Attempt] = [:]
    @Published var settings = Settings()
    @Published var toastMsg: String?
    /// 标签栏是否收起（练习/考试页要整屏，底部只留自己的「上一题/下一题」）。
    /// 由页面在 onAppear/onDisappear 里直接改：偏好值（PreferenceKey）从 navigationDestination
    /// 推出来的页面往上传不可靠，实测收不到，所以不用它。
    @Published var tabBarHidden = false
    @Published var busy = false
    @Published var syncReport = ""
    /// 启动时数据文件解析失败等需要用户知晓的提示（设置页常驻展示，避免 toast 一闪而过）。
    @Published var loadNotice = ""
    /// 最近一次写盘失败的原因；写入成功后自动清空，不再静默吞错。
    @Published var saveError: String?
    /// 原文件无法留档时置位，防止后续保存把仅存的数据覆盖掉。
    private var saveLocked = false
    /// 写盘走后台串行队列：主线程只做值快照，输入/交卷不再卡顿。
    private let saveQueue = DispatchQueue(label: "com.zhiyue.tiku.save", qos: .utility)

    // MARK: - 目录

    static var dir: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let d = base.appendingPathComponent("tiku", isDirectory: true)
        if !fm.fileExists(atPath: d.path) {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return d
    }

    private var dataURL: URL { Store.dir.appendingPathComponent("data.json") }

    private struct Payload: Codable {
        var version = 3
        var papers: [Paper] = []
        var wrong: [WrongItem] = []
        var records: [ExamRecord] = []
        var settings = Settings()
        /// AI 会话：key = aiChatKey(题目) 或 free|UUID，value 含题目快照与对话。
        var chats: [String: ChatSession] = [:]
        /// 已保存的作答进度：key = paperId|mode。
        var attempts: [String: Attempt] = [:]

        init() {}

        init(papers: [Paper], wrong: [WrongItem], records: [ExamRecord], settings: Settings,
             chats: [String: ChatSession] = [:], attempts: [String: Attempt] = [:]) {
            self.papers = papers
            self.wrong = wrong
            self.records = records
            self.settings = settings
            self.chats = chats
            self.attempts = attempts
        }

        enum CodingKeys: String, CodingKey {
            case version, papers, wrong, records, settings, chats, attempts
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = c.dv("version", 2)
            papers = c.dv("papers", [Paper]())
            wrong = c.dv("wrong", [WrongItem]())
            records = c.dv("records", [ExamRecord]())
            settings = c.dv("settings", Settings())
            attempts = c.dv("attempts", [String: Attempt]())
            // chats：兼容旧格式 [String: [AIChatMessage]]
            if let sessions = try? c.decode([String: ChatSession].self, forKey: .chats) {
                chats = sessions
            } else if let old = try? c.decode([String: [AIChatMessage]].self, forKey: .chats) {
                var m: [String: ChatSession] = [:]
                let now = Clock.iso()
                for (k, v) in old {
                    let title = k.contains("·") ? String(k.split(separator: "·", maxSplits: 1).last ?? "") : k
                    m[k] = ChatSession(id: k, kind: "question", title: title, question: nil,
                                       turns: v, createdAt: now, updatedAt: now)
                }
                chats = m
            } else {
                chats = [:]
            }
        }
    }

    private struct MetaOut: Codable {
        var app = "zhiyue-tiku"
        var version = 2
        var updatedAt = Clock.iso()
        var papers = 0
        var wrong = 0
        var records = 0
    }

    /// 云端试卷目录项：缺字段不能让整份 index 解析失败（网页版 / 旧客户端可能少写字段）。
    private struct IdxOut: Codable {
        var id: String
        var title: String
        var questions: Int
        var updatedAt: String

        init(id: String, title: String, questions: Int, updatedAt: String) {
            self.id = id
            self.title = title
            self.questions = questions
            self.updatedAt = updatedAt
        }

        enum CodingKeys: String, CodingKey { case id, title, questions, updatedAt }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = c.dv("id", "")
            title = c.dv("title", "")
            questions = c.dvInt("questions", 0)
            updatedAt = c.dv("updatedAt", "")
        }
    }

    private struct WrongBookOut: Codable {
        var updatedAt: String
        var items: [WrongItem]
    }

    private struct WrongBookIn: Codable {
        var updatedAt: String?
        var items: [WrongItem]

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            updatedAt = c.dv("updatedAt", "")
            items = c.dv("items", [WrongItem]())
        }

        enum CodingKeys: String, CodingKey { case updatedAt, items }
    }

    private struct ByTypeOut: Codable {
        var type: String
        var items: [WrongItem]
    }

    // MARK: - 生命周期

    init() {
        load()
    }

    func load() {
        var brokenNote: String?
        if FileManager.default.fileExists(atPath: dataURL.path) {
            do {
                let data = try Data(contentsOf: dataURL)
                let p = try JSONDecoder().decode(Payload.self, from: data)
                papers = p.papers
                wrong = p.wrong
                records = p.records
                chats = p.chats
                attempts = p.attempts
                settings = p.settings
            } catch {
                // 解析失败绝不能当空库继续写盘：先把原文件改名留档，再决定后续。
                let stamp = Clock.string()
                    .replacingOccurrences(of: ":", with: "-")
                    .replacingOccurrences(of: " ", with: "_")
                let dst = Store.dir.appendingPathComponent("data.broken-" + stamp + ".json")
                do {
                    try FileManager.default.moveItem(at: dataURL, to: dst)
                    brokenNote = "data.json 解析失败，原文件已另存为 " + dst.lastPathComponent
                } catch {
                    saveLocked = true
                    brokenNote = "data.json 解析失败，且无法另存（" + error.localizedDescription + "），已暂停写入以免覆盖"
                }
            }
        }
        // 旧版把 WebDAV 密码明文写在 data.json 里：搬进钥匙串并清掉内存值。
        if !settings.sync.davPass.isEmpty {
            WebDAVKeyStore.save(settings.sync.davPass)
            settings.sync.davPass = ""
            save()
        }
        let flag = Store.dir.appendingPathComponent(".seeded")
        if !FileManager.default.fileExists(atPath: flag.path) {
            if papers.isEmpty && brokenNote == nil { papers = SampleBank.papers() }
            try? "1".write(to: flag, atomically: true, encoding: .utf8)
            save()
        }
        if let note = brokenNote {
            loadNotice = note + "。可在「设置 → 从备份文件恢复」找回；恢复前请不要再录入新题目。"
            toast(loadNotice)
        }
    }

    func save() {
        guard !saveLocked else { return }
        let p = Payload(papers: papers, wrong: wrong, records: records, settings: settings, chats: chats, attempts: attempts)
        let url = dataURL
        // 编码与写盘都在后台串行队列完成：顺序天然保序，最后写入的才是最新状态。
        saveQueue.async { [weak self] in
            let encoder = JSONEncoder()
            guard let data = try? encoder.encode(p) else { return }
            do {
                try data.write(to: url, options: .atomic)
                Task { @MainActor in
                    if let me = self, me.saveError != nil { me.saveError = nil }
                }
            } catch {
                let msg = error.localizedDescription
                Task { @MainActor in
                    guard let me = self else { return }
                    let wasClean = me.saveError == nil
                    me.saveError = "保存失败：" + msg
                    if wasClean { me.toast("⚠️ 数据保存失败：" + msg) }
                }
            }
        }
    }

    func toast(_ msg: String) {
        toastMsg = msg
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if self.toastMsg == msg { self.toastMsg = nil }
        }
    }

    // MARK: - 统计

    var totalQuestions: Int { papers.reduce(0) { $0 + $1.questions.count } }
    var unmastered: Int { wrong.filter { !$0.mastered }.count }
    var accuracy: Double {
        let total = records.reduce(0) { $0 + $1.items.count }
        guard total > 0 else { return 0 }
        let correct = records.reduce(0) { $0 + $1.correctCount }
        return Double(correct) / Double(total)
    }

    // MARK: - 试卷

    func addPaper(_ p: Paper) {
        var copy = p
        if papers.contains(where: { $0.id == copy.id }) { copy.id = UUID().uuidString }
        papers.insert(copy, at: 0)
        save()
    }

    func deletePaper(_ id: String) {
        papers.removeAll { $0.id == id }
        attempts = attempts.filter { $0.value.paperId != id }
        save()
    }

    // MARK: - 科目

    /// 全部出现过的科目（来自试卷），用于筛选与归类菜单。
    var allSubjects: [String] {
        var seen: [String] = []
        for p in papers {
            let s = p.subject.trimmingCharacters(in: .whitespaces)
            if !s.isEmpty && !seen.contains(s) { seen.append(s) }
        }
        return seen.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// 给试卷归类科目，并联动补全该卷下尚未归类的错题。
    func setPaperSubject(_ paperId: String, _ subject: String) {
        guard let i = papers.firstIndex(where: { $0.id == paperId }) else { return }
        papers[i].subject = subject
        for j in wrong.indices where wrong[j].paperId == paperId && wrong[j].subject.isEmpty {
            wrong[j].subject = subject
        }
        save()
    }

    /// ② AI 同类题归档：找到或新建名为「AI 同类题」的试卷，把新题追加进去。
    func addSimilarQuestions(_ qs: [Question], subject: String = "") -> Paper? {
        guard !qs.isEmpty else { return nil }
        let title = "AI 同类题"
        if let i = papers.firstIndex(where: { $0.title == title }) {
            papers[i].questions.append(contentsOf: qs)
            if papers[i].subject.isEmpty { papers[i].subject = subject }
            save()
            return papers[i]
        }
        let p = Paper(title: title, subject: subject, duration: max(5, qs.count * 2),
                      summary: "AI 依据错题 / 难题生成", questions: qs)
        papers.insert(p, at: 0)
        save()
        return p
    }

    // MARK: - 作答进度（保存后继续作答）

    static func attemptId(_ paperId: String, _ mode: String) -> String { paperId + "|" + mode }

    func attempt(_ paperId: String, _ mode: String) -> Attempt? {
        attempts[Store.attemptId(paperId, mode)]
    }

    func saveAttempt(_ a: Attempt) {
        attempts[a.id] = a
        save()
    }

    func deleteAttempt(_ id: String) {
        attempts.removeValue(forKey: id)
        save()
    }

    /// ② 题库界面左滑：清掉这套卷全部已保存进度（练习 + 考试一起）。
    func deleteAttempts(for paperId: String) {
        attempts = attempts.filter { $0.value.paperId != paperId }
        save()
    }

    /// ③ 记录界面左滑：删除单条作答记录。
    func deleteRecord(_ id: String) {
        records.removeAll { $0.id == id }
        save()
    }

    // MARK: - 导入 JSON

    func importJSON(_ text: String, fallbackTitle: String) -> String {
        guard let raw = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: raw, options: [.fragmentsAllowed]) else {
            return "内容不是合法 JSON"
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
        var added = 0
        var count = 0
        for item in buckets {
            guard let d = try? JSONSerialization.data(withJSONObject: item),
                  var p = try? JSONDecoder().decode(Paper.self, from: d),
                  !p.questions.isEmpty else { continue }
            if p.title == "未命名试卷" { p.title = fallbackTitle }
            if papers.contains(where: { $0.id == p.id }) { p.id = UUID().uuidString }
            papers.insert(p, at: 0)
            added += 1
            count += p.questions.count
        }
        if added == 0 { return "没解析出试卷：请确认包含 questions 数组" }
        save()
        return "已导入 " + String(added) + " 套试卷 / " + String(count) + " 题"
    }

    // MARK: - 导入 CSV

    /// 按表头自动识别分隔符（逗号 / 分号 / Tab / 竖线），与网页版 detectDelim 同义。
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
    static func parseCSVRows(_ text: String) -> [[String]] {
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

    func importCSV(_ text: String, title: String) -> String {
        let rows = Store.parseCSVRows(text)
        guard rows.count >= 2 else { return "CSV 至少需要表头 + 一行数据" }
        var map: [String: Int] = [:]
        for (i, h) in rows[0].enumerated() {
            guard let k = Store.csvKey(h), map[k] == nil else { continue }
            map[k] = i
        }
        guard map["question"] != nil else { return "表头里找不到「题目 / question」列" }

        struct Group {
            var title: String
            var subject = ""
            var duration = 0
            var questions: [Question] = []
            var ids = Set<String>()
        }
        var groups: [String: Group] = [:]
        var order: [String] = []

        for cells in rows.dropFirst() {
            let qText = Store.cellValue(cells, map, "question")
            if qText.isEmpty { continue }
            // 与网页版一致：paper 列相同的行归为一套卷，标题优先取 paper_title。
            let paperKey = Store.cellValue(cells, map, "paper")
            let paperTitle = Store.cellValue(cells, map, "paperTitle")
            let gk = paperKey.isEmpty ? (paperTitle.isEmpty ? "_default" : "t:" + paperTitle) : "p:" + paperKey

            var g: Group
            if let existing = groups[gk] {
                g = existing
            } else {
                let name = paperTitle.isEmpty ? (paperKey.isEmpty ? title : paperKey) : paperTitle
                g = Group(title: name.isEmpty ? "未命名试卷" : name)
                order.append(gk)
            }

            let type = QType.parse(Store.cellValue(cells, map, "type"))
            let opts = Store.splitCellList(Store.cellValue(cells, map, "options")).map { raw -> String in
                let chars = Array(raw)
                if chars.count >= 2, chars[0].isLetter, chars[0].isASCII, ".、．)）:：".contains(chars[1]) {
                    return String(chars.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                }
                return raw
            }.filter { !$0.isEmpty }
            let scoreText = Store.cellValue(cells, map, "score")
            let score = Double(scoreText) ?? ((type == .shortAnswer || type == .programming) ? 10 : (type == .multi ? 6 : 5))
            let tags = Store.splitCellList(Store.cellValue(cells, map, "tags"))
            var qid = Store.cellValue(cells, map, "id")
            if qid.isEmpty || g.ids.contains(qid) { qid = UUID().uuidString }
            g.ids.insert(qid)
            g.questions.append(Question(id: qid, type: type, question: qText, options: opts,
                                       answer: Store.cellValue(cells, map, "answer"), score: score,
                                       explanation: Store.cellValue(cells, map, "explanation"), tags: tags))
            if g.subject.isEmpty { g.subject = Store.cellValue(cells, map, "subject") }
            if g.duration <= 0, let d = Double(Store.cellValue(cells, map, "duration")), d > 0 {
                g.duration = Int(d)
            }
            groups[gk] = g
        }

        var added = 0
        var count = 0
        // addPaper 插入到最前面，这里倒序导入以保持 CSV 里的试卷顺序。
        for k in order.reversed() {
            guard let g = groups[k], !g.questions.isEmpty else { continue }
            addPaper(Paper(title: g.title, subject: g.subject, duration: g.duration > 0 ? g.duration : 30,
                           summary: "CSV 导入", questions: g.questions))
            added += 1
            count += g.questions.count
        }
        if added == 0 { return "没有解析出题目，检查是否有空行或分隔符不对" }
        return "已导入 " + String(added) + " 套试卷 / " + String(count) + " 题"
    }

    // MARK: - 交卷

    func wrongKey(_ paperId: String, _ q: Question) -> String {
        let flat = q.question.components(separatedBy: .whitespacesAndNewlines).joined()
        let head = String(flat.prefix(60))
        return paperId + "|" + q.id + "|" + head
    }

    @discardableResult
    func collectWrong(_ q: Question, _ userAnswer: String, _ r: GradeResult, paperId: String, paperTitle: String, subject: String = "") -> Bool {
        let key = wrongKey(paperId, q)
        if settings.wrong.dedupe, let i = wrong.firstIndex(where: { $0.key == key }) {
            wrong[i].wrongCount += 1
            wrong[i].userAnswer = userAnswer
            wrong[i].got = r.got
            wrong[i].full = r.full
            wrong[i].lastAt = Clock.iso()
            wrong[i].mastered = false
            if wrong[i].subject.isEmpty { wrong[i].subject = subject }
            return false
        }
        let item = WrongItem(key: key, paperId: paperId, paperTitle: paperTitle, question: q,
                             userAnswer: userAnswer, got: r.got, full: r.full, subject: subject)
        wrong.insert(item, at: 0)
        if wrong.count > settings.wrong.maxItems { wrong.removeLast(wrong.count - settings.wrong.maxItems) }
        return true
    }

    func submit(paper: Paper, mode: String, answers: [String: String], startAt: Date, usedSec: Int,
                overrides: [String: GradeResult] = [:]) -> ExamRecord {
        let grader = Grader(settings.grading)
        var items: [RecordItem] = []
        var got = 0.0
        var full = 0.0
        var autoGot = 0.0
        var autoFull = 0.0
        var correctCount = 0
        var wrongCount = 0
        var pending = 0
        for q in paper.questions {
            let ua = answers[q.id] ?? ""
            let r = overrides[q.id] ?? grader.grade(q, ua)
            got += r.got
            full += r.full
            if r.needManual {
                pending += 1
            } else {
                autoGot += r.got
                autoFull += r.full
            }
            if r.correct == true { correctCount += 1 }
            if r.correct == false { wrongCount += 1 }
            items.append(RecordItem(id: q.id, question: q.question, type: q.type, userAnswer: ua,
                                    answerDisplay: r.answerDisplay, got: r.got, full: r.full,
                                    correct: r.correct, note: r.note,
                                    options: q.options, answer: q.answer, explanation: q.explanation))
            if settings.wrong.autoCollect && r.correct == false {
                collectWrong(q, ua, r, paperId: paper.id, paperTitle: paper.title, subject: paper.subject)
            }
        }
        let rec = ExamRecord(id: UUID().uuidString, paperId: paper.id, paperTitle: paper.title,
                             mode: mode, startAt: Clock.string(from: startAt), endAt: Clock.string(), usedSec: usedSec,
                             fullScore: full, gotScore: got, autoFull: autoFull, autoGot: autoGot,
                             pending: pending, correctCount: correctCount, wrongCount: wrongCount, items: items,
                             subject: paper.subject)
        attempts.removeValue(forKey: Store.attemptId(paper.id, mode))
        records.insert(rec, at: 0)
        if records.count > 60 { records.removeLast(records.count - 60) }
        save()
        return rec
    }

    // MARK: - AI 讲解会话（与网页版 aiChatStore / aiChatSave 对齐）

    static let chatKeep = 60
    static let chatMaxMsgs = 40

    /// key = 题号 + 题干前 40 字，避免同 id 复用串味。
    static func aiChatKey(_ q: Question) -> String {
        let head = q.question.components(separatedBy: .whitespacesAndNewlines).joined()
        return q.id + "·" + String(head.prefix(40))
    }

    /// 全部 AI 会话（题目讲解 + 自由会话），按最近更新排序，供 AI 入口列表。
    var sessions: [ChatSession] {
        chats.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    func chatTurns(_ key: String) -> [AIChatMessage] {
        chats[key]?.turns ?? []
    }

    /// 已聊过几轮（按 assistant 条数算）。
    func chatRoundCount(_ key: String) -> Int {
        (chats[key]?.turns ?? []).filter { $0.role == "assistant" }.count
    }

    /// 保存会话。题目会话传 kind:"question" + title/question 快照；自由会话传 kind:"free"。
    func saveChat(_ key: String, _ turns: [AIChatMessage], kind: String? = nil, title: String? = nil, question: Question? = nil) {
        let keep = turns.filter { $0.role == "user" || $0.role == "assistant" }
        let trimmed = Array(keep.suffix(Store.chatMaxMsgs))
        let now = Clock.iso()
        if var s = chats[key] {
            s.turns = trimmed
            s.updatedAt = now
            if let kind { s.kind = kind }
            if let title, !title.isEmpty { s.title = title }
            if let question { s.question = question }
            chats[key] = s
        } else {
            let derivedTitle = key.contains("·") ? String(key.split(separator: "·", maxSplits: 1).last ?? "") : key
            chats[key] = ChatSession(id: key,
                                     kind: kind ?? (key.hasPrefix("free|") ? "free" : "question"),
                                     title: (title?.isEmpty == false ? title! : derivedTitle),
                                     question: question,
                                     turns: trimmed,
                                     createdAt: now,
                                     updatedAt: now)
        }
        if chats.count > Store.chatKeep {
            let drop = chats.count - Store.chatKeep
            for k in chats.values.sorted(by: { $0.updatedAt < $1.updatedAt }).prefix(drop).map(\.id) {
                chats.removeValue(forKey: k)
            }
        }
        save()
    }

    /// 新建自由会话，返回其 key。
    func newFreeChatId() -> String { "free|" + UUID().uuidString }

    func clearChat(_ key: String) {
        chats.removeValue(forKey: key)
        save()
    }

    func clearAllChats() {
        chats = [:]
        save()
    }

    // MARK: - 错题操作

    func toggleMastered(_ item: WrongItem) {
        if let i = wrong.firstIndex(where: { $0.id == item.id }) {
            wrong[i].mastered.toggle()
            save()
        }
    }

    func removeWrong(_ item: WrongItem) {
        wrong.removeAll { $0.id == item.id }
        save()
    }

    func clearMastered() -> Int {
        let n = wrong.filter { $0.mastered }.count
        wrong.removeAll { $0.mastered }
        save()
        return n
    }

    // MARK: - 备份

    func backupText() -> String {
        let p = Payload(papers: papers, wrong: wrong, records: records, settings: settings, chats: chats, attempts: attempts)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let d = try? e.encode(p), let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }

    func restore(_ text: String) -> String {
        guard let d = text.data(using: .utf8) else { return "备份内容读不出来" }
        guard let p = try? JSONDecoder().decode(Payload.self, from: d) else {
            return "备份格式不对：需要本 App 导出的 JSON（含 papers / wrong / records / settings）"
        }
        papers = p.papers
        wrong = p.wrong
        records = p.records
        chats = p.chats
        attempts = p.attempts
        settings = p.settings
        if !settings.sync.davPass.isEmpty {
            WebDAVKeyStore.save(settings.sync.davPass)
            settings.sync.davPass = ""
        }
        save()
        return "已恢复 " + String(papers.count) + " 套试卷、" + String(wrong.count) + " 条错题、" + String(records.count) + " 条记录"
    }

    private func json<T: Encodable>(_ v: T) -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let d = try? e.encode(v), let s = String(data: d, encoding: .utf8) else { return "" }
        return s
    }

    // MARK: - 同步（与网页版共用同一套云端布局）

    var dav: WebDAVClient { WebDAVClient(settings.sync, password: WebDAVKeyStore.load()) }

    func cloudTree() -> [(String, String)] {
        var out: [(String, String)] = []
        var meta = MetaOut()
        meta.papers = papers.count
        meta.wrong = wrong.count
        meta.records = records.count
        out.append(("meta.json", json(meta)))
        for p in papers {
            out.append(("papers/" + p.id + ".json", json(p)))
        }
        let idx = papers.map { IdxOut(id: $0.id, title: $0.title, questions: $0.questions.count, updatedAt: $0.createdAt) }
        out.append(("papers/index.json", json(idx)))
        out.append(("wrong/wrong-book.json", json(WrongBookOut(updatedAt: Clock.iso(), items: wrong))))
        var byType: [String: [WrongItem]] = [:]
        for w in wrong {
            byType[w.question.type.rawValue, default: []].append(w)
        }
        for (t, items) in byType.sorted(by: { $0.key < $1.key }) {
            out.append(("wrong/by-type/" + t + ".json", json(ByTypeOut(type: t, items: items))))
        }
        out.append(("records/records.json", json(records)))
        return out
    }

    func syncTest() async -> String {
        busy = true
        defer { busy = false }
        var lines: [String] = []
        let cfg = settings.sync
        lines.append("① 后端：" + (cfg.provider == "webdav" ? "WebDAV" : "本机目录"))
        if cfg.provider != "webdav" {
            lines.append("本机目录：" + Store.dir.path)
            lines.append("数据文件：data.json（可在「文件」App → 我的 iPhone → 智阅题库 → tiku 里取）")
            return lines.joined(separator: "\n")
        }
        if cfg.davBase.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.append("✗ 服务器地址为空，先填 WebDAV 地址")
            return lines.joined(separator: "\n")
        }
        do {
            try await dav.ensureDirs()
            lines.append("✓ 目录已就绪：" + cfg.davRoot + "/")
            let probe = try await dav.probe()
            lines.append("✓ " + probe)
            lines.append("✓ 上传会写入 meta.json / papers/*.json / wrong/wrong-book.json / records/records.json")
        } catch {
            lines.append("✗ " + error.localizedDescription)
            lines.append("排查：服务器地址带不带 /dav 尾；坚果云要用「应用密码」；http 明文需 App 允许（已允许）")
        }
        return lines.joined(separator: "\n")
    }

    func syncUpload() async -> String {
        busy = true
        defer { busy = false }
        guard settings.sync.provider == "webdav" else { return "当前是「本机目录」后端，无需上传" }
        do {
            let client = dav
            try await client.ensureDirs()
            let tree = cloudTree()
            for (path, text) in tree {
                try await client.put(path, text)
            }
            settings.sync.lastUpload = Clock.iso()
            save()
            return "已上传 " + String(tree.count) + " 个文件：" + String(papers.count) + " 套试卷 / "
                + String(wrong.count) + " 条错题 / " + String(records.count) + " 条记录"
        } catch {
            return "上传失败：" + error.localizedDescription
        }
    }

    func syncDownload() async -> String {
        busy = true
        defer { busy = false }
        guard settings.sync.provider == "webdav" else { return "当前是「本机目录」后端，无需下载" }
        do {
            let client = dav
            var addedP = 0
            var addedW = 0
            if let idxText = try await client.get("papers/index.json"),
               let d = idxText.data(using: .utf8),
               let list = try? JSONDecoder().decode([IdxOut].self, from: d) {
                for it in list {
                    if papers.contains(where: { $0.id == it.id }) { continue }
                    guard let pt = try await client.get("papers/" + it.id + ".json"),
                          let pd = pt.data(using: .utf8),
                          let p = try? JSONDecoder().decode(Paper.self, from: pd) else { continue }
                    papers.insert(p, at: 0)
                    addedP += 1
                }
            }
            if let wt = try await client.get("wrong/wrong-book.json"),
               let wd = wt.data(using: .utf8),
               let book = try? JSONDecoder().decode(WrongBookIn.self, from: wd) {
                for w in book.items {
                    if let i = wrong.firstIndex(where: { $0.key == w.key }) {
                        if w.mastered && !wrong[i].mastered { wrong[i].mastered = true }
                        if w.wrongCount > wrong[i].wrongCount { wrong[i].wrongCount = w.wrongCount }
                    } else {
                        wrong.insert(w, at: 0)
                        addedW += 1
                    }
                }
            }
            var addedR = 0
            if let rt = try await client.get("records/records.json"),
               let rd = rt.data(using: .utf8),
               let list = try? JSONDecoder().decode([ExamRecord].self, from: rd) {
                for r in list where !records.contains(where: { $0.id == r.id }) {
                    records.append(r)
                    addedR += 1
                }
                records.sort { (Clock.date($0.endAt) ?? .distantPast) > (Clock.date($1.endAt) ?? .distantPast) }
                if records.count > 60 { records.removeLast(records.count - 60) }
            }
            save()
            return "合并完成：新增 " + String(addedP) + " 套试卷 / " + String(addedW) + " 条错题 / "
                + String(addedR) + " 条记录"
        } catch {
            return "下载失败：" + error.localizedDescription
        }
    }
}
