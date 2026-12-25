import Foundation

/// 题库首页的视图模型：筛选、载入示例、删除试卷、清作答进度、设置科目。
/// 读写 AppStore 的动作全部收在这里，视图只负责摆放与绑定。
@MainActor
@Observable
final class HomeViewModel {
    private let store: AppStore

    /// 试卷科目筛选；"" = 全部。
    var subjectFilter = ""

    /// 一套卷的派生数据：题数、满分、题型分布。
    /// 列表里每一行都要用，整套卷的题目只遍历一次，结果缓存到题库下次变动。
    struct TypeCount: Identifiable {
        let type: QType
        let count: Int
        var id: String { type.rawValue }
    }

    struct PaperMeta {
        var count: Int
        var totalScore: Double
        var types: [TypeCount]
    }

    @ObservationIgnored private var metaRevision = -1
    @ObservationIgnored private var metaCache: [String: PaperMeta] = [:]
    @ObservationIgnored private var listRevision = -1
    @ObservationIgnored private var listSubject = "\u{0}"
    @ObservationIgnored private var listCache: [Paper] = []

    init(store: AppStore) {
        self.store = store
    }

    // MARK: - 读取

    var papers: [Paper] { store.papers }

    /// 全部出现过的科目（来自试卷），筛选胶囊用。
    var subjects: [String] { store.allSubjects }

    /// 当前筛选下的试卷：科目被删光后自然落空，界面给出「该科目下暂无试卷」。
    /// 题库和筛选都没变就复用上一次的结果，列表每次重绘不用把几百套卷重新过滤一遍。
    var filteredPapers: [Paper] {
        if listRevision != store.papersRevision || listSubject != subjectFilter {
            listRevision = store.papersRevision
            listSubject = subjectFilter
            listCache = subjectFilter.isEmpty ? store.papers : store.papers.filter { $0.subject == subjectFilter }
        }
        return listCache
    }

    /// 这套卷的题数 / 满分 / 题型分布。
    func meta(for paper: Paper) -> PaperMeta {
        if metaRevision != store.papersRevision {
            metaRevision = store.papersRevision
            metaCache = [:]
        }
        if let m = metaCache[paper.id] { return m }
        var counts: [QType: Int] = [:]
        var total = 0.0
        for q in paper.questions {
            counts[q.type, default: 0] += 1
            total += q.score > 0 ? q.score : 5
        }
        let m = PaperMeta(count: paper.questions.count, totalScore: total,
                          types: QType.allCases.compactMap { t in
                              counts[t].map { TypeCount(type: t, count: $0) }
                          })
        metaCache[paper.id] = m
        return m
    }

    var totalQuestions: Int { store.totalQuestions }
    var recordCount: Int { store.records.count }
    var accuracy: Double { store.accuracy }
    var wrongCount: Int { store.wrong.count }

    /// 这套卷子有没有保存过作答进度：决定左滑「清除作答」和卡片上的进度提示。
    func hasAttempt(_ paper: Paper) -> Bool {
        store.attempt(paper.id, "practice") != nil || store.attempt(paper.id, "exam") != nil
    }

    // MARK: - 动作

    func loadSamples() {
        let n = store.loadSampleBankIfNeeded()
        store.toast(n > 0 ? "已载入 " + String(n) + " 套示例试卷" : "示例题库已经在题库中，无需重复载入")
    }

    func deletePaper(_ paper: Paper) {
        store.deletePaper(paper.id)
        store.toast("已删除：" + paper.title)
    }

    /// 清掉这套卷全部已保存进度（练习 + 考试一起）。
    func clearAttempts(_ paper: Paper) {
        store.deleteAttempts(for: paper.id)
        store.toast("已清除「" + paper.title + "」保存的作答进度")
    }

    /// 给试卷归类科目；留空表示清除科目。
    func setSubject(_ subject: String, for paper: Paper) {
        let s = subject.trimmingCharacters(in: .whitespaces)
        store.setPaperSubject(paper.id, s)
        store.toast(s.isEmpty ? "已清除「" + paper.title + "」的科目" : "「" + paper.title + "」科目已设为 " + s)
    }
}

/// 试卷详情页的视图模型：当前试卷、两个模式的已保存进度、删除试卷。
@MainActor
@Observable
final class PaperDetailViewModel {
    private let store: AppStore
    /// 传进来时的试卷：库里的那份被删后仍能显示，不会崩。
    private let snapshot: Paper

    init(store: AppStore, paper: Paper) {
        self.store = store
        self.snapshot = paper
    }

    /// 试卷可能被改过（科目 / 题目），优先取库里的最新一份。
    var paper: Paper {
        store.papers.first(where: { $0.id == snapshot.id }) ?? snapshot
    }

    /// 有已保存进度时按钮改成「继续…」。
    func hasAttempt(_ mode: String) -> Bool {
        store.attempt(paper.id, mode) != nil
    }

    var isDeleted: Bool {
        store.indexOfPaper(snapshot.id) == nil
    }

    func deletePaper() {
        store.deletePaper(paper.id)
    }
}
