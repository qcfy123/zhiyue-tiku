import SwiftUI

/// 统一练习组卷器：按来源 + 条件筛选 + 题量 / 顺序 / 模式生成临时试卷，复用现有答题与判分引擎。
struct PracticeBuilderView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        PracticeBuilderPage(store: store)
    }
}

@MainActor
@Observable
final class PracticeBuilderViewModel {
    private let store: AppStore

    /// all / wrong / favorite / collection
    var source = "all"
    var collectionId = ""
    var query = QuestionSearchQuery()
    /// 输入框实时关键词，防抖后写入 query.keyword（106）。
    var keywordDraft = ""
    var limit = 20
    /// original / random / weak
    var order = "original"
    /// practice / exam
    var mode = "practice"
    var shuffleOptions = false
    var run: BuiltPractice?

    @ObservationIgnored private var cachedItems: [QuestionSearchItem] = []
    @ObservationIgnored private var cachedKey = ""
    @ObservationIgnored private var cachedTags: [String] = []
    @ObservationIgnored private var cachedTagsRevision = -1
    var loading = false

    init(store: AppStore) { self.store = store }

    var subjects: [String] { store.allSubjects }
    var papers: [Paper] { store.papers }
    var collections: [StudyCollection] { store.activeCollections() }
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

    var candidates: [QuestionSearchItem] { cachedItems }

    /// 需要刷新候选集的条件签名（包含精确到分钟的时间戳，避免跨分钟缓存过期）。
    var candidateKey: String {
        let minute = Int(Date().timeIntervalSince1970 / 60)
        return String(store.papersRevision) + "|" + String(store.wrongRevision) + "|"
            + String(store.studyRevision) + "|" + String(store.recordsRevision) + "|"
            + String(query.hashValue) + "|" + source + "|" + collectionId + "|" + String(minute)
    }

    /// 后台构建索引并过滤，避免进入练习页时主线程全量扫描（079）。
    func refreshCandidates() async {
        let key = candidateKey
        loading = true
        let all = await store.searchItemsAsync()
        guard !Task.isCancelled else { return }
        let q = query
        let src = source
        let cid = collectionId
        let refs = cid.isEmpty ? Set<String>() : Set(store.collectionRefs(cid))
        var list = QuestionSearchEngine.filter(all, query: q)
        switch src {
        case "wrong": list = list.filter(\.hasWrong)
        case "favorite": list = list.filter(\.isFavorite)
        case "collection": list = list.filter { refs.contains($0.ref) }
        default: break
        }
        if !Task.isCancelled {
            cachedItems = list
            cachedKey = key
            loading = false
        }
    }

    func applyKeywordDebounce() async {
        try? await Task.sleep(nanoseconds: 260_000_000)
        guard !Task.isCancelled else { return }
        if query.keyword != keywordDraft { query.keyword = keywordDraft }
    }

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

    func paperOptionName(_ id: String) -> String {
        if id.isEmpty { return "全部试卷" }
        guard let p = store.papers.first(where: { $0.id == id }) else { return id }
        let date = String(Clock.display(p.createdAt).prefix(10))
        let subj = p.subject.isEmpty ? "未分类" : p.subject
        return p.title + " · " + subj + " · " + date + " · #" + String(p.id.suffix(4))
    }

    var willCount: Int {
        let n = candidates.count
        return limit > 0 ? min(limit, n) : n
    }

    func build() {
        if cachedKey != candidateKey && cachedItems.isEmpty {
            store.toast("正在准备题目，请稍候再试")
            Task { await refreshCandidates() }
            return
        }
        let items = candidates
        guard !items.isEmpty else {
            store.toast("当前条件下没有题目，放宽一些筛选条件试试")
            return
        }
        let kind: String
        switch source {
        case "wrong": kind = "wrong"
        case "favorite": kind = "favorite"
        case "collection": kind = "collection"
        default: kind = (query.isEmpty && order == "random") ? "random" : "filtered"
        }
        let built = PracticeBuilder.build(items: items, kind: kind,
                                          filters: query.toPracticeFilter(),
                                          collectionId: collectionId, title: nil,
                                          limit: limit, order: order, mode: mode,
                                          shuffleOptions: shuffleOptions)
        if let built {
            run = built
        } else {
            store.toast("没有可用的题目")
        }
    }
}

private struct PracticeBuilderPage: View {
    @State private var vm: PracticeBuilderViewModel
    @Environment(AppStore.self) private var store

    @MainActor
    init(store: AppStore) {
        _vm = State(initialValue: PracticeBuilderViewModel(store: store))
    }

    var body: some View {
        @Bindable var vm = vm
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sourceGroup
                filterGroup
                settingsGroup
                NavigationLink {
                    SmartPaperView()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "wand.and.stars")
                        Text("需要自动分配难度与知识点？试试智能组卷").font(.footnote)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(12)
                }
                .buttonStyle(GlassPressStyle(scale: 0.985))
                GlassNote(text: "临时试卷不写回正式题库；题目顺序与选项乱序都不会破坏原始 paperId / questionId，交卷后错题、复习状态与统计照常更新。", divider: false)
                HStack {
                    Text(vm.loading ? "正在筛选题目…" : "将生成 " + String(vm.willCount) + " 题")
                        .font(.footnote).foregroundColor(.secondary)
                    Spacer()
                    GlassSmallButton(title: "生成并开始", icon: "play.fill", prominent: true) { vm.build() }
                        .disabled(vm.willCount == 0 || vm.loading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("专项练习")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $vm.run) { r in
            QuizView(paper: r.paper, mode: r.mode, source: r.source)
        }
        .task(id: vm.candidateKey) { await vm.refreshCandidates() }
    }

    private var sourceGroup: some View {
        GlassGroup(title: "练习来源") {
            GlassBlock(divider: vm.source == "collection") {
                FlowRow(spacing: 6, lineSpacing: 6) {
                    GlassChip(text: "全部题库", on: vm.source == "all") { vm.source = "all" }
                    GlassChip(text: "错题", on: vm.source == "wrong") { vm.source = "wrong" }
                    GlassChip(text: "收藏", on: vm.source == "favorite") { vm.source = "favorite" }
                    GlassChip(text: "专题", on: vm.source == "collection") {
                        vm.source = "collection"
                        if vm.collectionId.isEmpty { vm.collectionId = vm.collections.first?.id ?? "" }
                    }
                }
            }
            if vm.source == "collection" {
                GlassBlock(divider: false) {
                    if vm.collections.isEmpty {
                        Text("还没有专题，可先在「专题夹」里新建").font(.caption).foregroundColor(.secondary)
                    } else {
                        FlowRow(spacing: 6, lineSpacing: 6) {
                            ForEach(vm.collections) { c in
                                GlassChip(text: c.name, on: vm.collectionId == c.id) { vm.collectionId = c.id }
                            }
                        }
                    }
                }
            }
        }
    }

    private var filterGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassGroup(title: "筛选条件") {
                GlassBlock(divider: true) {
                    TextField("关键词（题干 / 答案 / 解析 / 标签）", text: $vm.query.keyword)
                        .font(.subheadline)
                }
                GlassMenuRow(label: "科目", selection: $vm.query.subject,
                             options: [""] + vm.subjects, name: { $0.isEmpty ? "全部科目" : $0 })
                GlassMenuRow(label: "试卷", selection: $vm.query.paperId,
                             options: [""] + vm.papers.map(\.id),
                             name: { id in id.isEmpty ? "全部试卷" : (vm.papers.first { $0.id == id }?.title ?? id) })
                GlassBlock(divider: true) {
                    multiChips(title: "题型", options: QType.allCases.map { ($0.rawValue, $0.short) }, selection: $vm.query.types)
                }
                GlassBlock(divider: true) {
                    multiChips(title: "个人难度", options: [("easy", "简单"), ("medium", "中等"), ("hard", "困难"), ("unset", "未设置")],
                               selection: $vm.query.difficulty)
                }
                if !vm.allTags.isEmpty {
                    GlassBlock(divider: true) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("标签（命中任一）").font(.caption).foregroundColor(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(vm.allTags, id: \.self) { t in
                                        let on = vm.query.tags.contains(t)
                                        GlassChip(text: t, on: on) {
                                            var list = vm.query.tags
                                            if let i = list.firstIndex(of: t) { list.remove(at: i) } else { list.append(t) }
                                            vm.query.tags = list
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                GlassBlock(divider: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        singleChips(title: "错题状态", options: [("", "全部"), ("wrong", "错过"), ("unmastered", "未掌握"), ("mastered", "已掌握")],
                                    selection: $vm.query.wrongState)
                        singleChips(title: "做题状态", options: [("", "全部"), ("undone", "未做过"), ("done", "做过"), ("wrong", "做错"), ("correct", "做对")],
                                    selection: $vm.query.doneState)
                    }
                }
            }
        }
    }

    private var settingsGroup: some View {
        GlassGroup(title: "组卷设置") {
            GlassStepperRow(label: "题目数量", value: $vm.limit, range: 0...200, step: 5) {
                $0 == 0 ? "全部" : String($0) + " 题"
            }
            GlassBlock(divider: true) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("题目顺序").font(.caption).foregroundColor(.secondary)
                    GlassSegmented(values: ["original", "random", "weak"], label: { v in
                        switch v {
                        case "random": return "随机"
                        case "weak": return "薄弱优先"
                        default: return "顺序"
                        }
                    }, selection: $vm.order)
                    Text("答题模式").font(.caption).foregroundColor(.secondary)
                    GlassSegmented(values: ["practice", "exam"], label: { $0 == "exam" ? "考试" : "练习" },
                                   selection: $vm.mode)
                }
                .padding(.vertical, 4)
            }
            GlassToggleRow(label: "随机打乱选项顺序", isOn: $vm.shuffleOptions, divider: false)
        }
    }

    private func multiChips(title: String, options: [(String, String)], selection: Binding<[String]>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundColor(.secondary)
            FlowRow(spacing: 6, lineSpacing: 6) {
                ForEach(options, id: \.0) { opt in
                    let on = selection.wrappedValue.contains(opt.0)
                    GlassChip(text: opt.1, on: on) {
                        var list = selection.wrappedValue
                        if let i = list.firstIndex(of: opt.0) { list.remove(at: i) } else { list.append(opt.0) }
                        selection.wrappedValue = list
                    }
                }
            }
        }
    }

    private func singleChips(title: String, options: [(String, String)], selection: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundColor(.secondary)
            FlowRow(spacing: 6, lineSpacing: 6) {
                ForEach(options, id: \.0) { opt in
                    GlassChip(text: opt.1, on: selection.wrappedValue == opt.0) {
                        selection.wrappedValue = opt.0
                    }
                }
            }
        }
    }
}
