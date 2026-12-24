import SwiftUI

/// 首页：今日学习计划、学习进度、继续练习与快捷入口。
struct HomeView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        HomeDashboard(store: store)
    }
}

@MainActor
@Observable
final class HomeDashboardViewModel {
    private let store: AppStore
    @ObservationIgnored private var cache: DailyPlanSnapshot?
    @ObservationIgnored private var cacheKey = ""

    init(store: AppStore) { self.store = store }

    private var revisionsKey: String {
        String(store.papersRevision) + "|" + String(store.studyRevision) + "|"
            + String(store.wrongRevision) + "|" + String(store.recordsRevision) + "|"
            + store.study.dailyPlan.updatedAt + "|" + Clock.dayKey()
    }

    var snapshot: DailyPlanSnapshot {
        let key = revisionsKey
        if cache == nil || cacheKey != key {
            cache = store.dailySnapshot()
            cacheKey = key
        }
        return cache!
    }

    struct AttemptPaper: Identifiable {
        let attempt: Attempt
        let paper: Paper
        var id: String { attempt.id }
    }

    var attempts: [AttemptPaper] {
        store.attempts.values
            .sorted { $0.savedAt > $1.savedAt }
            .compactMap { a in
                guard let i = store.indexOfPaper(a.paperId), i < store.papers.count else { return nil }
                return AttemptPaper(attempt: a, paper: store.papers[i])
            }
    }

    var favoriteCount: Int { store.study.userQuestionStates.values.filter(\.isFavorite).count }
    var inReviewCount: Int { store.study.reviewStates.count }

    func startNewPractice() -> BuiltPractice? {
        let snap = snapshot
        let refs = Set(snap.newRefs + snap.weakRefs)
        guard !refs.isEmpty else { return nil }
        let all = QuestionSearchEngine.build(papers: store.papers, study: store.study,
                                             wrong: store.wrong, records: store.records)
        let picked = all.filter { refs.contains($0.ref) }
        return PracticeBuilder.build(items: picked, kind: "filtered", title: "今日新题练习", mode: "practice")
    }

    func startRandomPractice() -> BuiltPractice? {
        let all = QuestionSearchEngine.build(papers: store.papers, study: store.study,
                                             wrong: store.wrong, records: store.records)
        guard !all.isEmpty else { return nil }
        return PracticeBuilder.build(items: all, kind: "random", title: "随机练习（20 题）",
                                     limit: 20, order: "random", mode: "practice")
    }
}

private struct HomeDashboard: View {
    @State private var vm: HomeDashboardViewModel
    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal
    @State private var run: BuiltPractice?
    @State private var reviewRun: ReviewRun?
    @State private var reviewVM: ReviewViewModel?

    @MainActor
    init(store: AppStore) {
        _vm = State(initialValue: HomeDashboardViewModel(store: store))
        _reviewVM = State(initialValue: ReviewViewModel(store: store))
    }

    private var snap: DailyPlanSnapshot { vm.snapshot }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    heroCard
                    if !snap.examPlanId.isEmpty { examPlanBanner }
                    searchEntry
                    quickGrid
                    if !vm.attempts.isEmpty { continueSection }
                    if snap.dueRefs.isEmpty && snap.newRefs.isEmpty && snap.weakRefs.isEmpty {
                        GlassNote(text: "还没有可安排的任务：先在「开始新题练习」里做几道题，或把题目加入复习 / 收藏。", divider: false)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, TabBarMetrics.scrollClearance)
            }
            .pageBG()
            .navigationTitle("智阅题库")
            .navigationDestination(item: $run) { r in
                QuizView(paper: r.paper, mode: r.mode, source: r.source)
            }
            .navigationDestination(item: $reviewRun) { r in
                ReviewSessionView(refs: r.refs, title: r.title)
            }
        }
    }

    private var heroCard: some View {
        GlassHero {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("今日学习").font(.headline).foregroundColor(.white)
                        Text(snap.date + " · " + weekdayText())
                            .font(.caption2).foregroundColor(.white.opacity(0.8))
                        if !snap.examPlanName.isEmpty {
                            Text("备考：" + snap.examPlanName + " · " + snap.examPhaseLabel)
                                .font(.caption2).foregroundColor(.white.opacity(0.85)).lineLimit(1)
                        }
                    }
                    Spacer()
                    if let days = snap.examDaysLeft {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(days >= 0 ? String(days) : "0").font(.title2.bold()).foregroundColor(.white)
                            Text(days >= 0 ? "天后考试" : "考试已过").font(.caption2).foregroundColor(.white.opacity(0.8))
                        }
                    }
                }
                HStack(spacing: 0) {
                    GlassHeroStat(value: String(snap.completedCount) + "/" + String(snap.target), label: "今日进度")
                    GlassHeroStat(value: String(snap.dueRefs.count), label: "待复习")
                    GlassHeroStat(value: String(snap.newRefs.count), label: "新题")
                    GlassHeroStat(value: String(snap.streakDays), label: "连续天数")
                }
                GlassProgressBar(value: Double(snap.completedCount), total: Double(max(1, snap.target)))
                HStack(spacing: 10) {
                    GlassSmallButton(title: snap.dueRefs.isEmpty ? "没有到期复习" : "开始今日复习 " + String(snap.dueRefs.count),
                                     icon: "play.fill", prominent: true,
                                     disabled: snap.dueRefs.isEmpty) {
                        if let vm = reviewVM {
                            vm.startDue()
                            reviewRun = vm.run
                        }
                    }
                    GlassSmallButton(title: "新题练习", icon: "sparkles",
                                     disabled: snap.newRefs.isEmpty && snap.weakRefs.isEmpty) {
                        if let r = vm.startNewPractice() {
                            run = r
                        } else {
                            store.toast("今天没有待安排的新题或薄弱题")
                        }
                    }
                }
            }
        }
    }

    private var searchEntry: some View {
        NavigationLink {
            SearchView()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                Text("搜索整个题库：题干 / 答案 / 解析 / 标签 / 笔记")
                    .font(.subheadline).foregroundColor(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .glassField(14)
        }
        .buttonStyle(.plain)
    }

    private var examPlanBanner: some View {
        let daysText = snap.examDaysLeft.map { " · 距考试 " + String($0) + " 天" } ?? ""
        let info = snap.examPhaseLabel + " · 今日 " + String(snap.totalTasks) + " 题 · 预计 "
            + String(snap.estimatedMinutes) + " 分钟" + daysText
        return NavigationLink { ExamPlanListView() } label: {
            HStack(spacing: 10) {
                Image(systemName: "calendar").font(.system(size: 18, weight: .semibold)).foregroundColor(pal.primary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(snap.examPlanName).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(info)
                        .font(.caption2).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).glassCard(14)
        }
        .buttonStyle(GlassPressStyle(scale: 0.985))
    }

    private var quickGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            NavigationLink { WrongBookView() } label: {
                quickCard(icon: "exclamationmark.bubble", title: "错题集", detail: String(store.wrong.count) + " 条")
            }.buttonStyle(GlassPressStyle(scale: 0.98))
            NavigationLink { PracticeBuilderView() } label: {
                quickCard(icon: "slider.horizontal.3", title: "专项练习", detail: "按条件组卷")
            }.buttonStyle(GlassPressStyle(scale: 0.98))
            NavigationLink { SmartPaperView() } label: {
                quickCard(icon: "wand.and.stars", title: "智能组卷", detail: "均衡 / 薄弱 / 模拟")
            }.buttonStyle(GlassPressStyle(scale: 0.98))
            NavigationLink { SearchView(favoriteOnly: true, title: "收藏练习") } label: {
                quickCard(icon: "star", title: "收藏练习", detail: String(vm.favoriteCount) + " 题已收藏")
            }.buttonStyle(GlassPressStyle(scale: 0.98))
            NavigationLink { CollectionsView() } label: {
                quickCard(icon: "folder", title: "专题夹", detail: String(store.activeCollections().count) + " 个专题")
            }.buttonStyle(GlassPressStyle(scale: 0.98))
            NavigationLink { DailyPlanView() } label: {
                quickCard(icon: "target", title: "学习计划", detail: "目标 " + String(snap.target) + " 题/天")
            }.buttonStyle(GlassPressStyle(scale: 0.98))
            NavigationLink { ExamPlanListView() } label: {
                quickCard(icon: "calendar", title: "备考计划", detail: String(store.examPlans.plans.count) + " 个考试")
            }.buttonStyle(GlassPressStyle(scale: 0.98))
            NavigationLink { KnowledgeListView() } label: {
                quickCard(icon: "books.vertical", title: "知识点", detail: String(store.activeKnowledgePoints().count) + " 个")
            }.buttonStyle(GlassPressStyle(scale: 0.98))
            NavigationLink { ReviewHistoryView() } label: {
                quickCard(icon: "clock.arrow.circlepath", title: "复习历史", detail: String(vm.inReviewCount) + " 题在复习计划")
            }.buttonStyle(GlassPressStyle(scale: 0.98))
            NavigationLink { BackupView() } label: {
                quickCard(icon: "archivebox", title: "完整备份", detail: String(store.backupHistory.count) + " 份备份")
            }.buttonStyle(GlassPressStyle(scale: 0.98))
            NavigationLink { DataCheckView() } label: {
                quickCard(icon: "checkmark.shield", title: "数据检查", detail: "去重与资源检查")
            }.buttonStyle(GlassPressStyle(scale: 0.98))
        }
    }

    private func quickCard(icon: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(pal.primary)
            Text(title).font(.subheadline.weight(.semibold))
            Text(detail).font(.caption2).foregroundColor(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    private var continueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("继续上次练习").font(.footnote.weight(.semibold)).foregroundColor(.secondary).padding(.leading, 4)
            ForEach(Array(vm.attempts.prefix(2))) { pair in
                NavigationLink {
                    PaperDetailView(paper: pair.paper)
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(pair.attempt.paperTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text((pair.attempt.mode == "exam" ? "考试" : "练习") + " · 已答 "
                                 + String(pair.attempt.answers.count) + " 题 · 用时 " + Clock.mmss(pair.attempt.elapsed))
                                .font(.caption2).foregroundColor(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(14)
                }
                .buttonStyle(GlassPressStyle(scale: 0.985))
            }
        }
    }

    private func weekdayText() -> String {
        ["周一", "周二", "周三", "周四", "周五", "周六", "周日"][max(0, min(6, Clock.isoWeekday() - 1))]
    }
}
