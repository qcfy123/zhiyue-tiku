import Foundation
import WidgetKit

/// 主 App → 小组件快照写入与刷新。未签名包中 App Group 不可用时自动退回标准 UserDefaults，不影响主流程。
@MainActor
enum WidgetBridge {

    private static var lastUpdate: Date = .distantPast
    private static var pendingUpdate: Task<Void, Never>?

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
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let today = cal.startOfDay(for: now)
        // 一次遍历记录，按本地日期聚合，避免对 7 天重复扫描全部记录（124）。
        var buckets: [String: (answered: Int, correct: Int)] = [:]
        for rec in store.records {
            guard let rd = Clock.date(rec.endAt) else { continue }
            let key = Clock.dayKey(rd)
            var b = buckets[key] ?? (0, 0)
            for it in rec.items where it.correct != nil {
                b.answered += 1
                if it.correct == true { b.correct += 1 }
            }
            buckets[key] = b
        }
        var days: [WidgetDayStat] = []
        for offset in stride(from: 6, through: 0, by: -1) {
            guard let d = cal.date(byAdding: .day, value: -offset, to: today) else { continue }
            let key = Clock.dayKey(d)
            let b = buckets[key] ?? (0, 0)
            let acc = b.answered > 0 ? Double(b.correct) / Double(b.answered) : 0
            days.append(WidgetDayStat(date: key, answered: b.answered, accuracy: acc))
        }
        w.last7 = days
        return w
    }

    /// 刷新小组件快照与时间线；15 秒节流窗口内不直接丢弃请求，而是合并为一次尾随刷新（210）。
    static func update(store: AppStore, force: Bool = false) {
        guard !store.isLoading else { return }
        let now = Date()
        let elapsed = now.timeIntervalSince(lastUpdate)
        if !force, elapsed < 15 {
            if pendingUpdate == nil {
                let wait = max(0.5, 15 - elapsed)
                pendingUpdate = Task { @MainActor [weak store] in
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    pendingUpdate = nil
                    guard let store else { return }
                    update(store: store, force: true)
                }
            }
            return
        }
        pendingUpdate?.cancel()
        pendingUpdate = nil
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
