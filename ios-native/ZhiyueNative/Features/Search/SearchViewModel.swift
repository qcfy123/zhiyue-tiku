import Foundation

/// 全局搜索 / 收藏夹 / 专题详情共用的视图模型。
/// 搜索索引按版本号缓存，筛选结果按「查询条件 + 版本号」缓存。
@MainActor
@Observable
final class SearchViewModel {
    private let store: AppStore

    var query = QuestionSearchQuery()
    /// 收藏夹模式：强制 favorite = yes（仍可叠加其他筛选）。
    let favoriteOnly: Bool
    /// 专题详情模式：只看该专题内题目。
    let collectionId: String?
    var showFilters = false
    /// 点「开始练习」后生成的临时练习，非 nil 时推入答题页。
    var run: BuiltPractice?

    @ObservationIgnored private var cachedItems: [QuestionSearchItem] = []
    @ObservationIgnored private var cachedItemsKey = ""
    @ObservationIgnored private var cachedResults: [QuestionSearchItem] = []
    @ObservationIgnored private var cachedResultsKey = ""

    init(store: AppStore, favoriteOnly: Bool = false, collectionId: String? = nil,
         preset: QuestionSearchQuery? = nil) {
        self.store = store
        self.favoriteOnly = favoriteOnly
        self.collectionId = collectionId
        if let preset { query = preset }
        if favoriteOnly { query.favorite = "yes" }
    }

    private var revisionsKey: String {
        String(store.papersRevision) + "|" + String(store.wrongRevision) + "|"
            + String(store.studyRevision) + "|" + String(store.recordsRevision)
    }

    var allItems: [QuestionSearchItem] {
        let key = revisionsKey
        if cachedItemsKey != key {
            cachedItems = QuestionSearchEngine.build(papers: store.papers, study: store.study,
                                                     wrong: store.wrong, records: store.records)
            cachedItemsKey = key
            cachedResultsKey = ""
        }
        return cachedItems
    }

    var results: [QuestionSearchItem] {
        let items = allItems
        var q = query
        if favoriteOnly { q.favorite = "yes" }
        let now = Date()
        let refs: Set<String>? = collectionId.map { Set(store.collectionRefs($0)) }
        let key = revisionsKey + "|" + String(q.hashValue) + "|" + Clock.dayKey(now)
            + "|" + (collectionId ?? "")
        if cachedResultsKey != key {
            cachedResults = QuestionSearchEngine.filter(items, query: q, now: now, collectionRefs: refs)
            cachedResultsKey = key
        }
        return cachedResults
    }

    var subjects: [String] { store.allSubjects }

    var papers: [Paper] { store.papers }

    var allTags: [String] {
        var set = Set<String>()
        for p in store.papers { for q in p.questions { for t in q.tags { set.insert(t) } } }
        return set.sorted()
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
        run = PracticeBuilder.build(items: results, kind: kind, filters: filters,
                                    collectionId: collectionId ?? "", title: title,
                                    limit: 0, order: "original", mode: mode)
        if run == nil { store.toast("没有可练习的题目") }
    }
}
