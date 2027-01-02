import Foundation

/// 全局搜索 / 收藏夹 / 专题详情共用的视图模型。
/// 搜索索引按版本号缓存，筛选结果按「查询条件 + 版本号」缓存。
@MainActor
@Observable
final class SearchViewModel {
    private let store: AppStore

    var query = QuestionSearchQuery()
    /// 输入框实时文本：防抖后再写入 query.keyword，避免每敲一个字全量过滤（105）。
    var keywordDraft = ""
    /// 收藏夹模式：强制 favorite = yes（仍可叠加其他筛选）。
    let favoriteOnly: Bool
    /// 专题详情模式：只看该专题内题目。
    let collectionId: String?
    var showFilters = false
    /// 点「开始练习」后生成的临时练习，非 nil 时推入答题页。
    var run: BuiltPractice?

    /// 异步筛选结果：由 refreshResults() 在后台计算后写回，界面只读这里。
    private(set) var results: [QuestionSearchItem] = []
    /// 正在按新条件筛选（视图显示「正在更新结果」，旧结果不会被当成新命中）。
    private(set) var resultsUpdating = false

    @ObservationIgnored private var cachedItems: [QuestionSearchItem] = []
    @ObservationIgnored private var cachedItemsKey = ""
    @ObservationIgnored private var resultsKey = ""
    @ObservationIgnored private var filterSeq = 0
    @ObservationIgnored private var cachedTags: [String] = []
    @ObservationIgnored private var cachedTagsRevision = -1
    var loadingIndex = true
    var indexKey: String { revisionsKey }

    init(store: AppStore, favoriteOnly: Bool = false, collectionId: String? = nil,
         preset: QuestionSearchQuery? = nil) {
        self.store = store
        self.favoriteOnly = favoriteOnly
        self.collectionId = collectionId
        if let preset {
            query = preset
            keywordDraft = preset.keyword
        }
        if favoriteOnly { query.favorite = "yes" }
    }

    /// 防抖应用关键词（105）。
    func applyKeywordDebounce() async {
        try? await Task.sleep(nanoseconds: 260_000_000)
        guard !Task.isCancelled else { return }
        if query.keyword != keywordDraft { query.keyword = keywordDraft }
    }

    func setKeyword(_ k: String) {
        keywordDraft = k
        query.keyword = k
    }

    /// 学科改变时清掉不属于该学科的试卷筛选，避免组合出空结果（155）。
    func setSubject(_ s: String) {
        query.subject = s
        if !query.paperId.isEmpty, let p = store.papers.first(where: { $0.id == query.paperId }) {
            if !s.isEmpty && p.subject != s { query.paperId = "" }
        }
    }

    func setPaperId(_ id: String) {
        query.paperId = id
        if !id.isEmpty, let p = store.papers.first(where: { $0.id == id }) {
            if !query.subject.isEmpty && p.subject != query.subject { query.subject = "" }
        }
    }

    /// 试卷筛选项显示：同名试卷用科目 / 日期 / ID 后几位区分（154）。
    func paperOptionName(_ id: String) -> String {
        if id.isEmpty { return "全部试卷" }
        guard let p = store.papers.first(where: { $0.id == id }) else { return id }
        let date = String(Clock.display(p.createdAt).prefix(10))
        let subj = p.subject.isEmpty ? "未分类" : p.subject
        return p.title + " · " + subj + " · " + date + " · #" + String(p.id.suffix(4))
    }

    private var revisionsKey: String {
        String(store.papersRevision) + "|" + String(store.wrongRevision) + "|"
            + String(store.studyRevision) + "|" + String(store.recordsRevision)
    }

    /// 后台加载索引（078）：不在渲染路径上同步构建全库索引。
    func loadIndex() async {
        loadingIndex = true
        let key = revisionsKey
        let items = await store.searchItemsAsync()
        guard !Task.isCancelled else { return }
        if cachedItemsKey != key || cachedItems.isEmpty {
            cachedItems = items
            cachedItemsKey = key
            resultsKey = ""
        }
        loadingIndex = false
        // 索引到位后立刻按当前筛选条件算一次结果，避免停留在空列表。
        await refreshResults()
    }

    var allItems: [QuestionSearchItem] {
        let key = revisionsKey
        // 缓存必须与 revision 成对使用：索引重建期间（key 已变）不再返回旧版缓存
        if cachedItemsKey != key { return [] }
        return cachedItems
    }

    /// 当前筛选条件指纹（视图用 `.task(id:)` 驱动后台筛选）。
    var filterKey: String {
        let q = effectiveQuery()
        let minute = Int(Date().timeIntervalSince1970 / 60)
        return revisionsKey + "|" + String(q.hashValue) + "|" + (collectionId ?? "") + "|" + String(minute)
    }

    private func effectiveQuery() -> QuestionSearchQuery {
        var q = query
        if favoriteOnly { q.favorite = "yes" }
        return q
    }

    private func refsForFilter() -> Set<String>? {
        collectionId.map { Set(store.collectionRefs($0)) }
    }

    /// 后台筛选：只接受仍与当前条件 / 数据版本一致的结果，过期任务不回写。
    func refreshResults() async {
        let key = filterKey
        if resultsKey == key { return }
        let items = allItems
        guard !items.isEmpty else {
            results = []
            resultsKey = key
            resultsUpdating = false
            return
        }
        let q = effectiveQuery()
        let refs = refsForFilter()
        let now = Date()
        filterSeq &+= 1
        let seq = filterSeq
        resultsUpdating = true
        let filtered = await Task.detached(priority: .userInitiated) {
            QuestionSearchEngine.filter(items, query: q, now: now, collectionRefs: refs)
        }.value
        guard !Task.isCancelled, seq == filterSeq, filterKey == key else { return }
        results = filtered
        resultsKey = key
        resultsUpdating = false
    }

    /// 用户点「开始练习」时若结果尚未刷新，同步按当前条件补算一次，保证练的是眼前筛选。
    private func resultsForAction() -> [QuestionSearchItem] {
        let key = filterKey
        if resultsKey == key { return results }
        let q = effectiveQuery()
        let now = Date()
        let out = QuestionSearchEngine.filter(allItems, query: q, now: now, collectionRefs: refsForFilter())
        results = out
        resultsKey = key
        return out
    }

    var subjects: [String] { store.allSubjects }

    var papers: [Paper] { store.papers }

    var allTags: [String] {
        let rev = store.papersRevision
        if cachedTagsRevision != rev {
            var set = Set<String>()
            for p in store.papers { for q in p.questions { for t in q.tags { set.insert(t) } } }
            cachedTags = set.sorted()
            cachedTagsRevision = rev
        }
        return cachedTags
    }

    func removeRecent(_ term: String) {
        store.removeRecentSearch(term)
    }

    var recentSearches: [String] { store.study.recentSearches }

    var hasActiveFilters: Bool {
        !query.paperId.isEmpty || !query.subject.isEmpty || !query.types.isEmpty || !query.tags.isEmpty
            || !query.difficulty.isEmpty || !query.favorite.isEmpty || !query.wrongState.isEmpty
            || !query.reviewState.isEmpty || !query.doneState.isEmpty || !query.accuracy.isEmpty
            || !query.recent.isEmpty
    }

    func commitSearch() {
        store.addRecentSearch(query.keyword)
    }

    func clearFilters() {
        let kw = query.keyword
        query = QuestionSearchQuery()
        query.keyword = kw
        keywordDraft = kw
        if favoriteOnly { query.favorite = "yes" }
    }

    func toggleFavorite(_ item: QuestionSearchItem) { store.toggleFavorite(item.ref) }

    func addReview(_ item: QuestionSearchItem) {
        let added = store.addToReview(item.ref)
        store.toast(added ? "已加入复习队列" : "已在复习队列中")
    }

    func removeReview(_ item: QuestionSearchItem) {
        store.removeFromReview(item.ref)
        store.toast("已移出复习")
    }

    func collections() -> [StudyCollection] { store.activeCollections() }

    func isInCollection(_ item: QuestionSearchItem, _ id: String) -> Bool {
        store.collectionsContaining(item.ref).contains { $0.id == id }
    }

    func toggleCollection(_ item: QuestionSearchItem, _ id: String) {
        store.toggleQuestion(item.ref, inCollection: id)
    }

    func storeClearRecent() { store.clearRecentSearches() }

    func startPractice(mode: String = "practice") {
        commitSearch()
        let kind: String
        if collectionId != nil {
            kind = "collection"
        } else if favoriteOnly {
            kind = "favorite"
        } else {
            kind = "filtered"
        }
        let title: String
        if let cid = collectionId, let c = store.activeCollections().first(where: { $0.id == cid }) {
            title = "专题练习 · " + c.name
        } else if favoriteOnly {
            title = "收藏练习"
        } else {
            title = "专项练习"
        }
        let filters = query.toPracticeFilter()
        run = PracticeBuilder.build(items: resultsForAction(), kind: kind, filters: filters,
                                    collectionId: collectionId ?? "", title: title,
                                    limit: 0, order: "original", mode: mode)
        if run == nil { store.toast("没有可练习的题目") }
    }
}
