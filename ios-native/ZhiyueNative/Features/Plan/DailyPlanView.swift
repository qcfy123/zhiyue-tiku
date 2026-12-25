import SwiftUI

/// 每日学习计划设置：目标题量 / 时长 / 新题与复习上限 / 学习日 / 考试日期。
struct DailyPlanView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal
    @State private var draft = DailyPlanConfig()
    @State private var baseDraft = DailyPlanConfig()
    @State private var loaded = false
    @State private var persistTask: Task<Void, Never>?

    /// 考试日期严格校验：空或 yyyy-MM-dd 且为真实日期（081）。
    private var examDateError: String? {
        let s = draft.examDate.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.calendar = Calendar(identifier: .gregorian)
        df.dateFormat = "yyyy-MM-dd"
        df.isLenient = false
        guard let d = df.date(from: s), df.string(from: d) == s else {
            return "日期格式应为 yyyy-MM-dd（如 2026-06-20）"
        }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GlassGroup(title: "学习目标") {
                    GlassToggleRow(label: "启用每日计划",
                                   isOn: Binding(get: { draft.enabled }, set: { draft.enabled = $0; persistNow() }))
                    GlassStepperRow(label: "每日题量", value: $draft.dailyQuestionTarget, range: 5...200, step: 5) {
                        String($0) + " 题"
                    }
                    .onChange(of: draft.dailyQuestionTarget) { _, _ in persistNow() }
                    GlassStepperRow(label: "每日学习时间", value: $draft.dailyMinuteTarget, range: 5...180, step: 5) {
                        String($0) + " 分钟"
                    }
                    .onChange(of: draft.dailyMinuteTarget) { _, _ in persistNow() }
                    GlassStepperRow(label: "每日新题上限", value: $draft.newQuestionLimit, range: 0...100, step: 5) {
                        String($0) + " 题"
                    }
                    .onChange(of: draft.newQuestionLimit) { _, _ in persistNow() }
                    GlassStepperRow(label: "每日复习上限", value: $draft.reviewLimit, range: 5...200, step: 5, divider: false) {
                        String($0) + " 题"
                    }
                    .onChange(of: draft.reviewLimit) { _, _ in persistNow() }
                }

                GlassGroup(title: "考试与学习日") {
                    GlassRow(label: "考试日期", divider: true) {
                        TextField("yyyy-MM-dd", text: $draft.examDate)
                            .multilineTextAlignment(.trailing)
                            .font(.footnote)
                            .frame(width: 120)
                            .onChange(of: draft.examDate) { _, _ in schedulePersist() }
                    }
                    if let err = examDateError {
                        Text(err).font(.caption2).foregroundColor(.orange)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    GlassBlock(divider: false) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("每周学习日").font(.footnote)
                            FlowRow(spacing: 6, lineSpacing: 6) {
                                ForEach(1...7, id: \.self) { d in
                                    GlassChip(text: weekdayName(d), on: draft.weekdays.contains(d)) {
                                        var w = draft.weekdays
                                        if let i = w.firstIndex(of: d) { w.remove(at: i) } else { w.append(d) }
                                        draft.weekdays = w.sorted()
                                        persistNow()
                                    }
                                }
                            }
                        }
                    }
                }

                GlassNote(text: "每日任务按「逾期复习 → 当天到期复习 → 未掌握错题 → 从未做过的新题」动态生成；同一道题当天重复作答只计一次。考试日期留空表示不设置。", divider: false)

                NavigationLink {
                    ExamPlanListView()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar")
                        Text("多考试备考计划（按剩余天数自动调整任务）").font(.footnote)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).glassCard(12)
                }
                .buttonStyle(GlassPressStyle(scale: 0.985))

                HStack {
                    Spacer()
                    GlassSmallButton(title: "保存计划", icon: "checkmark", prominent: true) {
                        persistNow()
                        store.toast(examDateError == nil ? "学习计划已保存" : "考试日期格式无效，其他设置已保存")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("学习计划")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            draft = store.study.dailyPlan
            baseDraft = store.study.dailyPlan
        }
        .onDisappear {
            persistTask?.cancel()
            persistNow()
        }
    }

    private func weekdayName(_ d: Int) -> String {
        ["一", "二", "三", "四", "五", "六", "日"][max(0, min(6, d - 1))] + ""
    }

    /// 文本输入防抖：停止输入 500ms 再落盘（086）。
    private func schedulePersist() {
        persistTask?.cancel()
        persistTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            persistNow()
        }
    }

    private func persistNow() {
        persistTask?.cancel()
        guard loaded else { return }
        // 日期非法时不写入非法文本（081），其余字段照常保存。
        let invalidDate = examDateError != nil
        let snapshot = draft
        let base = baseDraft
        store.updateDailyPlan { p in
            if snapshot.enabled != base.enabled { p.enabled = snapshot.enabled }
            if snapshot.dailyQuestionTarget != base.dailyQuestionTarget { p.dailyQuestionTarget = snapshot.dailyQuestionTarget }
            if snapshot.dailyMinuteTarget != base.dailyMinuteTarget { p.dailyMinuteTarget = snapshot.dailyMinuteTarget }
            if snapshot.newQuestionLimit != base.newQuestionLimit { p.newQuestionLimit = snapshot.newQuestionLimit }
            if snapshot.reviewLimit != base.reviewLimit { p.reviewLimit = snapshot.reviewLimit }
            if snapshot.weekdays != base.weekdays { p.weekdays = snapshot.weekdays }
            if !invalidDate && snapshot.examDate != base.examDate { p.examDate = snapshot.examDate.trimmingCharacters(in: .whitespaces) }
        }
        // 以合并后的库内计划为准同步草稿快照，保留其他窗口修改的字段（175）。
        let merged = store.study.dailyPlan
        if !invalidDate { draft = merged }
        baseDraft = merged
    }
}
