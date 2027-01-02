import SwiftUI

/// 全局题目搜索 / 收藏夹 / 专题题目列表（可叠加高级筛选与统一组卷）。
struct SearchView: View {
    var favoriteOnly = false
    var collectionId: String? = nil
    var title = "搜索题目"

    @Environment(AppStore.self) private var store

    var body: some View {
        SearchPage(store: store, favoriteOnly: favoriteOnly, collectionId: collectionId, title: title)
    }
}

private struct SearchPage: View {
    @State private var vm: SearchViewModel
    @State private var navItem: QuestionSearchItem?
    @Environment(\.pal) private var pal
    @Environment(\.openWindow) private var openWindow
    private let title: String

    @MainActor
    init(store: AppStore, favoriteOnly: Bool, collectionId: String?, title: String) {
        _vm = State(initialValue: SearchViewModel(store: store, favoriteOnly: favoriteOnly, collectionId: collectionId))
        self.title = title
    }

    var body: some View {
        @Bindable var vm = vm
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                searchBar
                quickBar
                if vm.query.keyword.isEmpty && !vm.recentSearches.isEmpty && !vm.favoriteOnly && vm.collectionId == nil {
                    recentBar
                }
                resultHeader
                if vm.loadingIndex && vm.results.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在构建搜索索引…").font(.footnote).foregroundColor(.secondary)
                    }.padding(.top, 8)
                } else if vm.results.isEmpty {
                    GlassEmptyState(icon: "magnifyingglass",
                                    title: "没有找到匹配的题目",
                                    hint: vm.query.isEmpty ? "输入关键词，或点右上角「筛选」按科目 / 题型 / 难度 / 收藏 / 复习状态查找" : "试试减少筛选条件，或换一个关键词")
                        .padding(.top, 8)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(vm.results) { item in row(item) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    vm.showFilters = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                        if vm.hasActiveFilters { Circle().fill(pal.bad).frame(width: 6, height: 6) }
                    }
                }
                .accessibilityLabel("高级筛选")
            }
        }
        .sheet(isPresented: $vm.showFilters) {
            SearchFilterSheet(vm: vm).environment(\.flowBG, false)
        }
        .navigationDestination(item: $navItem) { item in
            QuestionDetailView(ref: item.ref)
        }
        .navigationDestination(item: $vm.run) { run in
            QuizView(paper: run.paper, mode: run.mode, source: run.source)
        }
        .task(id: vm.indexKey) { await vm.loadIndex() }
        .task(id: vm.filterKey) { await vm.refreshResults() }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(.secondary)
            TextField("搜索题干、选项、答案、解析、标签、备注", text: $vm.keywordDraft)
                .font(.subheadline)
                .submitLabel(.search)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .onSubmit {
                    vm.query.keyword = vm.keywordDraft
                    vm.commitSearch()
                }
            if !vm.keywordDraft.isEmpty {
                Button {
                    vm.setKeyword("")
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                }
                .accessibilityLabel("清空搜索词")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glassField(14)
        .task(id: vm.keywordDraft) { await vm.applyKeywordDebounce() }
    }

    private var quickBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if !vm.favoriteOnly && vm.collectionId == nil {
                    GlassChip(text: vm.query.favorite == "yes" ? "★ 已收藏" : "☆ 收藏", on: vm.query.favorite == "yes") {
                        vm.query.favorite = vm.query.favorite == "yes" ? "" : "yes"
                    }
                }
                GlassChip(text: "未做过", on: vm.query.doneState == "undone") {
                    vm.query.doneState = vm.query.doneState == "undone" ? "" : "undone"
                }
                GlassChip(text: "待复习", on: vm.query.reviewState == "due") {
                    vm.query.reviewState = vm.query.reviewState == "due" ? "" : "due"
                }
                GlassChip(text: "未掌握", on: vm.query.wrongState == "unmastered") {
                    vm.query.wrongState = vm.query.wrongState == "unmastered" ? "" : "unmastered"
                }
                GlassChip(text: "困难", on: vm.query.difficulty == ["hard"]) {
                    vm.query.difficulty = vm.query.difficulty == ["hard"] ? [] : ["hard"]
                }
                if vm.hasActiveFilters {
                    GlassChip(text: "清空筛选", on: false) { vm.clearFilters() }
                }
            }
        }
    }

    private var recentBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("最近搜索").font(.caption).foregroundColor(.secondary)
                Spacer()
                Button("清除") { vm.storeClearRecent() }
                    .font(.caption).foregroundColor(.secondary)
            }
            FlowRow(spacing: 6, lineSpacing: 6) {
                ForEach(vm.recentSearches, id: \.self) { term in
                    GlassChip(text: term, on: false) {
                        vm.setKeyword(term)
                    }
                    .contextMenu {
                        Button {
                            vm.setKeyword(term)
                        } label: { Label("使用这个词", systemImage: "magnifyingglass") }
                        Button(role: .destructive) {
                            vm.removeRecent(term)
                        } label: { Label("删除这条历史", systemImage: "trash") }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(12)
    }

    private var resultHeader: some View {
        HStack(spacing: 10) {
            Text("共 " + String(vm.results.count) + " 道题")
                .font(.footnote)
                .foregroundColor(.secondary)
            Spacer()
            if !vm.results.isEmpty {
                GlassSmallButton(title: "开始练习", icon: "play.fill", prominent: true) {
                    vm.startPractice(mode: "practice")
                }
                GlassSmallButton(title: "考试", icon: "timer") {
                    vm.startPractice(mode: "exam")
                }
            }
        }
    }

    private func row(_ item: QuestionSearchItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                highlightedText(plain(item), keyword: vm.query.keyword)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                FlowRow(spacing: 5, lineSpacing: 5) {
                    GlassTag(text: item.question.type.short, tone: .primary)
                    if !item.difficulty.isEmpty {
                        GlassTag(text: item.difficultyLabel, tone: .warn)
                    }
                    if item.hasWrong {
                        GlassTag(text: item.wrongMastered ? "已掌握" : "错 " + String(item.wrongCount),
                                 tone: item.wrongMastered ? .ok : .bad)
                    }
                    if let rs = item.reviewState {
                        GlassTag(text: rs.isNew ? "待复习" : (ReviewScheduler.isDue(rs) ? "待复习" : "已排期"),
                                 tone: ReviewScheduler.isDue(rs) ? .warn : .primary)
                    }
                    if item.isFavorite { GlassTag(text: "已收藏", tone: .ok) }
                }
                Text(item.paperTitle + " · " + item.accuracyText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                if !item.note.isEmpty {
                    Text("笔记：" + item.note.replacingOccurrences(of: "\n", with: " "))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                if !item.collectionNames.isEmpty {
                    Text("专题：" + item.collectionNames.joined(separator: "、"))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { navItem = item }

            Button {
                storeToggle(item)
            } label: {
                Image(systemName: item.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 16))
                    .foregroundColor(item.isFavorite ? pal.warn : .secondary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isFavorite ? "取消收藏" : "收藏")
        }
        .padding(12)
        .glassCard(14)
        .contextMenu {
            Button {
                storeToggle(item)
            } label: {
                Label(item.isFavorite ? "取消收藏" : "收藏", systemImage: item.isFavorite ? "star.slash" : "star")
            }
            if item.reviewState == nil {
                Button {
                    storeAddReview(item)
                } label: { Label("加入复习", systemImage: "plus.circle") }
            } else {
                Button(role: .destructive) {
                    storeRemoveReview(item)
                } label: { Label("移出复习", systemImage: "minus.circle") }
            }
            if !storeActiveCollections().isEmpty {
                Menu {
                    ForEach(storeActiveCollections()) { c in
                        let on = storeIsInCollection(item, c.id)
                        Button {
                            storeToggleCollection(item, c.id)
                        } label: {
                            Label(c.name, systemImage: on ? "checkmark.circle.fill" : "circle")
                        }
                    }
                } label: {
                    Label("加入专题", systemImage: "folder.badge.plus")
                }
            }
            Button {
                navItem = item
            } label: { Label("查看详情", systemImage: "doc.text.magnifyingglass") }
            Button {
                openWindow(value: WindowSession(route: "qdetail", questionRef: item.ref))
            } label: { Label("在新窗口打开", systemImage: "rectangle.on.rectangle") }
        }
    }

    private func plain(_ item: QuestionSearchItem) -> String {
        let s = Markup.plain(item.question.question, imageHint: false)
        return s.count > 140 ? String(s.prefix(140)) + "…" : s
    }

    private func highlightedText(_ text: String, keyword: String) -> Text {
        var out = Text("")
        for seg in QuestionSearchEngine.highlightSegments(text, keyword: keyword) {
            out = out + (seg.hit ? Text(seg.text).bold() : Text(seg.text))
        }
        return out
    }

    // 小包装：避免在 ViewBuilder 里写太多 store 调用。
    private func storeToggle(_ item: QuestionSearchItem) { vm.toggleFavorite(item) }
    private func storeAddReview(_ item: QuestionSearchItem) { vm.addReview(item) }
    private func storeRemoveReview(_ item: QuestionSearchItem) { vm.removeReview(item) }
    private func storeActiveCollections() -> [StudyCollection] { vm.collections() }
    private func storeIsInCollection(_ item: QuestionSearchItem, _ id: String) -> Bool { vm.isInCollection(item, id) }
    private func storeToggleCollection(_ item: QuestionSearchItem, _ id: String) { vm.toggleCollection(item, id) }
}

/// 高级筛选面板：所有条件实时生效。
private struct SearchFilterSheet: View {
    @Bindable var vm: SearchViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    group("科目") {
                        FlowRow(spacing: 6, lineSpacing: 6) {
                            GlassChip(text: "全部", on: vm.query.subject.isEmpty) { vm.setSubject("") }
                            ForEach(vm.subjects, id: \.self) { s in
                                GlassChip(text: s, on: vm.query.subject == s) { vm.setSubject(s) }
                            }
                        }
                    }
                    group("试卷") {
                        GlassMenuRow(label: "指定试卷", selection: Binding(get: { vm.query.paperId }, set: { vm.setPaperId($0) }),
                                     options: [""] + vm.papers.map(\.id),
                                     name: { id in vm.paperOptionName(id) })
                    }
                    multiGroup("题型", options: QType.allCases.map { ($0.rawValue, $0.short) }, selection: $vm.query.types)
                    if !vm.allTags.isEmpty {
                        multiGroup("标签（命中任一）", options: vm.allTags.map { ($0, $0) }, selection: $vm.query.tags)
                    }
                    multiGroup("个人难度", options: [("easy", "简单"), ("medium", "中等"), ("hard", "困难"), ("unset", "未设置")],
                               selection: $vm.query.difficulty)
                    if !vm.favoriteOnly {
                        singleGroup("收藏", options: [("", "全部"), ("yes", "已收藏"), ("no", "未收藏")], selection: $vm.query.favorite)
                    }
                    singleGroup("错题状态", options: [("", "全部"), ("wrong", "错过"), ("never", "未错过"), ("mastered", "已掌握"), ("unmastered", "未掌握")],
                                selection: $vm.query.wrongState)
                    singleGroup("复习状态", options: [("", "全部"), ("none", "未加入"), ("due", "待复习"), ("overdue", "已逾期"), ("mastered", "已掌握")],
                                selection: $vm.query.reviewState)
                    singleGroup("做题状态", options: [("", "全部"), ("undone", "未做过"), ("done", "做过"), ("correct", "做对"), ("wrong", "做错")],
                                selection: $vm.query.doneState)
                    singleGroup("正确率", options: [("", "全部"), ("high", "80% 以上"), ("mid", "60%–79%"), ("low", "60% 以下")],
                                selection: $vm.query.accuracy)
                    singleGroup("时间", options: [("", "全部"), ("7d", "最近 7 天做过"), ("never", "从未做过")],
                                selection: $vm.query.recent)
                    singleGroup("排序", options: [("relevance", "默认相关"), ("recent", "最近做过"), ("wrong", "错得最多"), ("accuracy", "正确率最低")],
                                selection: $vm.query.sort)
                }
                .padding(16)
                .padding(.bottom, 30)
            }
            .pageBG()
            .navigationTitle("高级筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("清空") { vm.clearFilters() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote.weight(.semibold)).foregroundColor(.secondary)
            content()
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(14)
        }
    }

    private func multiGroup(_ title: String, options: [(String, String)], selection: Binding<[String]>) -> some View {
        group(title) {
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

    private func singleGroup(_ title: String, options: [(String, String)], selection: Binding<String>) -> some View {
        group(title) {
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
