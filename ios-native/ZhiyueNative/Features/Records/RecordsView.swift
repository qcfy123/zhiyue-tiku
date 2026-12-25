//
//  RecordsView.swift
//  智阅题库 · 学习报告
//
//  总览 + 学习趋势 + 知识点掌握度 + 错误类型 + 备考进度 + 做题记录。
//

import SwiftUI

struct ReportView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        RecordsContent(store: store)
    }
}

private struct RecordsContent: View {
    @State private var vm: RecordsViewModel
    @Environment(AppStore.self) private var store
    /// 成绩单弹窗：纯呈现状态，留在视图里。
    @State private var detail: ExamRecord?
    @State private var report = KnowledgeReportData()
    @State private var period = "all"
    @State private var trendMode = 0
    @State private var run: BuiltPractice?
    @State private var pendingDeleteRecord: ExamRecord?
    @State private var reportBusy = false
    @Environment(\.openWindow) private var openWindow

    @MainActor
    init(store: AppStore) {
        _vm = State(initialValue: RecordsViewModel(store: store))
    }

    private var reportKey: String {
        let cal = Calendar(identifier: .gregorian)
        let hour = cal.component(.hour, from: Date())
        return String(store.papersRevision) + "|" + String(store.studyRevision) + "|"
            + String(store.recordsRevision) + "|" + String(store.wrongRevision) + "|" + period
            + "|" + Clock.dayKey() + "|" + String(hour)
    }

    var body: some View {
        @Bindable var vm = vm
        NavigationStack {
            List {
                overview.glassListRow()
                masteryRow.glassListRow()
                reportControl.glassListRow()
                trendCard.glassListRow()
                knowledgeSection.glassListRow()
                if !report.errorTypes.isEmpty {
                    errorTypeCard.glassListRow()
                }
                examProgressCard.glassListRow()
                if !vm.subjects.isEmpty {
                    SubjectChips(subjects: vm.subjects, selected: $vm.subjectFilter)
                        .glassListRow()
                }
                summary.glassListRow()
                if vm.filtered.isEmpty {
                    Text("还没有做题记录：交卷后会在这里留下成绩明细")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .glassListRow()
                }
                ForEach(vm.filtered) { rec in
                    Button {
                        detail = rec
                    } label: {
                        row(rec)
                    }
                    .buttonStyle(GlassPressStyle(scale: 0.985))
                    .glassListRow()
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            pendingDeleteRecord = rec
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, TabBarMetrics.scrollClearance, for: .scrollContent)
            .pageBG()
            .navigationTitle("学习报告")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    GlassIconButton(system: "rectangle.on.rectangle", inToolbar: true) {
                        openWindow(value: WindowSession(route: "report"))
                    }
                    .accessibilityLabel("在新窗口打开报告")
                }
            }
            .sheet(item: $detail) { rec in
                NavigationStack {
                    ResultView(record: rec, onDone: { detail = nil })
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                GlassIconButton(system: "xmark", inToolbar: true) { detail = nil }
                            }
                        }
                }
                .environment(\.flowBG, false)
            }
            .navigationDestination(item: $run) { r in
                QuizView(paper: r.paper, mode: r.mode, source: r.source)
            }
            .confirmationDialog("删除这条作答记录？", isPresented: Binding(get: { pendingDeleteRecord != nil },
                                                                   set: { if !$0 { pendingDeleteRecord = nil } }),
                                titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    if let rec = pendingDeleteRecord { vm.delete(rec) }
                    pendingDeleteRecord = nil
                }
                Button("取消", role: .cancel) { pendingDeleteRecord = nil }
            } message: {
                Text("删除后无法恢复，记录关联的错题与笔记不受影响。")
            }
            .task(id: reportKey) {
                reportBusy = true
                report = await store.buildReportAsync(period: period)
                reportBusy = false
            }
        }
    }

    // MARK: - 顶部统计

    private var overview: some View {
        HStack(spacing: 0) {
            GlassStat(value: String(vm.totalQuestions), label: "题目总数")
            GlassStat(value: String(vm.doneQuestionCount), label: "已做题数")
            GlassStat(value: String(vm.favoriteCount), label: "收藏")
            GlassStat(value: String(vm.reviewTotal), label: "复习中")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glassCard(14)
    }

    private var masteryRow: some View {
        HStack(spacing: 0) {
            GlassStat(value: String(vm.masteredWrong), label: "已掌握错题")
            GlassStat(value: String(vm.unmasteredWrong), label: "未掌握错题")
            GlassStat(value: String(vm.dueReview), label: "待复习")
            GlassStat(value: vm.avgText, label: "平均得分率")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glassCard(14)
    }

    private var reportControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            GlassSegmented(values: ["7d", "30d", "all"], label: { p in
                switch p {
                case "7d": return "近 7 天"
                case "30d": return "近 30 天"
                default: return "全部"
                }
            }, selection: $period)
            HStack(spacing: 0) {
                GlassStat(value: String(report.answeredCount), label: "答题量")
                GlassStat(value: String(format: "%.0f%%", report.accuracy * 100), label: "正确率")
                GlassStat(value: String(format: "%.0fs", report.avgSeconds), label: "平均用时")
                GlassStat(value: report.hasProgress ? String(format: "%+.0f%%", report.progressDelta * 100) : "—", label: "近期进步")
            }
            .padding(.vertical, 8)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    // MARK: - 趋势

    private var trendCard: some View {
        let buckets = trendMode == 0 ? report.daily : (trendMode == 1 ? report.weekly : report.monthly)
        let maxN = max(1, buckets.map { $0.answered }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("学习趋势").font(.footnote.weight(.semibold)).foregroundColor(.secondary)
                Spacer()
                GlassSegmented(values: [0, 1, 2], label: { m in m == 0 ? "日" : (m == 1 ? "周" : "月") }, selection: $trendMode)
                    .frame(width: 132)
            }
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(buckets, id: \.key) { b in
                    VStack(spacing: 3) {
                        Text(b.answered > 0 ? String(b.answered) : "")
                            .font(.system(size: 9)).foregroundColor(.secondary)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(b.answered > 0 ? Color.accentColor.opacity(0.75) : Color.secondary.opacity(0.15))
                            .frame(height: max(4, CGFloat(Double(b.answered) / Double(maxN) * 64)))
                        Text(b.label).font(.system(size: 8)).foregroundColor(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                if buckets.isEmpty {
                    Text("暂无趋势数据").font(.caption2).foregroundColor(.secondary)
                }
            }
            .frame(maxHeight: 92, alignment: .bottom)
            Text("柱高表示答题量；正确率随做题记录动态计算，不直接存成静态数字").font(.caption2).foregroundColor(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    // MARK: - 知识点

    private var knowledgeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("知识点掌握度" + (reportBusy ? "（更新中…）" : "")).font(.footnote.weight(.semibold)).foregroundColor(.secondary)
                Spacer()
                if !report.weakRefs.isEmpty {
                    GlassSmallButton(title: "练习薄弱知识点", icon: "play.fill", prominent: true) {
                        startWeakPractice()
                    }
                }
                NavigationLink("管理") { KnowledgeListView() }
                    .font(.caption.weight(.semibold))
            }
            if report.mastery.isEmpty {
                Text("还没有知识点。先在「管理」里创建知识点，并在题目详情关联题目或按标签建议。")
                    .font(.caption2).foregroundColor(.secondary)
            } else {
                ForEach(report.mastery) { m in
                    NavigationLink { KnowledgeDetailView(kpId: m.id) } label: {
                        masteryRowView(m)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    private func masteryRowView(_ m: KnowledgeMastery) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(m.name).font(.caption.weight(.medium)).lineLimit(1)
                Spacer()
                GlassTag(text: masteryLabel(m.status), tone: masteryTone(m.status))
                Text(String(format: "%.0f%%", m.mastery * 100)).font(.caption2).foregroundColor(.secondary)
            }
            GlassProgressBar(value: m.mastery, total: 1)
            Text(masteryDetail(m))
                .font(.caption2).foregroundColor(.secondary)
        }
    }

    private func masteryLabel(_ s: String) -> String {
        switch s {
        case "mastered": return "已掌握"
        case "basic": return "基本掌握"
        case "needs_boost": return "需要加强"
        case "weak": return "薄弱"
        default: return "数据不足"
        }
    }

    private func masteryTone(_ s: String) -> GlassTagTone {
        switch s {
        case "mastered": return .ok
        case "basic": return .primary
        case "needs_boost": return .warn
        case "weak": return .bad
        default: return .plain
        }
    }

    private func masteryDetail(_ m: KnowledgeMastery) -> String {
        let acc = String(format: "%.0f%%", m.accuracy * 100)
        let rev = String(format: "%.0f%%", m.reviewScore * 100)
        let risk = String(format: "%.0f%%", m.risk * 100)
        return "样本 \(m.sampleCount) 题 · 正确率 \(acc) · 复习 \(rev) · 风险 \(risk)"
    }

    private func examDayText(_ dl: Int?) -> String {
        guard let d = dl else { return "未设日期" }
        if d > 0 { return "还有 \(d) 天" }
        if d == 0 { return "今天考试" }
        return "已结束"
    }

    private func startWeakPractice() {
        let set = Set(report.weakRefs)
        let all = QuestionSearchEngine.build(papers: store.papers, study: store.study,
                                             wrong: store.wrong, records: store.records)
        let items = all.filter { set.contains($0.ref) }
        guard let built = PracticeBuilder.build(items: items, kind: "filtered", title: "薄弱知识点专项练习") else {
            store.toast("薄弱知识点暂无可用题目")
            return
        }
        run = built
    }

    // MARK: - 错误类型与备考进度

    private var errorTypeCard: some View {
        let maxN = max(1, report.errorTypes.map { $0.count }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text("高频错误类型（AI 分析）").font(.footnote.weight(.semibold)).foregroundColor(.secondary)
            ForEach(report.errorTypes.prefix(6)) { e in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(e.label).font(.caption)
                        Spacer()
                        Text(String(e.count) + " 次").font(.caption2).foregroundColor(.secondary)
                    }
                    GlassProgressBar(value: Double(e.count), total: Double(maxN))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    private var examProgressCard: some View {
        let plans = store.examPlans.plans.filter { $0.effectiveStatus() != "archived" }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("考试备考进度").font(.footnote.weight(.semibold)).foregroundColor(.secondary)
                Spacer()
                NavigationLink("管理") { ExamPlanListView() }
                    .font(.caption.weight(.semibold))
            }
            if plans.isEmpty {
                Text("还没有备考计划。添加考试日期与目标分数后，可查看阶段进度与每天任务。")
                    .font(.caption2).foregroundColor(.secondary)
            } else {
                ForEach(plans.prefix(4)) { p in
                    let dl = ExamPlanService.daysLeft(examAt: p.examAt)
                    let phase = dl.map { ExamPlanService.phase(daysLeft: $0).label } ?? ""
                    let scoreText = String(format: "%.0f", p.targetScore)
                    let info = phase + " · 目标 " + scoreText + " 分 · 每日 " + String(p.dailyMinutes) + " 分钟"
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(p.name).font(.caption.weight(.medium))
                            if p.id == store.examPlans.activePlanId { GlassTag(text: "当前", tone: .ok) }
                            Spacer()
                            Text(examDayText(dl))
                                .font(.caption2).foregroundColor(.secondary)
                        }
                        Text(info)
                            .font(.caption2).foregroundColor(.secondary)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    // MARK: - 既有统计与记录行

    private func statsCard(_ title: String, list: [RecordsViewModel.NamedRate]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.footnote.weight(.semibold)).foregroundColor(.secondary)
            ForEach(list) { s in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(s.name).font(.caption.weight(.medium)).lineLimit(1)
                        Spacer()
                        Text(String(s.correct) + "/" + String(s.total) + " · " + String(format: "%.0f%%", s.rate * 100))
                            .font(.caption2).foregroundColor(.secondary)
                    }
                    GlassProgressBar(value: Double(s.correct), total: Double(max(1, s.total)))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    private var summary: some View {
        HStack(spacing: 0) {
            GlassStat(value: String(vm.filtered.count), label: "记录")
            GlassStat(value: vm.avgText, label: "平均得分率")
            GlassStat(value: String(vm.wrongCount), label: "错题数")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glassCard(14)
    }

    private func row(_ rec: ExamRecord) -> some View {
        HStack(alignment: .center, spacing: 12) {
            GlassRing(pct: rec.fullScore > 0 ? rec.gotScore / rec.fullScore : 0)
            VStack(alignment: .leading, spacing: 4) {
                Text(rec.paperTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                FlowRow(spacing: 6, lineSpacing: 6) {
                    GlassTag(text: rec.mode == "exam" ? "考试" : "练习", tone: .primary)
                    if let kind = rec.source?.kind, kind != "paper" {
                        GlassTag(text: rec.source?.label ?? kind)
                    }
                    if !rec.subject.isEmpty {
                        GlassTag(text: rec.subject)
                    }
                    Text(String(format: "%.1f/%.0f 分", rec.gotScore, rec.fullScore))
                        .font(.caption2).foregroundColor(.secondary)
                    Text("对 " + String(rec.correctCount) + " 错 " + String(rec.wrongCount))
                        .font(.caption2).foregroundColor(.secondary)
                }
                Text(Clock.display(rec.endAt) + " · 用时 " + Clock.mmss(rec.usedSec))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }
}
