import SwiftUI

private struct ExamEditorTarget: Identifiable {
    let id = UUID()
    var existing: ExamPlan? = nil
}

/// 多考试备考计划管理。
struct ExamPlanListView: View {
    @Environment(AppStore.self) private var store
    @State private var editor: ExamEditorTarget?
    @State private var pendingDelete: ExamPlan?
    @State private var pendingArchive: ExamPlan?
    @State private var snapshot: DailyPlanSnapshot?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let snap = snapshot, !snap.examPlanId.isEmpty {
                    activeCard(snap)
                }
                if store.examPlans.plans.isEmpty {
                    GlassEmptyState(icon: "calendar.badge.plus", title: "还没有考试计划",
                                    hint: "添加考试日期、目标分数与每日学习时间，首页会自动按阶段安排复习 / 薄弱 / 新题比例",
                                    actionTitle: "新建考试计划") { editor = ExamEditorTarget() }
                } else {
                    ForEach(store.examPlans.plans) { plan in planCard(plan) }
                }
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("考试与备考计划")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                GlassIconButton(system: "plus", inToolbar: true) { editor = ExamEditorTarget() }
                    .accessibilityLabel("新建考试计划")
            }
        }
        .sheet(item: $editor) { target in
            ExamPlanEditorSheet(store: store, existing: target.existing).environment(\.flowBG, false)
        }
        .alert("删除考试计划？", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button("删除", role: .destructive) {
                if let p = pendingDelete { store.deleteExamPlan(p.id) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("只删除备考计划，不影响题库、错题与历史记录。")
        }
        .confirmationDialog("归档这个考试计划？", isPresented: Binding(get: { pendingArchive != nil },
                                                              set: { if !$0 { pendingArchive = nil } }),
                            titleVisibility: .visible) {
            Button("归档", role: .destructive) {
                if let p = pendingArchive { store.setExamPlanStatus(p.id, status: "archived") }
                pendingArchive = nil
            }
            Button("取消", role: .cancel) { pendingArchive = nil }
        } message: {
            Text("归档后计划不再参与每日任务安排，可在计划卡片里取消归档恢复。")
        }
        .onChange(of: store.studyRevision) { _, _ in
            snapshot = store.dailySnapshot()
        }
        .task {
            // 计划状态按时间自动推进；页面停留期间每分钟刷新一次，不再只在 onAppear 刷新（100）。
            snapshot = store.dailySnapshot()
            store.refreshExamPlanStatuses()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard !Task.isCancelled else { return }
                store.refreshExamPlanStatuses()
                snapshot = store.dailySnapshot()
            }
        }
    }

    private func activeCard(_ snap: DailyPlanSnapshot) -> some View {
        GlassHero {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(snap.examPlanName.isEmpty ? "当前考试" : snap.examPlanName).font(.headline).foregroundColor(.white)
                    Spacer()
                    if let d = snap.examDaysLeft {
                        Text(d > 0 ? "还有 " + String(d) + " 天" : (d == 0 ? "今天考试" : "已结束"))
                            .font(.caption.weight(.semibold)).foregroundColor(.white)
                    }
                }
                Text("阶段：" + snap.examPhaseLabel + " · 目标 " + String(format: "%.0f", snap.examTargetScore) + " 分")
                    .font(.caption).foregroundColor(.white.opacity(0.9))
                HStack(spacing: 0) {
                    GlassHeroStat(value: String(snap.dueRefs.count), label: "复习")
                    GlassHeroStat(value: String(snap.weakRefs.count), label: "薄弱")
                    GlassHeroStat(value: String(snap.newRefs.count), label: "新题")
                    GlassHeroStat(value: String(snap.estimatedMinutes), label: "预计分钟")
                }
            }
        }
    }

    private func planCard(_ plan: ExamPlan) -> some View {
        let st = plan.effectiveStatus()
        let dl = ExamPlanService.daysLeft(examAt: plan.examAt)
        let isActive = store.examPlans.activePlanId == plan.id && st == "active"
        var info = "日期未设置"
        if let d = dl {
            let countText = d > 0 ? "还有 \(d) 天" : (d == 0 ? "今天考试" : "已结束")
            info = "\(countText) · \(ExamPlanService.phase(daysLeft: d).label)"
        }
        info += " · 目标 \(String(format: "%.0f", plan.targetScore)) 分 · 每日 \(plan.dailyMinutes) 分钟"
        let stTone: GlassTagTone = st == "active" ? .primary : (st == "completed" ? .ok : .plain)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(plan.name).font(.subheadline.weight(.semibold))
                if isActive { GlassTag(text: "当前", tone: .ok) }
                Spacer()
                GlassTag(text: statusLabel(st), tone: stTone)
            }
            Text(info)
                .font(.caption2).foregroundColor(.secondary)
            FlowRow(spacing: 6, lineSpacing: 6) {
                GlassTag(text: "复习 " + pct(plan.strategy.reviewRatio))
                GlassTag(text: "薄弱 " + pct(plan.strategy.weakRatio))
                GlassTag(text: "新题 " + pct(plan.strategy.newRatio))
            }
            HStack(spacing: 8) {
                if st != "completed" && st != "archived" && !isActive {
                    GlassSmallButton(title: "设为当前", icon: "checkmark.circle", prominent: true) {
                        store.setActiveExamPlan(plan.id)
                    }
                }
                if st == "active" {
                    GlassSmallButton(title: "暂停", icon: "pause.circle") {
                        store.setExamPlanStatus(plan.id, status: "paused")
                    }
                } else if st == "paused" {
                    GlassSmallButton(title: "恢复", icon: "play.circle") {
                        store.setExamPlanStatus(plan.id, status: "active")
                    }
                } else if st == "completed" {
                    GlassSmallButton(title: "重新激活", icon: "arrow.clockwise") {
                        store.setExamPlanStatus(plan.id, status: "active")
                    }
                } else if st == "archived" {
                    GlassSmallButton(title: "取消归档", icon: "arrow.uturn.backward") {
                        store.setExamPlanStatus(plan.id, status: "active")
                    }
                }
                GlassSmallButton(title: "编辑", icon: "pencil") { editor = ExamEditorTarget(existing: plan) }
                Spacer()
                Menu {
                    if st != "archived" {
                        Button { pendingArchive = plan } label: {
                            Label("归档", systemImage: "archivebox")
                        }
                    }
                    Button(role: .destructive) { pendingDelete = plan } label: {
                        Label("删除", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 16))
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).glassCard(14)
    }

    private func pct(_ v: Double) -> String {
        String(format: "%.0f%%", v * 100)
    }

    private func statusLabel(_ s: String) -> String {
        switch s {
        case "active": return "进行中"
        case "paused": return "已暂停"
        case "archived": return "已归档"
        case "completed": return "已完成"
        default: return s
        }
    }
}

struct ExamPlanEditorSheet: View {
    let store: AppStore
    var existing: ExamPlan?
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var examDate = Date().addingTimeInterval(30 * 86400)
    @State private var targetScore = 85.0
    @State private var dailyMinutes = 60
    @State private var note = ""
    @State private var selectedKps = Set<String>()
    @State private var reviewPct = 40
    @State private var weakPct = 40
    @State private var newPct = 20
    @State private var loaded = false
    @State private var base: ExamPlan?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    GlassGroup(title: "基本信息") {
                        GlassBlock(divider: true) {
                            TextField("考试名称，如：计算机等级考试", text: $name).glassField(10)
                        }
                        GlassBlock(divider: true) {
                            DatePicker("考试时间", selection: $examDate, displayedComponents: [.date, .hourAndMinute])
                                .font(.footnote)
                        }
                        GlassStepperRow(label: "目标分数", value: Binding(get: { Int(targetScore) }, set: { targetScore = Double($0) }),
                                        range: 0...100, step: 5, divider: true) { String($0) + " 分" }
                        GlassStepperRow(label: "每日学习时间", value: $dailyMinutes, range: 10...240, step: 10, divider: true) {
                            String($0) + " 分钟（约 " + String($0 / 2) + " 题）"
                        }
                        GlassBlock(divider: false) {
                            TextField("备注（可选）", text: $note).glassField(10)
                        }
                    }
                    GlassGroup(title: "任务比例（0 = 按阶段默认）") {
                        GlassStepperRow(label: "复习占比", value: $reviewPct, range: 0...100, step: 5, divider: true) { String($0) + "%" }
                        GlassStepperRow(label: "薄弱占比", value: $weakPct, range: 0...100, step: 5, divider: true) { String($0) + "%" }
                        GlassStepperRow(label: "新题占比", value: $newPct, range: 0...100, step: 5, divider: false) { String($0) + "%" }
                    }
                    if !store.activeKnowledgePoints().isEmpty {
                        GlassGroup(title: "知识点范围（不选 = 全部）") {
                            GlassBlock(divider: false) {
                                FlowRow(spacing: 6, lineSpacing: 6) {
                                    ForEach(store.activeKnowledgePoints()) { kp in
                                        GlassChip(text: kp.name, on: selectedKps.contains(kp.id)) {
                                            if selectedKps.contains(kp.id) { selectedKps.remove(kp.id) }
                                            else { selectedKps.insert(kp.id) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    GlassNote(text: "阶段默认比例：>30 天 复习 20% / 薄弱 30% / 新题 50%；15-30 天 30/40/30；7-14 天 40/40/20；1-6 天 60/40/0；考试当天 50/50/0。到期复习始终优先，每日题量受时间预算与每日计划约束。", divider: false)
                }
                .padding(16)
            }
            .pageBG()
            .navigationTitle(existing == nil ? "新建考试计划" : "编辑考试计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let e = existing {
                base = e
                name = e.name
                if let d = e.examDate() { examDate = d }
                targetScore = e.targetScore
                dailyMinutes = e.dailyMinutes
                note = e.note
                selectedKps = Set(e.knowledgePointIds)
                reviewPct = Int((e.strategy.reviewRatio * 100).rounded())
                weakPct = Int((e.strategy.weakRatio * 100).rounded())
                newPct = Int((e.strategy.newRatio * 100).rounded())
            }
        }
    }

    private func save() {
        let s = ExamPlanStrategy(reviewRatio: Double(reviewPct) / 100, weakRatio: Double(weakPct) / 100, newRatio: Double(newPct) / 100)
        let kpIds = Array(selectedKps).sorted()
        if var e = existing {
            // 字段级合并：其他窗口改过的字段保留，只提交本窗口实际修改的字段（195）。
            let latest = store.examPlans.plans.first { $0.id == e.id } ?? e
            let b = base ?? e
            let newName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if newName != b.name { e.name = newName }
            let newDate = Clock.iso(examDate)
            if newDate != Clock.iso(b.examDate() ?? examDate) { e.examAt = newDate }
            if targetScore != b.targetScore { e.targetScore = targetScore }
            if dailyMinutes != b.dailyMinutes { e.dailyMinutes = dailyMinutes }
            if note != b.note { e.note = note }
            if kpIds != b.knowledgePointIds { e.knowledgePointIds = kpIds }
            if s != b.strategy { e.strategy = s }
            e.status = latest.status
            e.createdAt = latest.createdAt
            store.updateExamPlan(e)
        } else {
            let p = ExamPlan(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                             examAt: Clock.iso(examDate), targetScore: targetScore,
                             status: "active", dailyMinutes: dailyMinutes,
                             knowledgePointIds: kpIds, strategy: s, note: note)
            _ = store.addExamPlan(p)
        }
        dismiss()
    }
}
