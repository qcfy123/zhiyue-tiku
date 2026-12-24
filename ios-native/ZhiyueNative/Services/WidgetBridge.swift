import Foundation
import WidgetKit

/// 主 App → 小组件快照写入与刷新。未签名包中 App Group 不可用时自动退回标准 UserDefaults，不影响主流程。
@MainActor
enum WidgetBridge {

    private static var lastUpdate: Date = .distantPast

    static func makeSnapshot(store: AppStore, now: Date = Date()) -> WidgetSnapshot {
        let snap = store.dailySnapshot(now: now)
        var w = WidgetSnapshot()
        w.updatedAt = Clock.iso(now)
        w.todayDone = max(snap.record.uniqueQuestionCount, snap.record.reviewedCount)
        w.dailyTarget = max(1, snap.target)
        w.dueReviewCount = snap.dueRefs.count
        w.wrongCount = store.wrong.filter { !$0.mastered }.count
        w.examDaysRemaining = snap.examDaysLeft
        w.examName = snap.examPlanName.isEmpty ? (store.planExamNameFallback()) : snap.examPlanName
        w.streakDays = snap.streakDays
        var days: [WidgetDayStat] = []
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let today = cal.startOfDay(for: now)
        for offset in stride(from: 6, through: 0, by: -1) {
            guard let d = cal.date(byAdding: .day, value: -offset, to: today),
                  let end = cal.date(byAdding: .day, value: 1, to: d) else { continue }
            let key = Clock.dayKey(d)
            var answered = 0
            var correct = 0
            for rec in store.records {
                guard let rd = Clock.date(rec.endAt), rd >= d, rd < end else { continue }
                for it in rec.items where it.correct != nil {
                    answered += 1
                    if it.correct == true { correct += 1 }
                }
            }
            let acc = answered > 0 ? Double(correct) / Double(answered) : 0
            days.append(WidgetDayStat(date: key, answered: answered, accuracy: acc))
        }
        w.last7 = days
        return w
    }

    /// 刷新小组件快照与时间线；默认 15 秒内合并多次保存触发的刷新，避免高频保存反复全量扫描。
    static func update(store: AppStore, force: Bool = false) {
        guard !store.isLoading else { return }
        let now = Date()
        if !force, now.timeIntervalSince(lastUpdate) < 15 { return }
        lastUpdate = now
        let snap = makeSnapshot(store: store, now: now)
        WidgetShared.save(snap)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

private extension AppStore {
    func planExamNameFallback() -> String {
        let name = study.dailyPlan.examDate
        return name.isEmpty ? "" : "考试计划"
    }
}
