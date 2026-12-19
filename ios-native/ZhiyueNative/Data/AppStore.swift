import Foundation
import SwiftUI

/// 全局唯一的数据源。
///
/// 视图通过 `@Environment(AppStore.self) private var store` 取用；
/// 需要双向绑定时在 body 里写 `@Bindable var store = store`（例如 `$store.settings.fontSize`）。
@MainActor
@Observable
final class AppStore {
    // MARK: - 数据

    /// 试卷库本体。读写都走这个计算属性：每次写入自动给 papersRevision 加一，
    /// 视图模型靠版本号判断缓存的派生数据（题型分布、科目列表、题目总数）是否过期。
    @ObservationIgnored private var paperStore: [Paper] = []
    /// 试卷库每变一次就 +1。
    private(set) var papersRevision = 0

    var papers: [Paper] {
        get {
            _ = papersRevision   // 读一下版本号：读 papers 的视图依赖它，库一变就刷新
            return paperStore
        }
        set {
            paperStore = newValue
            papersRevision &+= 1
        }
    }

    var wrong: [WrongItem] = []
    /// 做题记录：一变就顺手重算平均正确率，首页统计卡重绘时不再遍历全部记录。
    var records: [ExamRecord] = [] {
        didSet { recomputeAccuracy() }
    }
    var chats: [String: ChatSession] = [:]
    var attempts: [String: Attempt] = [:]
    var settings = Settings()

    // MARK: - 界面状态

    /// 底部提示条的内容；nil = 不显示。
    var toastMsg: String?
    /// 需要收起标签栏的页面（练习 / 考试 / AI 对话）各自持有一份标识。
    /// 用集合而不是一个布尔：页面叠着进出时（练习页上再弹 AI 对话），后来那页离开时
    /// 不会把标签栏提前放回来。
    private var tabBarHiders = Set<String>()
    /// 标签栏是否收起（练习 / 考试 / AI 对话页要整屏）：没有任何页面申请收起时才显示。
    /// 由页面在 onAppear / onDisappear 里申请与归还：偏好值（PreferenceKey）从 navigationDestination
    /// 推出来的页面往上传不可靠，实测收不到，所以不用它。
    var tabBarHidden: Bool { !tabBarHiders.isEmpty }

    func hideTabBar(_ owner: String) { tabBarHiders.insert(owner) }

    func showTabBar(_ owner: String) { tabBarHiders.remove(owner) }
    /// 正在同步 / 测试连接。
    var busy = false
    /// 最近一次同步的明细（设置页展示）。
    var syncReport = ""
    /// 启动时数据文件解析失败等需要用户知晓的提示（设置页常驻展示，避免 toast 一闪而过）。
    var loadNotice = ""
    /// 最近一次写盘失败的原因；写入成功后自动清空，不再静默吞错。
    var saveError: String?

    /// 原文件无法留档时置位，防止后续保存把仅存的数据覆盖掉。
    @ObservationIgnored private var saveLocked = false
    /// 写盘走后台串行队列：主线程只做值快照，输入 / 交卷不再卡顿。
    @ObservationIgnored private let saveQueue = DispatchQueue(label: "com.zhiyue.tiku.save", qos: .utility)
    /// 已有一次写盘在排队 / 进行中。
    @ObservationIgnored private var saveRunning = false
    /// 写盘期间又攒了新的改动：这一轮写完立刻再排一次。
    @ObservationIgnored private var saveDirty = false

    /// 派生数据缓存（科目列表 / 题目总数），按 papersRevision 判断是否过期。
    @ObservationIgnored private var subjectsCache: [String] = []
    @ObservationIgnored private var subjectsRevision = -1
    @ObservationIgnored private var questionCountCache = 0
    @ObservationIgnored private var questionCountRevision = -1

    // MARK: - 目录

    static var dir: URL { DataFile.directory }

    // MARK: - 生命周期

    init() {
        load()
    }

    func load() {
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

    /// 快照 + 后台串行写盘：编码与落盘都不占主线程。
    ///
    /// 合并写盘：同一时刻只允许一次编码在跑，这期间再来的改动只记一个「脏」，
    /// 这一轮写完立刻再排一次。试卷多了以后整库编码很贵，导入几百套卷时每套都排一次，
    /// 会把后台队列堆满、内存一路涨，界面跟着卡。
    func save() {
        guard !saveLocked else { return }
        if saveRunning {
            saveDirty = true
            return
        }
        saveRunning = true
        saveDirty = false
        let payload = DataPayload(papers: paperStore, wrong: wrong, records: records, settings: settings,
                                  chats: chats, attempts: attempts)
        let url = DataFile.dataURL
        saveQueue.async { [weak self] in
            var failure: String?
            if let data = try? JSONEncoder().encode(payload) {
                do {
                    try data.write(to: url, options: .atomic)
                } catch {
                    failure = error.localizedDescription
                }
            } else {
                failure = "数据编码失败"
            }
            Task { @MainActor in
                guard let me = self else { return }
                me.saveRunning = false
                if let failure {
                    let wasClean = me.saveError == nil
                    me.saveError = "保存失败：" + failure
                    if wasClean { me.toast("⚠️ 数据保存失败：" + failure) }
                } else if me.saveError != nil {
                    me.saveError = nil
                }
                if me.saveDirty { me.save() }
            }
        }
    }

    /// 底部提示条：2.4 秒后自动收起。
    func toast(_ msg: String) {
        toastMsg = msg
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if self.toastMsg == msg { self.toastMsg = nil }
        }
    }

    // MARK: - 统计与主题

    /// 题目总数：按试卷库版本号缓存，首页统计卡每次重绘都要用。
    var totalQuestions: Int {
        if questionCountRevision != papersRevision {
            questionCountCache = paperStore.reduce(0) { $0 + $1.questions.count }
            questionCountRevision = papersRevision
        }
        return questionCountCache
    }
    var unmastered: Int { wrong.filter { !$0.mastered }.count }

    /// 全部记录里的题目正确率：records 变化时重算，读的时候直接取缓存。
    private(set) var accuracy: Double = 0

    private func recomputeAccuracy() {
        let total = records.reduce(0) { $0 + $1.items.count }
        guard total > 0 else { accuracy = 0; return }
        let correct = records.reduce(0) { $0 + $1.correctCount }
        accuracy = Double(correct) / Double(total)
    }

    /// 当前主题配色（视图里也可以直接用 `@Environment(\.pal)`）。
    var pal: Palette { Themes.of(settings.theme) }

    // MARK: - 试卷

    /// 一次塞进多套试卷（导入 / 载入示例用）：整体插到最前面，只触发一次写盘。
    /// 逐套 addPaper 会每套都把整库重新编码一遍，试卷多了就是导入卡顿的来源。
    @discardableResult
    func addPapers(_ ps: [Paper]) -> (added: Int, questions: Int) {
        var seen = Set(paperStore.map(\.id))
        var fresh: [Paper] = []
        var count = 0
        for var p in ps {
            guard !p.questions.isEmpty else { continue }
            // ID 会拼进 WebDAV 云端路径：非法（含 / .. 等）或与现有试卷重复的一律重生成。
            if !Paper.isValidID(p.id) || seen.contains(p.id) { p.id = UUID().uuidString }
            seen.insert(p.id)
            fresh.append(p)
            count += p.questions.count
        }
        guard !fresh.isEmpty else { return (0, 0) }
        papers.insert(contentsOf: fresh, at: 0)
        save()
        return (fresh.count, count)
    }

    func deletePaper(_ id: String) {
        papers.removeAll { $0.id == id }
        let orphan = attempts.values.filter { $0.paperId == id }.flatMap { $0.photos.values.flatMap { $0 } }
        attempts = attempts.filter { $0.value.paperId != id }
        prunePhotos(orphan)
        save()
    }

    /// 全部出现过的科目（来自试卷），用于筛选与归类菜单。
    /// 按试卷库版本号缓存：首页和错题集每次重绘都要用，库没变就直接复用。
    var allSubjects: [String] {
        if subjectsRevision != papersRevision {
            var seen: [String] = []
            for p in paperStore {
                let s = p.subject.trimmingCharacters(in: .whitespaces)
                if !s.isEmpty && !seen.contains(s) { seen.append(s) }
            }
            subjectsCache = seen.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            subjectsRevision = papersRevision
        }
        return subjectsCache
    }

    /// 给试卷归类科目，并联动补全该卷下尚未归类的错题。
    func setPaperSubject(_ paperId: String, _ subject: String) {
        guard let i = papers.firstIndex(where: { $0.id == paperId }) else { return }
        papers[i].subject = subject
        papers[i].updatedAt = Clock.iso()
        for j in wrong.indices where wrong[j].paperId == paperId && wrong[j].subject.isEmpty {
            wrong[j].subject = subject
        }
        save()
    }

    /// AI 同类题归档：找到或新建名为「AI 同类题」的试卷，把新题追加进去。
    func addSimilarQuestions(_ qs: [Question], subject: String = "") -> Paper? {
        guard !qs.isEmpty else { return nil }
        let title = "AI 同类题"
        if let i = papers.firstIndex(where: { $0.title == title }) {
            papers[i].questions.append(contentsOf: qs)
            if papers[i].subject.isEmpty { papers[i].subject = subject }
            papers[i].updatedAt = Clock.iso()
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
        attempts[a.id] = a
        save()
    }

    func deleteAttempt(_ id: String) {
        let orphan: [String] = attempts[id]?.photos.values.flatMap { $0 } ?? []
        attempts.removeValue(forKey: id)
        prunePhotos(orphan)
        save()
    }

    /// 题库界面左滑：清掉这套卷全部已保存进度（练习 + 考试一起）。
    func deleteAttempts(for paperId: String) {
        let orphan = attempts.values.filter { $0.paperId == paperId }.flatMap { $0.photos.values.flatMap { $0 } }
        attempts = attempts.filter { $0.value.paperId != paperId }
        prunePhotos(orphan)
        save()
    }

    /// 记录界面左滑：删除单条作答记录。
    func deleteRecord(_ id: String) {
        let orphan: [String] = records.first(where: { $0.id == id })?.items.flatMap { $0.photos } ?? []
        records.removeAll { $0.id == id }
        prunePhotos(orphan)
        save()
    }

    /// 清理已经没人引用的照片文件。
    ///
    /// 同一张照片既挂在成绩单上又挂在错题上，所以必须先删引用、再统一核对，
    /// 只删彻底没人用的那份；否则删错题时会把成绩单里的照片一起删掉。
    private func prunePhotos(_ names: [String]) {
        guard !names.isEmpty else { return }
        var used = Set<String>()
        for r in records { for it in r.items { used.formUnion(it.photos) } }
        for w in wrong { used.formUnion(w.photos) }
        for a in attempts.values { for v in a.photos.values { used.formUnion(v) } }
        PhotoStore.delete(names.filter { !used.contains($0) })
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
                      paperId: String, paperTitle: String, subject: String = "",
                      photos: [String] = []) -> Bool {
        let key = wrongKey(paperId, q)
        if settings.wrong.dedupe, let i = wrong.firstIndex(where: { $0.key == key }) {
            wrong[i].wrongCount += 1
            wrong[i].userAnswer = userAnswer
            wrong[i].got = r.got
            wrong[i].full = r.full
            wrong[i].lastAt = Clock.iso()
            wrong[i].mastered = false
            // 照片换成这一次作答拍的：上一轮那份要是没别处引用（成绩单 / 进度），顺手清掉。
            let old = wrong[i].photos
            wrong[i].photos = photos
            if old != photos { prunePhotos(old) }
            if wrong[i].subject.isEmpty { wrong[i].subject = subject }
            return false
        }
        let item = WrongItem(key: key, paperId: paperId, paperTitle: paperTitle, question: q,
                             userAnswer: userAnswer, got: r.got, full: r.full, subject: subject,
                             photos: photos)
        wrong.insert(item, at: 0)
        if wrong.count > settings.wrong.maxItems {
            let over = wrong.count - settings.wrong.maxItems
            let dropped = wrong.suffix(over).flatMap { $0.photos }
            wrong.removeLast(over)
            prunePhotos(dropped)
        }
        return true
    }

    /// 交卷：逐题判分（overrides 里是 AI 复核过的结果）、收错题、写记录、清进度。
    /// photos：题目 id → 拍照作答的照片文件名，随记录与错题一起留档（照片文件本身只在本机）。
    func submit(paper: Paper, mode: String, answers: [String: String], startAt: Date, usedSec: Int,
                overrides: [String: GradeResult] = [:], photos: [String: [String]] = [:]) -> ExamRecord {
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
            let shots = photos[q.id] ?? []
            items.append(RecordItem(id: q.id, question: q.question, type: q.type, userAnswer: ua,
                                    answerDisplay: r.answerDisplay, got: r.got, full: r.full,
                                    correct: r.correct, note: r.note,
                                    options: q.options, answer: q.answer, explanation: q.explanation,
                                    photos: shots))
            if settings.wrong.autoCollect && r.correct == false {
                collectWrong(q, ua, r, paperId: paper.id, paperTitle: paper.title, subject: paper.subject,
                             photos: shots)
            }
        }
        let rec = ExamRecord(id: UUID().uuidString, paperId: paper.id, paperTitle: paper.title,
                             mode: mode, startAt: Clock.string(from: startAt), endAt: Clock.string(), usedSec: usedSec,
                             fullScore: full, gotScore: got, autoFull: autoFull, autoGot: autoGot,
                             pending: pending, correctCount: correctCount, wrongCount: wrongCount, items: items,
                             subject: paper.subject)
        attempts.removeValue(forKey: AppStore.attemptId(paper.id, mode))
        records.insert(rec, at: 0)
        if records.count > 60 {
            let over = records.count - 60
            let dropped = records.suffix(over).flatMap { $0.items.flatMap { $0.photos } }
            records.removeLast(over)
            prunePhotos(dropped)
        }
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
        removeWrong(ids: [item.id])
    }

    /// 批量移除错题（错题集多选删除），返回实际移除的条数。
    @discardableResult
    func removeWrong(ids: Set<String>) -> Int {
        guard !ids.isEmpty else { return 0 }
        let gone = wrong.filter { ids.contains($0.id) }
        guard !gone.isEmpty else { return 0 }
        wrong.removeAll { ids.contains($0.id) }
        prunePhotos(gone.flatMap { $0.photos })
        save()
        return gone.count
    }

    /// 清掉全部已掌握的错题，返回清掉的条数。
    @discardableResult
    func clearMastered() -> Int {
        let done = wrong.filter { $0.mastered }
        wrong.removeAll { $0.mastered }
        prunePhotos(done.flatMap { $0.photos })
        save()
        return done.count
    }

    // MARK: - 备份与恢复

    /// 导出整库 JSON（密码与 API Key 不在内）。
    func backupText() -> String {
        let payload = DataPayload(papers: papers, wrong: wrong, records: records, settings: settings,
                                  chats: chats, attempts: attempts)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let d = try? e.encode(payload), let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }

    func restore(_ text: String) -> String {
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
