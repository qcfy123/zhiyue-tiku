import Foundation
import UserNotifications

/// 本地通知调度：每日学习、到期复习、考试倒计时、计划未完成。
@MainActor
enum NotificationScheduler {

    private static let prefix = "zhiyue-"
    private static var lastRefresh: Date = .distantPast

    /// 数据保存后自动刷新（最多每 20 秒一次，避免频繁重排系统通知）。
    static func refreshThrottled(store: AppStore) {
        guard store.notifications.rules.contains(where: { $0.enabled }) else { return }
        if Date().timeIntervalSince(lastRefresh) < 20 { return }
        lastRefresh = Date()
        refresh(store: store)
    }

    static func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let ok = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        return ok
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    static func refresh(store: AppStore, now: Date = Date()) {
        let prefs = store.notifications
        let snap = store.dailySnapshot(now: now)
        let center = UNUserNotificationCenter.current()
        Task { @MainActor in
            center.removeAllPendingNotificationRequests()
            for rule in prefs.rules where rule.enabled {
                guard !rule.weekdays.isEmpty else { continue }
                var title = rule.title
                var body = rule.body
                switch rule.type {
                case "daily_study":
                    if title.isEmpty { title = "今天还有学习任务" }
                    body = "今日目标 " + String(snap.target) + " 题，已完成 "
                        + String(max(snap.record.uniqueQuestionCount, snap.record.reviewedCount)) + " 题"
                case "due_review":
                    if title.isEmpty { title = "有到期复习" }
                    guard !snap.dueRefs.isEmpty || rule.enabled else { continue }
                    body = snap.dueRefs.isEmpty ? "今天没有到期复习，可以提前做几道新题" : "有 " + String(snap.dueRefs.count) + " 道题到期复习"
                case "exam_countdown":
                    if title.isEmpty { title = "考试倒计时" }
                    if snap.examPlanName.isEmpty && snap.examDaysLeft == nil { continue }
                    let nm = snap.examPlanName.isEmpty ? "考试" : snap.examPlanName
                    if let dl = snap.examDaysLeft {
                        body = dl > 0 ? nm + " 还有 " + String(dl) + " 天" : (dl == 0 ? nm + " 今天开考" : nm + " 已结束")
                    } else { body = nm }
                case "plan_incomplete":
                    if title.isEmpty { title = "今日计划未完成" }
                    let done = max(snap.record.uniqueQuestionCount, snap.record.reviewedCount)
                    if done >= snap.target { continue }
                    body = "今日还有 " + String(max(0, snap.target - done)) + " 道任务未完成"
                default:
                    if title.isEmpty { title = "智阅题库" }
                }
                var content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                for wd in rule.weekdays {
                    var comps = DateComponents()
                    comps.hour = min(23, max(0, rule.hour))
                    comps.minute = min(59, max(0, rule.minute))
                    comps.weekday = wd == 7 ? 1 : wd + 1   // 1 = 周一 → Calendar 2 = 周一
                    let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
                    let id = prefix + rule.id + "-" + String(wd)
                    let req = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
                    try? await center.add(req)
                }
            }
        }
    }
}
