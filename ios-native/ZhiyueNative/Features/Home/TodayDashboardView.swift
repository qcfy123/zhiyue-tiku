import SwiftUI

/// 首页 · 今日学习指挥台（1.7.0 重写）
///
/// 按任务优先级组织：今日概览 → 继续学习 → 今日任务 → 快捷操作 → 学习反馈 → 备考信息。
/// 所有聚合在 ViewModel 里异步计算并按数据版本缓存，body 不做全库扫描。
struct TodayDashboardView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        NavigationStack {
            TodayDashboardPage(store: store)
        }
    }
}

/// 首页继续学习条目（文件级 Sendable 类型，供后台任务使用）。
struct ZYAttemptPaper: Identifiable, Sendable {
    let attempt: Attempt
    let paper: Paper
    var id: String { attempt.id }
}

struct ZYDayAccuracy: Identifiable, Sendable {
    var id: String
    var label: String
    var value: Double?
    var graded: Int
}

struct ZYWeakPointStat: Identifiable, Sendable {
    var id: String
    var name: String
    var count: Int
}

@MainActor
@Observable
final class TodayDashboardViewModel {

    private let store: AppStore

    var snapshot: DailyPlanSnapshot?
    var attempts: [ZYAttemptPaper] = []
    var trend: [ZYDayAccuracy] = []
    var gradedTotal = 0
    var weakPoints: [ZYWeakPointStat] = []
    var refreshing = false
    /// 已完成的刷新键（置于 ObservationIgnored，避免仅因键变化触发多余重绘）。
    @ObservationIgnored private var lastKey = ""
    @ObservationIgnored private var trendTask: Task<([ZYDayAccuracy], Int, [ZYWeakPointStat]), Never>?

    init(store: AppStore) {
        self.store = store
    }

    var revisionKey: String {
        let minute = Int(Date().timeIntervalSince1970 / 60)
        return String(store.papersRevision) + "|" + String(store.studyRevision) + "|"
            + String(store.wrongRevision) + "|" + String(store.recordsRevision) + "|"
            + Clock.dayKey() + "|" + String(minute)
    }

    /// 数据版本变化时刷新快照与派生统计；趋势 / 弱项在后台线程计算，过期结果不回写。
    func refreshIfNeeded() async {
        let key = revisionKey
        guard key != lastKey else { return }
        lastKey = key
        refreshing = true
        let snap = store.dailySnapshot()
        snapshot = snap
        let papers = store.papers
        let attemptsSnap = store.attempts
        attempts = attemptsSnap.values
            .sorted { $0.savedAt > $1.savedAt }
            .compactMap { a in
                guard let p = papers.first(where: { $0.id == a.paperId }) else { return nil }
                return ZYAttemptPaper(attempt: a, paper: p)
            }
        let records = store.records
        let wrongRefs = Set(store.wrong.filter { !$0.mastered }.map { QuestionRef.make($0.paperId, $0.question.id) })
        let links = store.knowledge.links
        let points = store.knowledge.points
        let merges = store.questionMerges
        let resolvedRefs = Dictionary(uniqueKeysWithValues: wrongRefs.map { ($0, RefMerge.resolve($0, merges)) })

        trendTask?.cancel()
        let task = Task.detached(priority: .userInitiated) { () -> ([ZYDayAccuracy], Int, [ZYWeakPointStat]) in
            // 近 7 次已判分作答的正确率（时间顺序）
            var days: [ZYDayAccuracy] = []
            var gradedSum = 0
            let recent = records.prefix(7).reversed()
            let formatter = DateFormatter()
            formatter.dateFormat = "MM/dd"
            for (i, r) in recent.enumerated() {
                let graded = r.items.filter { $0.correct != nil }
                gradedSum += graded.count
                let val: Double? = graded.isEmpty ? nil : Double(graded.filter { $0.correct == true }.count) / Double(graded.count)
                let lbl = Clock.date(r.endAt).map { formatter.string(from: $0) } ?? String(i + 1)
                days.append(ZYDayAccuracy(id: r.id, label: lbl, value: val, graded: graded.count))
            }
            // 薄弱知识点：未掌握错题按知识点计数取前 3
            let active = points.filter { !$0.isDeleted }
            var counts: [String: Int] = [:]
            for ref in wrongRefs {
                let resolved = resolvedRefs[ref] ?? ref
                for pid in (links[ref]?.knowledgePointIds ?? links[resolved]?.knowledgePointIds ?? []) {
                    counts[pid, default: 0] += 1
                }
            }
            let weak = active.compactMap { p -> ZYWeakPointStat? in
                guard let c = counts[p.id], c > 0 else { return nil }
                return ZYWeakPointStat(id: p.id, name: p.name, count: c)
            }
            .sorted { $0.count > $1.count }
            return (Array(days), gradedSum, Array(weak.prefix(3)))
        }
        trendTask = task
        let out = await task.value
        guard !Task.isCancelled, revisionKey == key else { refreshing = false; return }
        trend = out.0
        gradedTotal = out.1
        weakPoints = out.2
        refreshing = false
    }

    func startNewPractice() async -> BuiltPractice? {
        guard let snap = snapshot else { return nil }
        let refs = Set(snap.newRefs + snap.weakRefs)
        guard !refs.isEmpty else { return nil }
        let all = await store.searchItemsAsync()
        let picked = all.filter { refs.contains($0.ref) || refs.contains(store.resolveRef($0.ref)) }
        return PracticeBuilder.build(items: picked, kind: "filtered", title: "今日新题练习", mode: "practice")
    }

    func startRandomPractice() async -> BuiltPractice? {
        let all = await store.searchItemsAsync()
        guard !all.isEmpty else { return nil }
        return PracticeBuilder.build(items: all, kind: "random", title: "随机练习（20 题）",
                                     limit: 20, order: "random", mode: "practice")
    }
}

private struct TodayDashboardPage: View {
    @State private var vm: TodayDashboardViewModel
    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal
    @State private var run: BuiltPractice?
    @State private var reviewRun: ReviewRun?
    @State private var reviewVM: ReviewViewModel?
    @State private var showImport = false
    @State private var showSearch = false
    @State private var showReport = false
    /// 首页卡片显隐偏好（仅本机 UI 偏好，不进入数据契约 / 同步）。
    @AppStorage("zy.home.hiddenCards") private var hiddenCards = ""

    @MainActor
    init(store: AppStore) {
        _vm = State(initialValue: TodayDashboardViewModel(store: store))
        _reviewVM = State(initialValue: ReviewViewModel(store: store))
    }

    private var hidden: Set<String> {
        Set(hiddenCards.split(separator: ",").map(String.init))
    }

    private func toggleCard(_ id: String) {
        var set = hidden
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        hiddenCards = set.sorted().joined(separator: ",")
    }

    private var snap: DailyPlanSnapshot? { vm.snapshot }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if store.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                } else if store.totalQuestions == 0 && store.wrong.isEmpty && store.records.isEmpty {
                    emptyState
                } else {
                    if !hidden.contains("overview") { overviewCard }
                    if !hidden.contains("continue"), !vm.attempts.isEmpty { continueCard }
                    if !hidden.contains("tasks") { todayTasksCard }
                    if !hidden.contains("quick") { quickActionsCard }
                    if !hidden.contains("feedback") { feedbackCard }
                    if !hidden.contains("exam"), let s = snap, !s.examPlanId.isEmpty { examPlanCard(s) }
                }
            }
            .padding(.horizontal, ZY.pad)
            .padding(.top, 10)
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .zyScreen()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("智阅题库").font(.system(.headline, design: .serif).weight(.semibold))
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Section("首页卡片") {
                        Button { toggleCard("overview") } label: {
                            Label(hidden.contains("overview") ? "显示今日概览" : "隐藏今日概览", systemImage: hidden.contains("overview") ? "eye" : "eye.slash")
                        }
                        Button { toggleCard("continue") } label: {
                            Label(hidden.contains("continue") ? "显示继续学习" : "隐藏继续学习", systemImage: hidden.contains("continue") ? "eye" : "eye.slash")
                        }
                        Button { toggleCard("tasks") } label: {
                            Label(hidden.contains("tasks") ? "显示今日任务" : "隐藏今日任务", systemImage: hidden.contains("tasks") ? "eye" : "eye.slash")
                        }
                        Button { toggleCard("quick") } label: {
                            Label(hidden.contains("quick") ? "显示快捷操作" : "隐藏快捷操作", systemImage: hidden.contains("quick") ? "eye" : "eye.slash")
                        }
                        Button { toggleCard("feedback") } label: {
                            Label(hidden.contains("feedback") ? "显示学习反馈" : "隐藏学习反馈", systemImage: hidden.contains("feedback") ? "eye" : "eye.slash")
                        }
                        Button { toggleCard("exam") } label: {
                            Label(hidden.contains("exam") ? "显示备考信息" : "隐藏备考信息", systemImage: hidden.contains("exam") ? "eye" : "eye.slash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("首页设置")
            }
        }
        .task(id: vm.revisionKey) { await vm.refreshIfNeeded() }
        .navigationDestination(item: $run) { r in
            QuizView(paper: r.paper, mode: r.mode, source: r.source)
        }
        .navigationDestination(item: $reviewRun) { r in
            ReviewSessionView(refs: r.refs, title: r.title)
        }
        .sheet(isPresented: $showImport) {
            ImportView().environment(\.flowBG, false)
        }
        .sheet(isPresented: $showReport) {
            ReportView().environment(\.flowBG, false)
        }
        .sheet(isPresented: $showSearch) {
            NavigationStack {
                SearchView()
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("关闭") { showSearch = false }
                        }
                    }
            }
            .environment(\.flowBG, false)
        }
    }

    // MARK: - 页头

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(greeting()).font(ZY.pageTitle)
                Text(headerSubtitle()).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let s = snap, s.streakDays > 0 {
                ZYPill(text: "连续 " + String(s.streakDays) + " 天", tone: .warn, icon: "flame.fill")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func greeting() -> String {
        let h = Calendar.current.component(.hour, from: Date())
        if h < 6 { return "夜深了" }
        if h < 12 { return "早上好" }
        if h < 18 { return "下午好" }
        return "晚上好"
    }

    private func headerSubtitle() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        let base = f.string(from: Date())
        if let s = snap { return base + " · 今日目标 " + String(s.target) + " 题" }
        return base
    }

    // MARK: - 空状态

    private var emptyState: some View {
        ZYEmptyState(icon: "tray.and.arrow.down",
                     title: "题库还是空的",
                     hint: "导入自己的题库（JSON / CSV / PDF / Word / Excel），或先载入内置示例题库体验完整流程。",
                     actionTitle: "载入示例题库") {
            let n = store.loadSampleBankIfNeeded()
            if n == 0 { store.toast("示例题库已经载入过了") }
        }
        .padding(.top, 12)
    }

    // MARK: - 今日概览

    private var overviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("今日概览").font(.system(.subheadline, design: .serif).weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(String(snap?.completedCount ?? 0))
                            .font(ZY.heroNumber).foregroundStyle(.white)
                        Text("/ " + String(snap?.target ?? 0) + " 题")
                            .font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.75))
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("待复习 " + String(snap?.dueRefs.count ?? 0)).font(.caption.weight(.semibold)).foregroundStyle(.white)
                    Text("新题 " + String(snap?.newRefs.count ?? 0)).font(.caption).foregroundStyle(.white.opacity(0.8))
                    if let s = snap, s.estimatedMinutes > 0 {
                        Text("预计 " + String(s.estimatedMinutes) + " 分钟").font(.caption2).foregroundStyle(.white.opacity(0.75))
                    }
                }
            }
            ZYProgressBar(value: snap?.progress ?? 0, height: 6)
                .colorScheme(.dark)
            HStack(spacing: 8) {
                Button {
                    if let vm = reviewVM {
                        vm.startDue()
                        if let r = vm.run { reviewRun = r }
                    }
                } label: {
                    Label((snap?.dueRefs.isEmpty ?? true) ? "没有到期复习" : "开始今日复习", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(ZYOnAccentButtonStyle())
                .disabled(snap?.dueRefs.isEmpty ?? true)

                Button {
                    Task { @MainActor in
                        if let r = await vm.startNewPractice() { run = r }
                        else { store.toast("今天没有待安排的新题或薄弱题") }
                    }
                } label: {
                    Label("新题练习", systemImage: "sparkles")
                }
                .buttonStyle(ZYOnAccentButtonStyle())
                .disabled((snap?.newRefs.isEmpty ?? true) && (snap?.weakRefs.isEmpty ?? true))
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: [pal.gradStart, pal.gradEnd], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .accessibilityElement(children: .contain)
    }

    // MARK: - 继续学习

    private var continueCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZYSectionHeader(title: "继续学习", subtitle: "最近保存的作答进度，一键接着答")
            ForEach(vm.attempts.prefix(2)) { pair in
                NavigationLink {
                    QuizView(paper: pair.paper, mode: pair.attempt.mode)
                } label: {
                    HStack(spacing: 12) {
                        ZYIconBadge(icon: pair.attempt.mode == "exam" ? "timer" : "pencil.and.outline")
                        VStack(alignment: .leading, spacing: 3) {
                            Text(pair.attempt.paperTitle)
                                .font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text((pair.attempt.mode == "exam" ? "考试" : "练习") + " · 已答 " + String(pair.attempt.answers.count)
                                 + " 题 · 用时 " + Clock.mmss(pair.attempt.elapsed))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(minHeight: ZY.minTouch)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("继续 " + pair.attempt.paperTitle)
            }
        }
        .padding(14)
        .zyCard()
    }

    // MARK: - 今日任务

    private var todayTasksCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZYSectionHeader(title: "今日任务", subtitle: taskSummary())
            if let s = snap {
                taskRow(icon: "clock.badge.exclamationmark", title: "逾期复习",
                        detail: s.overdueRefs.isEmpty ? "没有逾期任务" : "已超过计划复习时间", count: s.overdueRefs.count)
                Divider().overlay(pal.line)
                taskRow(icon: "arrow.triangle.2.circlepath", title: "到期复习",
                        detail: "按遗忘曲线今天该复习", count: s.dueRefs.count)
                Divider().overlay(pal.line)
                taskRow(icon: "exclamationmark.bubble", title: "薄弱错题",
                        detail: "未掌握错题中重新安排", count: s.weakRefs.count)
                Divider().overlay(pal.line)
                taskRow(icon: "sparkles", title: "新题",
                        detail: "尚未做过的新题", count: s.newRefs.count)
                if s.totalTasks == 0 {
                    Text("今日任务已清空，可以自由练习或去错题本复习。")
                        .font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                }
            } else {
                HStack(spacing: 8) { ProgressView(); Text("正在整理今日任务…").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(14)
        .zyCard()
    }

    private func taskSummary() -> String {
        guard let s = snap else { return "" }
        if s.totalTasks == 0 { return "今天没有待办任务" }
        return "共 " + String(s.totalTasks) + " 题 · 预计 " + String(s.estimatedMinutes) + " 分钟"
    }

    private func taskRow(icon: String, title: String, detail: String, count: Int) -> some View {
        HStack(spacing: 10) {
            ZYIconBadge(icon: icon, color: count > 0 ? pal.primary : .secondary, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Text(count > 0 ? String(count) + " 题" : "0")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(count > 0 ? pal.primary : .secondary)
        }
        .frame(minHeight: 40)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title + " " + String(count) + " 题，" + detail)
    }

    // MARK: - 快捷操作

    private var quickActionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZYSectionHeader(title: "快捷操作")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)], spacing: 10) {
                Button { showSearch = true } label: {
                    quickTile("magnifyingglass", "搜索题目")
                }.buttonStyle(.plain)
                Button {
                    Task { @MainActor in
                        if let r = await vm.startRandomPractice() { run = r }
                        else { store.toast("题库为空，先导入题目") }
                    }
                } label: {
                    quickTile("shuffle", "随机练习")
                }.buttonStyle(.plain)
                NavigationLink { WrongBookView() } label: {
                    quickTile("exclamationmark.bubble", "错题重练")
                }.buttonStyle(.plain)
                Button { showImport = true } label: {
                    quickTile("square.and.arrow.down", "导入题库")
                }.buttonStyle(.plain)
                NavigationLink { DocumentImportView() } label: {
                    quickTile("doc.badge.plus", "文档导入")
                }.buttonStyle(.plain)
                NavigationLink { AIHubView() } label: {
                    quickTile("sparkles", "AI 提问")
                }.buttonStyle(.plain)
            }
        }
        .padding(14)
        .zyCard()
    }

    private func quickTile(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(pal.primary)
                .frame(height: 24)
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.primary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 68)
        .padding(.vertical, 6)
        .background(pal.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }

    private var feedbackSubtitle: String {
        if vm.gradedTotal < 10 {
            return "数据不足：已判分作答 " + String(vm.gradedTotal) + " 题，累计 10 题以上展示趋势"
        }
        return "近 " + String(vm.trend.count) + " 次作答正确率"
    }

    private func accuracyPct(_ d: ZYDayAccuracy) -> String {
        guard let v = d.value else { return "—" }
        return String(format: "%.0f%%", v * 100)
    }

    private func accuracyAX(_ d: ZYDayAccuracy) -> String {
        guard let v = d.value else { return d.label + " 没有判分" }
        return d.label + " 正确率 " + String(format: "%.0f%%", v * 100)
    }

    // MARK: - 学习反馈

    private var feedbackCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZYSectionHeader(title: "学习反馈", subtitle: feedbackSubtitle)
            if vm.gradedTotal < 10 {
                HStack(spacing: 8) {
                    Image(systemName: "chart.bar").foregroundStyle(.secondary)
                    Text("数据不足，继续练习几次后再看趋势。").font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(vm.trend) { d in
                        VStack(spacing: 4) {
                            GeometryReader { g in
                                ZStack(alignment: .bottom) {
                                    RoundedRectangle(cornerRadius: 3).fill(pal.fill)
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(pal.primary)
                                        .frame(height: max(3, g.size.height * CGFloat(d.value ?? 0)))
                                }
                            }
                            .frame(height: 46)
                            Text(accuracyPct(d))
                                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(d.label).font(.system(size: 9)).foregroundStyle(.tertiary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(accuracyAX(d))
                    }
                }
            }
            Divider().overlay(pal.line)
            HStack(spacing: 12) {
                ZYStat(value: String(snap?.streakDays ?? 0) + " 天", label: "连续学习")
                Button { showReport = true } label: {
                    HStack(spacing: 4) {
                        Text("学习报告").font(.footnote.weight(.semibold)).foregroundStyle(pal.primary)
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(pal.primary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if !vm.weakPoints.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("薄弱知识点").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    FlowRow(spacing: 6, lineSpacing: 6) {
                        ForEach(vm.weakPoints) { w in
                            ZYPill(text: w.name + " · " + String(w.count) + " 题", tone: .warn, icon: "exclamationmark.triangle.fill")
                        }
                    }
                }
            }
        }
        .padding(14)
        .zyCard()
    }

    // MARK: - 备考信息

    private func examPlanCard(_ s: DailyPlanSnapshot) -> some View {
        let daysText: String = s.examDaysLeft.map { " · 距考试 " + String($0) + " 天" } ?? ""
        let info: String = s.examPhaseLabel + " · 今日 " + String(s.totalTasks) + " 题" + daysText
        return NavigationLink { ExamPlanListView() } label: {
            HStack(spacing: 12) {
                ZYIconBadge(icon: "calendar", size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.examPlanName).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(info).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let days = s.examDaysLeft {
                    VStack(spacing: 0) {
                        Text(String(max(0, days))).font(.title3.bold().monospacedDigit()).foregroundStyle(pal.primary)
                        Text("天").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(minHeight: ZY.minTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .zyCard()
    }
}

/// 强调卡内的白色文字按钮样式。
struct ZYOnAccentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 40)
            .background(Color.white.opacity(configuration.isPressed ? 0.30 : 0.18),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}
