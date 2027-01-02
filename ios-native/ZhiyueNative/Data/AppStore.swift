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
        // 原地修改走 _modify：papers[i].xxx = … 直接改在 paperStore 上，
        // 不再走「取值 → 修改副本 → 回写」，避免大题库下触发整数组写时复制。
        _modify {
            _ = papersRevision
            yield &paperStore
            papersRevision &+= 1
        }
    }

    /// 错题集本体。与 papers 同样走版本号：错题一变 wrongRevision 就 +1，
    /// 错题集视图模型与未掌握计数按它判断缓存是否过期。
    @ObservationIgnored private var wrongStore: [WrongItem] = []
    /// 错题集每变一次就 +1。
    private(set) var wrongRevision = 0

    var wrong: [WrongItem] {
        get {
            _ = wrongRevision
            return wrongStore
        }
        set {
            wrongStore = newValue
            wrongRevision &+= 1
        }
        _modify {
            _ = wrongRevision
            yield &wrongStore
            wrongRevision &+= 1
        }
    }
    /// 做题记录：一变就顺手重算平均正确率，首页统计卡重绘时不再遍历全部记录。
    var records: [ExamRecord] = [] {
        didSet { recomputeAccuracy(); recordsRevision &+= 1 }
    }
    private(set) var recordsRevision = 0
    var chats: [String: ChatSession] = [:]
    var attempts: [String: Attempt] = [:]
    var settings = Settings()
    /// 独立学习数据层（收藏 / 笔记 / 难度 / 专题 / 复习 / 每日计划）。
    var study = StudyData()
    /// 学习数据每变一次 +1，搜索索引、专题统计、复习队列等缓存靠它判断过期。
    private(set) var studyRevision = 0
    func touchStudy() { studyRevision &+= 1 }

    // MARK: 1.6.0 扩展数据
    var assets = AssetIndex()
    var knowledge = KnowledgeData()
    var aiAnalyses: [WrongAnswerAnalysis] = []
    var examPlans = ExamPlanData()
    var notifications = NotificationPrefs.defaults()
    var questionMerges: [String: QuestionMerge] = [:]
    var importTemplates: [String: [String: String]] = [:]
    /// 完整备份历史（仅本机，不进 data.json / 云同步）。
    var backupHistory: [BackupRecord] = []
    /// 最近一次本地备份/恢复提示。
    var backupNotice = ""

    // MARK: - 界面状态

    /// 底部提示条的内容；nil = 不显示。
    var toastMsg: String?
    /// 每次弹提示自增：同文案重复弹也能触发观察与涟漪，旧延时任务不会清掉新提示。
    private(set) var toastSeq = 0
    @ObservationIgnored private var toastToken = 0
    /// 需要收起标签栏的页面（练习 / 考试 / AI 对话）各自持有一份标识。
    /// 用集合而不是一个布尔：页面叠着进出时（练习页上再弹 AI 对话），后来那页离开时
    /// 不会把标签栏提前放回来。
    /// 多窗口按窗口隔离：每个窗口只响应自己窗口里页面提出的收起申请。
    private var tabBarHiders: [String: Set<String>] = [:]
    /// 默认（单窗口）标签栏收起状态。
    var tabBarHidden: Bool { !(tabBarHiders["main"] ?? []).isEmpty }
    /// 指定窗口是否收起标签栏。
    func tabBarHidden(for window: String) -> Bool { !(tabBarHiders[window] ?? []).isEmpty }
    func hideTabBar(_ owner: String, window: String = "main") {
        tabBarHiders[window, default: []].insert(owner)
    }
    func showTabBar(_ owner: String, window: String = "main") {
        tabBarHiders[window, default: []].remove(owner)
        if tabBarHiders[window]?.isEmpty == true { tabBarHiders.removeValue(forKey: window) }
    }
    /// 正在同步 / 测试连接。
    var busy = false
    /// 最近一次同步的明细（设置页展示）。
    var syncReport = ""
    /// 启动时数据文件解析失败等需要用户知晓的提示（设置页常驻展示，避免 toast 一闪而过）。
    var loadNotice = ""
    /// 最近一次写盘失败的原因；写入成功后自动清空，不再静默吞错。
    var saveError: String?
    /// 备份 / 恢复 / 云同步互斥锁：任意时刻只允许一个全量数据操作（094）。
    var dataBusy = false

    /// 原文件无法留档时置位，防止后续保存把仅存的数据覆盖掉。
    @ObservationIgnored private var saveLocked = false
    /// 写盘走后台串行队列：主线程只做值快照，输入 / 交卷不再卡顿。
    @ObservationIgnored private let saveQueue = DispatchQueue(label: "com.zhiyue.tiku.save", qos: .utility)
    /// 已有一次写盘在排队 / 进行中。
    @ObservationIgnored private var saveRunning = false
    /// 写盘期间又攒了新的改动：这一轮写完立刻再排一次。
    @ObservationIgnored private var saveDirty = false
    /// 等待下一次写盘真正落盘结果的调用方（F-053：设置保存提示不再靠固定 sleep 猜测）。
    @ObservationIgnored private var saveWaiters: [CheckedContinuation<String?, Never>] = []

    /// 派生数据缓存（科目列表 / 题目总数 / 试卷 ID 索引），按 papersRevision 判断是否过期。
    @ObservationIgnored private var subjectsCache: [String] = []
    @ObservationIgnored private var subjectsRevision = -1
    @ObservationIgnored private var questionCountCache = 0
    @ObservationIgnored private var questionCountRevision = -1
    @ObservationIgnored private var paperIndexCache: [String: Int] = [:]
    @ObservationIgnored private var paperIndexRevision = -1
    /// 未掌握错题数缓存，按 wrongRevision 判断是否过期。
    @ObservationIgnored private var unmasteredCache = 0
    @ObservationIgnored private var unmasteredRevision = -1
    /// 全局搜索 / 筛选索引缓存：列表卡片、专题详情、报告、组卷都复用同一份，避免重复全量扫描。
    @ObservationIgnored private var searchItemsCache: [QuestionSearchItem] = []
    @ObservationIgnored private var searchItemsKey = ""

    /// 数据被整体替换（恢复备份 / 云同步合并 / 重新加载）时自增：已打开的答题页据此停止写回旧快照。
    var dataGeneration = 0
    /// 启动数据正在后台读取 / 解码；完成前不写盘，避免用空库覆盖 data.json。
    private(set) var isLoading = true
    @ObservationIgnored private var saveAfterLoad = false

    // MARK: - 目录

    static var dir: URL { DataFile.directory }

    // MARK: - 存储

    /// 权威主存储后端：SQLite（GRDB）；只有数据库损坏且旧 JSON 可用时才回退旧后端。
    @ObservationIgnored private var backend: PayloadBackend?
    /// 当前存储名称（设置页「数据与存储」展示）。
    private(set) var storageLabel = "SQLite"
    /// 最近一次 JSON→SQLite 迁移报告（诊断用）。
    private(set) var migrationReport: MigrationReport?
    /// 已就绪的仓储集合（数据库后端时非 nil）：新页面 / 用例通过协议读取数据，不直接碰数据库。
    private(set) var repositories: AppRepositories?

    // MARK: - 生命周期

    init() {
        // 打开数据库 / 迁移 / 加载全部在后台，完成后一次性回主线程更新界面。
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Self.readDataFromDisk()
            guard let self else { return }
            await self.applyLoaded(result)
        }
    }

    /// 后台加载结果：成功时为 payload，解析失败时为留档说明 / 是否锁写。
    private struct LoadResult: Sendable {
        var backend: PayloadBackend
        var payload: DataPayload?
        var brokenNote: String?
        var locked = false
        var migration: MigrationReport?
        var usedDatabase = true
    }

    private nonisolated static func readDataFromDisk() -> LoadResult {
        let boot = StoreLauncher.boot()
        return LoadResult(backend: boot.backend, payload: boot.payload, brokenNote: boot.brokenNote,
                          locked: boot.locked, migration: boot.migration, usedDatabase: boot.usedDatabase)
    }

    /// 回到主线程一次性应用后台加载结果，再做旧数据迁移与首次示例题库写入。
    private func applyLoaded(_ r: LoadResult) {
        backend = r.backend
        storageLabel = r.backend.label
        migrationReport = r.migration
        if let grdb = r.backend as? GRDBPayloadBackend {
            repositories = .grdb(grdb.db)
        } else {
            repositories = nil
        }
        if !r.usedDatabase {
            loadNotice = "当前使用兼容 JSON 模式存储：本地数据库暂不可用，数据仍完整保存在 data.json。"
        }
        if let p = r.payload {
            paperStore = p.papers
            papersRevision &+= 1
            wrongStore = p.wrong
            wrongRevision &+= 1
            records = p.records
            chats = p.chats
            attempts = p.attempts
            settings = p.settings
            study = p.study
            studyRevision &+= 1
            assets = p.assets
            knowledge = p.knowledge
            aiAnalyses = p.aiAnalyses
            examPlans = p.examPlans
            notifications = p.notifications
            questionMerges = p.questionMerges
            importTemplates = p.importTemplates
        }
        ensureDefaultCollections()
        ensureDefaultNotifications()
        refreshExamPlanStatuses()
        AssetStore.setIndex(assets.items)
        loadBackupHistory()
        if r.locked { saveLocked = true }
        isLoading = false
        dataGeneration &+= 1
        // 旧版把 WebDAV 密码明文写在 data.json 里：搬进钥匙串并清掉内存值。
        if !settings.sync.davPass.isEmpty {
            SecretStore.webdavPassword = settings.sync.davPass
            settings.sync.davPass = ""
            save()
        }
        if !FileManager.default.fileExists(atPath: DataFile.seededFlagURL.path) {
            if paperStore.isEmpty && r.brokenNote == nil {
                paperStore = SampleBank.papers()
                papersRevision &+= 1
            }
            try? "1".write(to: DataFile.seededFlagURL, atomically: true, encoding: .utf8)
            save()
        }
        let quarantined = paperStore.reduce(0) { $0 + $1.quarantinedQuestions.count }
        if quarantined > 0 {
            let msg = "有 " + String(quarantined) + " 道题目无法识别或已损坏，已原样保留（导出备份不会丢失）。"
            loadNotice = msg
            toast(msg)
        }
        if let note = r.brokenNote {
            let broken = note + "。可在「设置 → 从备份文件恢复」找回；恢复前请不要再录入新题目。"
            loadNotice = loadNotice.isEmpty ? broken : loadNotice + " " + broken
            toast(broken)
        }
        if saveAfterLoad {
            saveAfterLoad = false
            save()
        }
    }

    /// 快照 + 后台串行写盘：编码与落盘都不占主线程。
    ///
    /// 合并写盘：同一时刻只允许一次编码在跑，这期间再来的改动只记一个「脏」，
    /// 这一轮写完立刻再排一次。试卷多了以后整库编码很贵，导入几百套卷时每套都排一次，
    /// 会把后台队列堆满、内存一路涨，界面跟着卡。
    func save() {
        guard !saveLocked else { return }
        // 启动加载还没回来：先记一笔，加载完再写，绝不能用空库覆盖磁盘上的数据。
        guard !isLoading else { saveAfterLoad = true; return }
        if saveRunning {
            saveDirty = true
            return
        }
        saveRunning = true
        saveDirty = false
        let payload = DataPayload(papers: paperStore, wrong: wrong, records: records, settings: settings,
                                  chats: chats, attempts: attempts, study: study, assets: assets,
                                  knowledge: knowledge, aiAnalyses: aiAnalyses, examPlans: examPlans,
                                  notifications: notifications, questionMerges: questionMerges,
                                  importTemplates: importTemplates)
        let revisions: [String: Int] = [
            PayloadRevisionKey.papers: papersRevision,
            PayloadRevisionKey.wrong: wrongRevision,
            PayloadRevisionKey.records: recordsRevision
        ]
        let backend = self.backend
        WidgetBridge.update(store: self)
        NotificationScheduler.refreshThrottled(store: self)
        saveQueue.async { [weak self] in
            var failure: String?
            do {
                guard let backend else { throw PersistenceError.writeFailed("本地存储尚未就绪") }
                try backend.save(payload, revisions: revisions)
            } catch {
                failure = error.localizedDescription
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
                if me.saveDirty {
                    me.save()
                } else {
                    // 没有后续写盘了：唤醒等待落盘结果的调用方（成功返回 nil，失败返回原因）
                    let waiters = me.saveWaiters
                    me.saveWaiters.removeAll()
                    let err = failure.map { "保存失败：" + $0 }
                    for w in waiters { w.resume(returning: err) }
                }
            }
        }
    }

    /// 发起保存并等待本次（含排队中的后续）写盘真正完成；返回 nil 表示成功，否则为失败原因（F-053）。
    func saveAndWait() async -> String? {
        if saveLocked { return "数据写入已暂停，请先处理损坏的 data.json" }
        save()
        return await withCheckedContinuation { cont in
            saveWaiters.append(cont)
            // 极端兜底：若 save() 因 isLoading 只排了队，等加载完成触发的 save() 完成时会正常唤醒 waiter。
        }
    }

    /// 底部提示条：2.4 秒后自动收起；用 token 防止旧延时任务清掉后弹的新提示。
    func toast(_ msg: String, window: String? = nil) {
        toastToken &+= 1
        let token = toastToken
        toastSeq &+= 1
        toastMsg = msg
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard let self, self.toastToken == token else { return }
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
    var unmastered: Int {
        if unmasteredRevision != wrongRevision {
            unmasteredCache = wrongStore.reduce(0) { $0 + ($1.mastered ? 0 : 1) }
            unmasteredRevision = wrongRevision
        }
        return unmasteredCache
    }

    /// 试卷 ID → 下标（按 papersRevision 缓存）：替换 firstIndex(where:) 的整表扫描。
    func indexOfPaper(_ id: String) -> Int? {
        if paperIndexRevision != papersRevision {
            var map: [String: Int] = [:]
            map.reserveCapacity(paperStore.count)
            for (i, p) in paperStore.enumerated() where map[p.id] == nil { map[p.id] = i }
            paperIndexCache = map
            paperIndexRevision = papersRevision
        }
        return paperIndexCache[id]
    }

    /// 全部记录里的题目正确率：records 变化时重算，读的时候直接取缓存。
    private(set) var accuracy: Double = 0

    private func recomputeAccuracy() {
        // 待人工批阅（correct == nil）的题不计入分母，与报告 / 题型统计口径一致（A21）。
        let total = records.reduce(0) { $0 + $1.items.filter { $0.correct != nil }.count }
        guard total > 0 else { accuracy = 0; return }
        let correct = records.reduce(0) { $0 + $1.correctCount }
        accuracy = Double(correct) / Double(total)
    }

    /// 当前主题配色（视图里也可以直接用 `@Environment(\.pal)`）。
    var pal: Palette { Themes.of(settings.theme) }

    // MARK: - 搜索索引缓存

    private var searchCacheKey: String {
        String(papersRevision) + "|" + String(wrongRevision) + "|" + String(studyRevision)
            + "|" + String(recordsRevision)
    }

    /// 全库搜索 / 筛选索引（按版本号缓存）。调用方不要重复 build。
    func searchItems() -> [QuestionSearchItem] {
        let key = searchCacheKey
        if searchItemsKey != key {
            searchItemsCache = QuestionSearchEngine.build(papers: paperStore, study: study,
                                                         wrong: wrongStore, records: records)
            searchItemsKey = key
        }
        return searchItemsCache
    }

    /// 后台线程重建搜索索引，完成后回主线程更新缓存并返回，避免大题库阻塞界面。
    func searchItemsAsync() async -> [QuestionSearchItem] {
        let key = searchCacheKey
        if searchItemsKey == key { return searchItemsCache }
        let papers = paperStore
        let study = study
        let wrong = wrongStore
        let records = records
        let built = await Task.detached(priority: .userInitiated) {
            QuestionSearchEngine.build(papers: papers, study: study, wrong: wrong, records: records)
        }.value
        if searchCacheKey == key {
            searchItemsCache = built
            searchItemsKey = key
        }
        return built
    }

    /// 使搜索缓存立即失效（数据版本号已覆盖绝大多数场景，导出/恢复后兜底）。
    func invalidateSearchCache() { searchItemsKey = "" }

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
        // 删除前先取出该卷题号，用于同步清理对应的学习数据（058 / 153）。
        let removed = paperStore.first(where: { $0.id == id })
        papers.removeAll { $0.id == id }
        let orphan = attempts.values.filter { $0.paperId == id }.flatMap { $0.photos.values.flatMap { $0 } }
        attempts = attempts.filter { $0.value.paperId != id }
        prunePhotos(orphan)
        if let p = removed {
            cleanupStudyForDeletedPaper(p)
        }
        save()
    }

    /// 清理已删除试卷相关的个人学习数据，避免收藏 / 笔记 / 复习 / 知识点关联成为不可见孤儿。
    private func cleanupStudyForDeletedPaper(_ paper: Paper) {
        let refs = Set(paper.questions.map { QuestionRef.make(paper.id, $0.id) })
        if refs.isEmpty { return }
        var changed = false
        for r in refs {
            let resolved = resolveRef(r)
            if study.userQuestionStates.removeValue(forKey: r) != nil { changed = true }
            if resolved != r, study.userQuestionStates.removeValue(forKey: resolved) != nil { changed = true }
            if study.reviewStates.removeValue(forKey: r) != nil { changed = true }
            if resolved != r, study.reviewStates.removeValue(forKey: resolved) != nil { changed = true }
            if knowledge.links.removeValue(forKey: r) != nil { changed = true }
            if resolved != r, knowledge.links.removeValue(forKey: resolved) != nil { changed = true }
        }
        if study.reviewEvents.contains(where: { refs.contains($0.questionRef) }) {
            study.reviewEvents.removeAll { refs.contains($0.questionRef) }
            changed = true
        }
        let keys = study.collectionItems.filter {
            refs.contains($0.value.questionRef) && $0.value.deletedAt == nil
        }.map(\.key)
        for k in keys {
            study.collectionItems.removeValue(forKey: k)
            changed = true
        }
        if changed { touchStudy() }
    }

    /// 载入内置示例题库：已存在的示例卷不重复添加，避免多次点击生成重复题库（144）。
    @discardableResult
    func loadSampleBankIfNeeded() -> Int {
        let samples = SampleBank.papers()
        let existing = Set(paperStore.map(\.id))
        let missing = samples.filter { !existing.contains($0.id) }
        guard !missing.isEmpty else { return 0 }
        let added = addPapers(missing)
        return added.added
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
        guard let i = indexOfPaper(paperId) else { return }
        let now = Clock.iso()
        var p = paperStore[i]
        p.subject = subject
        p.updatedAt = now
        papers[i] = p
        // 联动补全该卷下尚未归类的错题；科目变了也算错题被修改，同步要看 updatedAt。
        var changed = false
        for j in wrongStore.indices where wrongStore[j].paperId == paperId && wrongStore[j].subject.isEmpty {
            wrongStore[j].subject = subject
            wrongStore[j].updatedAt = now
            changed = true
        }
        if changed { wrongRevision &+= 1 }
        save()
    }

    /// AI 同类题归档：找到或新建名为「AI 同类题」的试卷，把新题追加进去。
    func addSimilarQuestions(_ qs: [Question], subject: String = "") -> Paper? {
        guard !qs.isEmpty else { return nil }
        let title = "AI 同类题"
        if let i = paperStore.firstIndex(where: { $0.title == title }) {
            var p = paperStore[i]
            p.questions.append(contentsOf: qs)
            if p.subject.isEmpty { p.subject = subject }
            p.updatedAt = Clock.iso()
            papers[i] = p
            save()
            return p
        }
        let p = Paper(title: title, subject: subject, duration: max(5, qs.count * 2),
                      summary: "AI 依据错题 / 难题生成", questions: qs)
        papers.insert(p, at: 0)
        save()
        return p
    }

    // MARK: - 作答进度（保存后继续作答）

    static func attemptId(_ paperId: String, _ mode: String) -> String { paperId + "|" + mode }

    /// 同一试卷同一模式可能被多个窗口各自保存进度：取最近保存的一份用于续答。
    func attempt(_ paperId: String, _ mode: String) -> Attempt? {
        attempts.values
            .filter { $0.paperId == paperId && $0.mode == mode }
            .max { $0.savedAt < $1.savedAt }
    }

    /// 新建一个本窗口专属的进度 ID：多窗口同时答同一试卷时互不覆盖。
    func newAttemptId(_ paperId: String, _ mode: String) -> String {
        AppStore.attemptId(paperId, mode) + "|" + UUID().uuidString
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
        let out = collectWrongBatch([WrongEntry(paperId: paperId, paperTitle: paperTitle, subject: subject,
                                                question: q, originQuestionId: q.id,
                                                userAnswer: userAnswer, r: r, photos: photos)])
        return out.added > 0
    }

    /// 交卷待收错题的一条：保留原始 paperId / questionId，生成的临时练习卷也能合并回原错题。
    private struct WrongEntry {
        var paperId: String
        var paperTitle: String
        var subject: String
        var question: Question
        var originQuestionId: String
        var userAnswer: String
        var r: GradeResult
        var photos: [String]
    }

    /// 批量收错题：先用 key → 下标哈希索引（O(W)）判断重复，新题先放进临时数组，
    /// 全部处理完再一次性插入头部、按上限裁剪并清理孤儿照片。
    /// 把交卷去重从 O(Q×W) 降到 O(Q+W)，也避免每道新题都往数组头部搬一次元素。
    @discardableResult
    private func collectWrongBatch(_ entries: [WrongEntry]) -> (added: Int, merged: Int) {
        guard !entries.isEmpty else { return (0, 0) }
        let now = Clock.iso()
        let dedupe = settings.wrong.dedupe
        var indexByKey: [String: Int] = [:]
        if dedupe {
            indexByKey.reserveCapacity(wrongStore.count)
            for (i, w) in wrongStore.enumerated() where indexByKey[w.key] == nil { indexByKey[w.key] = i }
        }
        var pending: [WrongItem] = []
        var pendingByKey: [String: Int] = [:]
        var orphan: [String] = []
        var added = 0
        var merged = 0
        var dirty = false
        for e in entries {
            var originQ = e.question
            originQ.id = e.originQuestionId
            let key = wrongKey(e.paperId, originQ)
            if dedupe, let i = indexByKey[key] {
                wrongStore[i].wrongCount += 1
                wrongStore[i].userAnswer = e.userAnswer
                wrongStore[i].got = e.r.got
                wrongStore[i].full = e.r.full
                wrongStore[i].lastAt = now
                wrongStore[i].updatedAt = now
                wrongStore[i].mastered = false
                // 照片换成这一次作答拍的：上一轮那份要是没别处引用（成绩单 / 进度），最后统一清掉。
                let old = wrongStore[i].photos
                wrongStore[i].photos = e.photos
                if old != e.photos { orphan.append(contentsOf: old) }
                if wrongStore[i].subject.isEmpty { wrongStore[i].subject = e.subject }
                merged += 1
                dirty = true
            } else if dedupe, let j = pendingByKey[key] {
                // 同一份卷子里重复出现同一道错题：合并到待插入的那条上，不产生重复条目。
                pending[j].wrongCount += 1
                pending[j].userAnswer = e.userAnswer
                pending[j].got = e.r.got
                pending[j].full = e.r.full
                pending[j].lastAt = now
                pending[j].updatedAt = now
                pending[j].mastered = false
                let old = pending[j].photos
                pending[j].photos = e.photos
                if old != e.photos { orphan.append(contentsOf: old) }
                if pending[j].subject.isEmpty { pending[j].subject = e.subject }
                merged += 1
                dirty = true
            } else {
                let item = WrongItem(key: key, paperId: e.paperId, paperTitle: e.paperTitle,
                                     question: originQ, userAnswer: e.userAnswer,
                                     got: e.r.got, full: e.r.full,
                                     firstAt: now, lastAt: now, updatedAt: now,
                                     subject: e.subject, photos: e.photos)
                if dedupe { pendingByKey[key] = pending.count }
                pending.append(item)
                added += 1
                dirty = true
            }
        }
        if !pending.isEmpty {
            // 逐条 insert(at: 0) 的最终顺序是后处理的排在前面，这里一次插入等价结果。
            wrongStore.insert(contentsOf: pending.reversed(), at: 0)
        }
        let limit = max(1, settings.wrong.maxItems)
        if wrongStore.count > limit {
            let over = wrongStore.count - limit
            orphan.append(contentsOf: wrongStore.suffix(over).flatMap { $0.photos })
            wrongStore.removeLast(over)
            dirty = true
        }
        if dirty { wrongRevision &+= 1 }
        if !orphan.isEmpty { prunePhotos(orphan) }
        return (added, merged)
    }

    /// 交卷：逐题判分（overrides 里是 AI 复核过的结果，preGraded 是后台预先算好的本地判分）、
    /// 批量收错题、写记录、更新每日学习统计、清进度。
    /// photos：题目 id → 拍照作答的照片文件名，随记录与错题一起留档（照片文件本身只在本机）。
    /// source：练习来源；临时练习卷的 questionRefs 与 paper.questions 一一对应，用于还原原始 paperId / questionId。
    func submit(paper: Paper, mode: String, answers: [String: String], startAt: Date, usedSec: Int,
                overrides: [String: GradeResult] = [:], photos: [String: [String]] = [:],
                preGraded: [String: GradeResult] = [:], source: PracticeSource? = nil,
                attemptId: String? = nil, runInputs: [String: String] = [:],
                handwritingDraft: Data? = nil, handwritingAnswer: Data? = nil) -> ExamRecord {
        let grader = Grader(settings.grading)
        var items: [RecordItem] = []
        var wrongEntries: [WrongEntry] = []
        var got = 0.0
        var full = 0.0
        var autoGot = 0.0
        var autoFull = 0.0
        var correctCount = 0
        var wrongCount = 0
        var pending = 0
        let autoCollect = settings.wrong.autoCollect
        let sourceRefs = source?.questionRefs ?? []
        var dailyRefs: [String] = []

        for (idx, q) in paper.questions.enumerated() {
            let ua = answers[q.id] ?? ""
            let r = overrides[q.id] ?? preGraded[q.id] ?? grader.grade(q, ua)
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
            let ref = idx < sourceRefs.count ? sourceRefs[idx] : QuestionRef.make(paper.id, q.id)
            dailyRefs.append(ref)
            let input = runInputs[q.id] ?? ""
            items.append(RecordItem(id: q.id, question: q.question, type: q.type, userAnswer: ua,
                                    answerDisplay: r.answerDisplay, got: r.got, full: r.full,
                                    correct: r.correct, note: r.note,
                                    options: q.options, answer: q.answer, explanation: q.explanation,
                                    photos: shots, runInputs: input.isEmpty ? [:] : [q.id: input]))
            if autoCollect && r.correct == false {
                let parsed = QuestionRef.parse(ref)
                let originPaperId = parsed?.paperId ?? paper.id
                let originQid = parsed?.questionId ?? q.id
                let orig = indexOfPaper(originPaperId).map { paperStore[$0] }
                let pTitle = orig?.title ?? paper.title
                let pSubject = (orig?.subject.isEmpty == false ? orig!.subject : paper.subject)
                wrongEntries.append(WrongEntry(paperId: originPaperId, paperTitle: pTitle, subject: pSubject,
                                               question: q, originQuestionId: originQid,
                                               userAnswer: ua, r: r, photos: shots))
            }
        }
        if !wrongEntries.isEmpty {
            collectWrongBatch(wrongEntries)
        }
        recordDailyPractice(refs: dailyRefs, usedSec: usedSec)
        let rec = ExamRecord(id: UUID().uuidString, paperId: paper.id, paperTitle: paper.title,
                             mode: mode, startAt: Clock.string(from: startAt), endAt: Clock.string(), usedSec: usedSec,
                             fullScore: full, gotScore: got, autoFull: autoFull, autoGot: autoGot,
                             pending: pending, correctCount: correctCount, wrongCount: wrongCount, items: items,
                             subject: paper.subject, source: source,
                             handwritingDraft: handwritingDraft, handwritingAnswer: handwritingAnswer)
        // 只删除本次提交所用的那一份进度；其他窗口另行保存的同卷进度不受影响。
        if let attemptId { attempts.removeValue(forKey: attemptId) }
        else { attempts.removeValue(forKey: AppStore.attemptId(paper.id, mode)) }
        records.insert(rec, at: 0)
        save()
        return rec
    }

    // MARK: - AI 会话

    /// 历史遗留上限（保留常量避免调用方编译失败）；1.6.1 起不再静默裁剪会话与消息。
    static let chatKeep = 60
    static let chatMaxMsgs = 40

    /// 会话 key：有试卷 ID 时带上 paperId，避免不同试卷同题号串线；
    /// 无试卷上下文时退回「题号·题干前 40 字」兼容旧会话。
    static func aiChatKey(_ q: Question, paperId: String = "") -> String {
        let head = q.question.components(separatedBy: .whitespacesAndNewlines).joined()
        let suffix = String(head.prefix(40))
        if !paperId.isEmpty { return paperId + ":" + q.id + "·" + suffix }
        return q.id + "·" + suffix
    }

    /// 全部 AI 会话（题目讲解 + 自由会话），按最近更新排序；默认不含已归档。
    func sessions(includeArchived: Bool = false) -> [ChatSession] {
        chats.values
            .filter { includeArchived || !$0.archived }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var sessions: [ChatSession] { sessions(includeArchived: false) }

    /// 重命名会话（自由会话与题目会话都可用）。
    func renameChat(_ key: String, title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, var s = chats[key] else { return }
        s.title = t
        s.updatedAt = Clock.iso()
        chats[key] = s
        save()
    }

    /// 归档 / 取消归档会话：不删除聊天记录。
    func archiveChat(_ key: String, _ archived: Bool) {
        guard var s = chats[key] else { return }
        s.archived = archived
        s.updatedAt = Clock.iso()
        chats[key] = s
        save()
    }

    func chatTurns(_ key: String) -> [AIChatMessage] {
        chats[key]?.turns ?? []
    }

    /// 已聊过几轮（按 assistant 条数算）。
    func chatRoundCount(_ key: String) -> Int {
        (chats[key]?.turns ?? []).filter { $0.role == "assistant" }.count
    }

    /// 保存会话。题目会话传 kind:"question" + title / question 快照；自由会话传 kind:"free"。
    /// 不再静默截断消息条数或删除旧会话：长对话与全部历史都保留，由用户自行删除 / 归档。
    func saveChat(_ key: String, _ turns: [AIChatMessage], kind: String? = nil,
                  title: String? = nil, question: Question? = nil) {
        let keep = turns.filter { $0.role == "user" || $0.role == "assistant" }
        let now = Clock.iso()
        if var s = chats[key] {
            s.turns = keep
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
                                     turns: keep,
                                     createdAt: now,
                                     updatedAt: now)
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
        if let i = wrongStore.firstIndex(where: { $0.id == item.id }) {
            wrongStore[i].mastered.toggle()
            // 掌握状态也是「错题被修改」：更新 updatedAt，云同步才能把这次操作传出去。
            wrongStore[i].updatedAt = Clock.iso()
            wrongRevision &+= 1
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

    /// 资源文件 → base64（JSON 备份内嵌图片，A69）。
    func assetBlobMap() -> [String: String] {
        var out: [String: String] = [:]
        for meta in assets.items where AssetStore.isValidRelativePath(meta.path) {
            guard let d = AssetStore.read(relativePath: meta.path), !d.isEmpty else { continue }
            out[meta.assetId] = d.base64EncodedString()
        }
        return out
    }

    /// 把 JSON 备份里的 base64 资源写回本机；返回失败数量。
    @discardableResult
    func restoreAssetBlobs(_ blobs: [String: String]) -> Int {
        var failed = 0
        for meta in assets.items where AssetStore.isValidRelativePath(meta.path) {
            guard let b64 = blobs[meta.assetId], let d = Data(base64Encoded: b64), !d.isEmpty else { continue }
            if !AssetStore.write(data: d, relativePath: meta.path) { failed += 1 }
            if !meta.originalName.isEmpty, let u = PhotoStore.url(meta.originalName) {
                do { try d.write(to: u, options: .atomic) } catch { failed += 1 }
            }
        }
        AssetStore.setIndex(assets.items)
        return failed
    }

    /// 导出整库 JSON（密码与 API Key 不在内）。
    func backupText() -> String {
        let payload = DataPayload(papers: papers, wrong: wrong, records: records, settings: settings,
                                  chats: chats, attempts: attempts, study: study, assets: assets,
                                  knowledge: knowledge, aiAnalyses: aiAnalyses, examPlans: examPlans,
                                  notifications: notifications, questionMerges: questionMerges,
                                  importTemplates: importTemplates, assetBlobs: assetBlobMap())
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let d = try? e.encode(payload), let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }

    /// 后台编码整库 JSON（145）：避免导出时主线程构建大文本；同时携带全部资源 blob（F-012）。
    func backupTextAsync() async -> String {
        let papersSnap = paperStore
        let wrongSnap = wrong
        let recordsSnap = records
        let settingsSnap = settings
        let chatsSnap = chats
        let attemptsSnap = attempts
        let studySnap = study
        let assetsSnap = assets
        let knowledgeSnap = knowledge
        let aiAnalysesSnap = aiAnalyses
        let examPlansSnap = examPlans
        let notificationsSnap = notifications
        let questionMergesSnap = questionMerges
        let importTemplatesSnap = importTemplates
        return await Task.detached(priority: .userInitiated) {
            // 与同步 backupText() 保持同一份完整 payload：后台线程收集资源文件，不阻塞主线程
            var blobs: [String: String] = [:]
            for meta in assetsSnap.items where AssetStore.isValidRelativePath(meta.path) {
                guard let d = AssetStore.read(relativePath: meta.path), !d.isEmpty else { continue }
                blobs[meta.assetId] = d.base64EncodedString()
            }
            let payload = DataPayload(papers: papersSnap, wrong: wrongSnap, records: recordsSnap, settings: settingsSnap,
                                      chats: chatsSnap, attempts: attemptsSnap, study: studySnap, assets: assetsSnap,
                                      knowledge: knowledgeSnap, aiAnalyses: aiAnalysesSnap, examPlans: examPlansSnap,
                                      notifications: notificationsSnap, questionMerges: questionMergesSnap,
                                      importTemplates: importTemplatesSnap, assetBlobs: blobs)
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            guard let d = try? e.encode(payload), let s = String(data: d, encoding: .utf8) else { return "{}" }
            return s
        }.value
    }

    /// JSON 恢复：后台解码，主线程一次性替换（095）。
    func restoreAsync(_ text: String) async -> String {
        let decoded: DataPayload? = await Task.detached(priority: .userInitiated) {
            guard let d = text.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(DataPayload.self, from: d)
        }.value
        guard let p = decoded else {
            return "备份格式不对：需要本 App 导出的 JSON（含 papers / wrong / records / settings）"
        }
        papers = p.papers
        wrong = p.wrong
        records = p.records
        chats = p.chats
        attempts = p.attempts
        settings = p.settings
        study = p.study
        studyRevision &+= 1
        assets = p.assets
        knowledge = p.knowledge
        aiAnalyses = p.aiAnalyses
        examPlans = p.examPlans
        notifications = p.notifications
        questionMerges = p.questionMerges
        importTemplates = p.importTemplates
        ensureDefaultCollections()
        ensureDefaultNotifications()
        refreshExamPlanStatuses()
        AssetStore.setIndex(assets.items)
        let failedAssets = restoreAssetBlobs(p.assetBlobs)
        invalidateSearchCache()
        if !settings.sync.davPass.isEmpty {
            SecretStore.webdavPassword = settings.sync.davPass
            settings.sync.davPass = ""
        }
        dataGeneration &+= 1
        save()
        return "已恢复 " + String(papers.count) + " 套试卷、" + String(wrong.count) + " 条错题、" + String(records.count) + " 条记录"
            + (failedAssets > 0 ? "（" + String(failedAssets) + " 个资源写入失败）" : "")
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
        study = p.study
        studyRevision &+= 1
        assets = p.assets
        knowledge = p.knowledge
        aiAnalyses = p.aiAnalyses
        examPlans = p.examPlans
        notifications = p.notifications
        questionMerges = p.questionMerges
        importTemplates = p.importTemplates
        ensureDefaultCollections()
        ensureDefaultNotifications()
        refreshExamPlanStatuses()
        AssetStore.setIndex(assets.items)
        let failedAssets = restoreAssetBlobs(p.assetBlobs)
        invalidateSearchCache()
        if !settings.sync.davPass.isEmpty {
            SecretStore.webdavPassword = settings.sync.davPass
            settings.sync.davPass = ""
        }
        dataGeneration &+= 1
        save()
        return "已恢复 " + String(papers.count) + " 套试卷、" + String(wrong.count) + " 条错题、" + String(records.count) + " 条记录"
            + (failedAssets > 0 ? "（" + String(failedAssets) + " 个资源写入失败）" : "")
    }
}
