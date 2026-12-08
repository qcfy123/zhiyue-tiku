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
    @Published var busy = false
    @Published var syncReport = ""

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
    }

    private struct IdxOut: Codable {
        var id: String
        var title: String
        var questions: Int
        var updatedAt: String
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
        if let data = try? Data(contentsOf: dataURL),
           let p = try? JSONDecoder().decode(Payload.self, from: data) {
            papers = p.papers
            wrong = p.wrong
            records = p.records
            chats = p.chats
            attempts = p.attempts
            settings = p.settings
        }
        let flag = Store.dir.appendingPathComponent(".seeded")
        if !FileManager.default.fileExists(atPath: flag.path) {
            if papers.isEmpty { papers = SampleBank.papers() }
            try? "1".write(to: flag, atomically: true, encoding: .utf8)
            save()
        }
    }

    func save() {
        let p = Payload(papers: papers, wrong: wrong, records: records, settings: settings, chats: chats, attempts: attempts)
        guard let data = try? JSONEncoder().encode(p) else { return }
        try? data.write(to: dataURL, options: .atomic)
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

    static func splitCSVLine(_ line: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inQuote = false
        for ch in line {
            if ch == "\"" { inQuote.toggle(); continue }
            if ch == "," && !inQuote { out.append(cur); cur = ""; continue }
            cur.append(ch)
        }
        out.append(cur)
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static let csvAlias: [String: [String]] = [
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
        var lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        lines = lines.filter { !$0.isEmpty }
        guard lines.count >= 2 else { return "CSV 至少需要表头 + 一行数据" }
        let heads = Store.splitCSVLine(lines[0])
        var map: [String: Int] = [:]
        for (i, h) in heads.enumerated() {
            if let k = Store.csvKey(h) { map[k] = i }
        }
        guard map["question"] != nil else { return "表头里找不到「题目 / question」列" }
        var qs: [Question] = []
        var subject = ""
        for line in lines.dropFirst() {
            let cells = Store.splitCSVLine(line)
            let qText = Store.cellValue(cells, map, "question")
            if qText.isEmpty { continue }
            let type = QType.parse(Store.cellValue(cells, map, "type"))
            var opts: [String] = []
            let rawOpts = Store.cellValue(cells, map, "options")
            if !rawOpts.isEmpty {
                let sep = rawOpts.contains("|") ? "|" : (rawOpts.contains("｜") ? "｜" : "\n")
                opts = rawOpts.components(separatedBy: sep).map { raw in
                    var s = raw.trimmingCharacters(in: .whitespaces)
                    let chars = Array(s)
                    if chars.count >= 2, chars[0].isLetter, chars[0].isASCII, ".、．)）:：".contains(chars[1]) {
                        s = String(chars.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    }
                    return s
                }.filter { !$0.isEmpty }
            }
            let scoreText = Store.cellValue(cells, map, "score")
            let score = Double(scoreText) ?? ((type == .shortAnswer || type == .programming) ? 10 : (type == .multi ? 6 : 5))
            let tags = Store.cellValue(cells, map, "tags").components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            qs.append(Question(type: type, question: qText, options: opts, answer: Store.cellValue(cells, map, "answer"), score: score, explanation: Store.cellValue(cells, map, "explanation"), tags: tags))
            if subject.isEmpty { subject = Store.cellValue(cells, map, "subject") }
        }
        if qs.isEmpty { return "没有解析出题目，检查是否有空行或分隔符不对" }
        addPaper(Paper(title: title, subject: subject, duration: 30, summary: "CSV 导入", questions: qs))
        return "已导入 1 套试卷 / " + String(qs.count) + " 题"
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
        if let i = wrong.firstIndex(where: { $0.key == key }) {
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
                                    correct: r.correct, note: r.note))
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

    var dav: WebDAVClient { WebDAVClient(settings.sync) }

    func cloudTree() -> [(String, String)] {
        var out: [(String, String)] = []
        var meta = MetaOut()
        meta.papers = papers.count
        meta.wrong = wrong.count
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
            lines.append("✓ 上传会写入 meta.json / papers/*.json / wrong/wrong-book.json")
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
            return "已上传 " + String(tree.count) + " 个文件：" + String(papers.count) + " 套试卷 / " + String(wrong.count) + " 条错题"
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
            save()
            return "合并完成：新增 " + String(addedP) + " 套试卷 / " + String(addedW) + " 条错题"
        } catch {
            return "下载失败：" + error.localizedDescription
        }
    }
}
