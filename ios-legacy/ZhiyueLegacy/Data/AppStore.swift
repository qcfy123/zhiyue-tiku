//
//  AppStore.swift
//  智阅题库 · 旧版（iOS 12）· 全局数据源
//
//  UIKit 侧没有 @Observable：任何改动之后发 Notification，界面收到后重读数据重绘。
//  数据（papers / wrong / records / chats / attempts / settings）只在主线程读写。
//

import Foundation
import UIKit

extension Notification.Name {
    /// 数据或设置有改动：界面收到后重新取数刷新。
    static let appStoreChanged = Notification.Name("AppStoreChanged")
    /// toast(_:) 弹出了新提示：界面把 toastMsg 亮出来。
    static let appStoreToast = Notification.Name("AppStoreToast")
}

/// 全局唯一的数据源。
final class AppStore {
    // MARK: - 数据

    var papers: [Paper] = [] { didSet { notifyChanged() } }
    var wrong: [WrongItem] = [] { didSet { notifyChanged() } }
    var records: [ExamRecord] = [] { didSet { notifyChanged() } }
    var chats: [String: ChatSession] = [:] { didSet { notifyChanged() } }
    var attempts: [String: Attempt] = [:] { didSet { notifyChanged() } }
    var settings = Settings() { didSet { notifyChanged() } }

    // MARK: - 界面状态

    /// 底部提示条的内容；nil = 不显示。
    var toastMsg: String?
    /// 标签栏是否收起（练习 / 考试页要整屏，底部只留自己的「上一题 / 下一题」）。
    /// 由页面在 viewWillAppear / viewWillDisappear 里直接改。
    var tabBarHidden = false
    /// 正在同步 / 测试连接。
    var busy = false { didSet { notifyChanged() } }
    /// 最近一次同步的明细（设置页展示）。
    var syncReport = ""
    /// 启动时数据文件解析失败等需要用户知晓的提示（设置页常驻展示，避免 toast 一闪而过）。
    var loadNotice = ""
    /// 最近一次写盘失败的原因；写入成功后自动清空，不再静默吞错。
    var saveError: String?

    /// 原文件无法留档时置位，防止后续保存把仅存的数据覆盖掉。
    private var saveLocked = false
    /// 写盘走后台串行队列：主线程只做值快照，输入 / 交卷不再卡顿。
    private let saveQueue = DispatchQueue(label: "com.zhiyue.tiku.save", qos: .utility)

    // MARK: - 目录

    static var dir: URL { DataFile.directory }

    // MARK: - 生命周期

    static let shared = AppStore()

    init() {
        // 数据只在主线程读写：不在主线程时同步切过去，保证 init 返回时数据已就绪。
        if Thread.isMainThread {
            load()
        } else {
            DispatchQueue.main.sync { load() }
        }
    }

    func load() {
        checkMain()
        var brokenNote: String?
        if FileManager.default.fileExists(atPath: DataFile.dataURL.path) {
            do {
                let data = try Data(contentsOf: DataFile.dataURL)
                let p = try JSONDecoder().decode(DataPayload.self, from: data)
                papers = p.papers
                wrong = p.wrong
                records = p.records
                chats = p.chats
                attempts = p.attempts
                settings = p.settings
            } catch {
                // 解析失败绝不能当空库继续写盘：先把原文件改名留档，再决定后续。
                let archived = DataFile.archiveBroken()
                if let name = archived.name {
                    brokenNote = "data.json 解析失败，原文件已另存为 " + name
                } else {
                    saveLocked = true
                    brokenNote = "data.json 解析失败，且无法另存（" + (archived.error ?? "未知错误") + "），已暂停写入以免覆盖"
                }
            }
        }
        // 旧版把 WebDAV 密码明文写在 data.json 里：搬进钥匙串并清掉内存值。
        if !settings.sync.davPass.isEmpty {
            SecretStore.webdavPassword = settings.sync.davPass
            settings.sync.davPass = ""
            save()
        }
        if !FileManager.default.fileExists(atPath: DataFile.seededFlagURL.path) {
            if papers.isEmpty && brokenNote == nil { papers = SampleBank.papers() }
            try? "1".write(to: DataFile.seededFlagURL, atomically: true, encoding: .utf8)
            save()
        }
        if let note = brokenNote {
            loadNotice = note + "。可在「设置 → 从备份文件恢复」找回；恢复前请不要再录入新题目。"
            toast(loadNotice)
        }
    }

    /// 快照 + 后台串行写盘：编码与落盘都不占主线程，顺序天然保序，最后写入的才是最新状态。
    func save() {
        checkMain()
        guard !saveLocked else { return }
        let payload = DataPayload(papers: papers, wrong: wrong, records: records, settings: settings,
                                  chats: chats, attempts: attempts)
        let url = DataFile.dataURL
        saveQueue.async { [weak self] in
            // F-031：编码失败不再静默 return，把错误回传主线程提示并保留 saveError
            let encoded: Data?
            let encodeFailed: Bool
            do {
                encoded = try JSONEncoder().encode(payload)
                encodeFailed = false
            } catch {
                encoded = nil
                encodeFailed = true
            }
            if encodeFailed || encoded == nil {
                DispatchQueue.main.async {
                    guard let me = self else { return }
                    me.saveError = "保存失败：数据编码失败"
                    me.toast("⚠️ 数据保存失败：数据编码失败")
                }
                return
            }
            do {
                try encoded!.write(to: url, options: .atomic)
                DispatchQueue.main.async {
                    guard let me = self else { return }
                    if me.saveError != nil { me.saveError = nil }
                }
            } catch {
                let msg = error.localizedDescription
                DispatchQueue.main.async {
                    guard let me = self else { return }
                    let wasClean = me.saveError == nil
                    me.saveError = "保存失败：" + msg
                    if wasClean { me.toast("⚠️ 数据保存失败：" + msg) }
                }
            }
        }
        notifyChanged()
    }

    /// 底部提示条：2.4 秒后自动收起。
    func toast(_ msg: String) {
        toastMsg = msg
        post(.appStoreToast)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            guard let me = self else { return }
            if me.toastMsg == msg {
                me.toastMsg = nil
                me.notifyChanged()
            }
        }
    }

    // MARK: - 变更通知

    /// 界面只在主线程收通知：已经在主线程就直接发，否则排到主队列。
    private func post(_ name: Notification.Name) {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: name, object: self)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: name, object: self)
            }
        }
    }

    private func notifyChanged() {
        post(.appStoreChanged)
    }

    /// 数据只在主线程读写：调错线程时在 Debug 下直接暴露出来。
    func checkMain() {
        assert(Thread.isMainThread, "AppStore 的数据只能在主线程读写")
    }

    // MARK: - 统计与主题

    var totalQuestions: Int { papers.reduce(0) { $0 + $1.questions.count } }
    var unmastered: Int { wrong.filter { !$0.mastered }.count }

    /// 全部记录里的题目正确率。
    var accuracy: Double {
        let total = records.reduce(0) { $0 + $1.items.count }
        guard total > 0 else { return 0 }
        let correct = records.reduce(0) { $0 + $1.correctCount }
        return Double(correct) / Double(total)
    }

    /// 当前主题配色（视图里也可以直接用 Themes.of(settings.theme)）。
    var pal: Palette { Themes.of(settings.theme) }

    // MARK: - 试卷

    func addPaper(_ p: Paper) {
        checkMain()
        var copy = p
        if papers.contains(where: { $0.id == copy.id }) { copy.id = UUID().uuidString }
        papers.insert(copy, at: 0)
        save()
    }

    func deletePaper(_ id: String) {
        checkMain()
        papers.removeAll { $0.id == id }
        attempts = attempts.filter { $0.value.paperId != id }
        save()
    }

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
        checkMain()
        guard let i = papers.firstIndex(where: { $0.id == paperId }) else { return }
        papers[i].subject = subject
        for j in wrong.indices where wrong[j].paperId == paperId && wrong[j].subject.isEmpty {
            wrong[j].subject = subject
        }
        save()
    }

    /// AI 同类题归档：找到或新建名为「AI 同类题」的试卷，把新题追加进去。
    func addSimilarQuestions(_ qs: [Question], subject: String = "") -> Paper? {
        checkMain()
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
        attempts[AppStore.attemptId(paperId, mode)]
    }

    func saveAttempt(_ a: Attempt) {
        checkMain()
        attempts[a.id] = a
        save()
    }

    func deleteAttempt(_ id: String) {
        checkMain()
        attempts.removeValue(forKey: id)
        save()
    }

    /// 题库界面左滑：清掉这套卷全部已保存进度（练习 + 考试一起）。
    func deleteAttempts(for paperId: String) {
        checkMain()
        attempts = attempts.filter { $0.value.paperId != paperId }
        save()
    }

    /// 记录界面左滑：删除单条作答记录。
    func deleteRecord(_ id: String) {
        checkMain()
        records.removeAll { $0.id == id }
        save()
    }

    // MARK: - 交卷

    /// 错题去重键：试卷 + 题号 + 题干前 60 字（题号复用也不会串味）。
    func wrongKey(_ paperId: String, _ q: Question) -> String {
        let flat = q.question.components(separatedBy: .whitespacesAndNewlines).joined()
        let head = String(flat.prefix(60))
        return paperId + "|" + q.id + "|" + head
    }

    /// 收进错题集。返回 true = 新增，false = 合并到已有错题。
    @discardableResult
    func collectWrong(_ q: Question, _ userAnswer: String, _ r: GradeResult,
                      paperId: String, paperTitle: String, subject: String = "") -> Bool {
        checkMain()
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

    /// 交卷：逐题判分（overrides 里是 AI 复核过的结果）、收错题、写记录、清进度。
    func submit(paper: Paper, mode: String, answers: [String: String], startAt: Date, usedSec: Int,
                overrides: [String: GradeResult] = [:]) -> ExamRecord {
        checkMain()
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
        attempts.removeValue(forKey: AppStore.attemptId(paper.id, mode))
        records.insert(rec, at: 0)
        // F-028：不再把历史记录静默截断到 60 条
        save()
        return rec
    }

    // MARK: - AI 会话

    /// 最多保留的会话数 / 单个会话的消息数。
    static let chatKeep = 60
    static let chatMaxMsgs = 40

    /// 会话 key = 题号 + 题干前 40 字，避免同 id 复用串味。
    static func aiChatKey(_ q: Question) -> String {
        let head = q.question.components(separatedBy: .whitespacesAndNewlines).joined()
        return q.id + "·" + String(head.prefix(40))
    }

    /// 全部 AI 会话（题目讲解 + 自由会话），按最近更新排序。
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

    /// 保存会话。题目会话传 kind:"question" + title / question 快照；自由会话传 kind:"free"。
    func saveChat(_ key: String, _ turns: [AIChatMessage], kind: String? = nil,
                  title: String? = nil, question: Question? = nil) {
        checkMain()
        let keep = turns.filter { $0.role == "user" || $0.role == "assistant" }
        let trimmed = Array(keep.suffix(AppStore.chatMaxMsgs))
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
        if chats.count > AppStore.chatKeep {
            let drop = chats.count - AppStore.chatKeep
            for k in chats.values.sorted(by: { $0.updatedAt < $1.updatedAt }).prefix(drop).map(\.id) {
                chats.removeValue(forKey: k)
            }
        }
        save()
    }

    /// 新建自由会话，返回其 key。
    func newFreeChatId() -> String { "free|" + UUID().uuidString }

    func clearChat(_ key: String) {
        checkMain()
        chats.removeValue(forKey: key)
        save()
    }

    func clearAllChats() {
        checkMain()
        chats = [:]
        save()
    }

    // MARK: - 错题操作

    func toggleMastered(_ item: WrongItem) {
        checkMain()
        if let i = wrong.firstIndex(where: { $0.id == item.id }) {
            wrong[i].mastered.toggle()
            save()
        }
    }

    func removeWrong(_ item: WrongItem) {
        checkMain()
        wrong.removeAll { $0.id == item.id }
        save()
    }

    /// 清掉全部已掌握的错题，返回清掉的条数。
    @discardableResult
    func clearMastered() -> Int {
        checkMain()
        let n = wrong.filter { $0.mastered }.count
        wrong.removeAll { $0.mastered }
        save()
        return n
    }

    // MARK: - 备份与恢复

    /// 导出整库 JSON（密码与 API Key 不在内）。
    func backupText() -> String {
        let payload = DataPayload(papers: papers, wrong: wrong, records: records, settings: settings,
                                  chats: chats, attempts: attempts)
        let e = JSONEncoder()
        var fmt: JSONEncoder.OutputFormatting = [.prettyPrinted, .sortedKeys]
        // withoutEscapingSlashes 是 iOS 13+ 才有的
        if #available(iOS 13.0, *) { fmt.insert(.withoutEscapingSlashes) }
        e.outputFormatting = fmt
        guard let d = try? e.encode(payload), let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }

    func restore(_ text: String) -> String {
        checkMain()
        guard let d = text.data(using: .utf8) else { return "备份内容读不出来" }
        guard let p = try? JSONDecoder().decode(DataPayload.self, from: d) else {
            return "备份格式不对：需要本 App 导出的 JSON（含 papers / wrong / records / settings）"
        }
        papers = p.papers
        wrong = p.wrong
        records = p.records
        chats = p.chats
        attempts = p.attempts
        settings = p.settings
        if !settings.sync.davPass.isEmpty {
            SecretStore.webdavPassword = settings.sync.davPass
            settings.sync.davPass = ""
        }
        save()
        return "已恢复 " + String(papers.count) + " 套试卷、" + String(wrong.count) + " 条错题、" + String(records.count) + " 条记录"
    }
}
