import Foundation
import UserNotifications

/// 本地通知调度：每日学习、到期复习、考试倒计时、计划未完成。
@MainActor
enum NotificationScheduler {

    private static let prefix = "zhiyue-"
    private static var lastRefresh: Date = .distantPast
    private static var pendingRefresh = false
    private static var trailingScheduled = false
    /// 最近一次刷新结果：供设置页展示真实成功 / 失败（158）。
    private(set) static var lastMessage = ""
    private(set) static var lastError = ""
    private(set) static var lastScheduledCount = 0

    /// 数据保存后自动刷新（最多每 20 秒一次）；节流窗口内的请求合并为一次尾随刷新，
    /// 全部规则关闭时也会清除本应用遗留通知（A07 / 160）。
    static func refreshThrottled(store: AppStore) {
        let now = Date()
        if now.timeIntervalSince(lastRefresh) < 20 {
            pendingRefresh = true
            guard !trailingScheduled else { return }
            trailingScheduled = true
            Task { @MainActor in
                let wait = max(0.5, 20 - Date().timeIntervalSince(lastRefresh))
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                trailingScheduled = false
                guard pendingRefresh else { return }
                pendingRefresh = false
                lastRefresh = Date()
                await performRefresh(store: store)
            }
            return
        }
        lastRefresh = now
        Task { @MainActor in
            await performRefresh(store: store)
        }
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

    /// 兼容旧调用：异步执行刷新。
    static func refresh(store: AppStore, now: Date = Date()) {
        Task { @MainActor in
            await performRefresh(store: store, now: now)
        }
    }

    /// 等待刷新完成并返回真实结果（设置页「立即刷新」使用）。
    static func refreshNow(store: AppStore, now: Date = Date()) async -> String {
        await performRefresh(store: store, now: now)
        return lastMessage
    }

    private static func clearOwnPending(center: UNUserNotificationCenter) async {
        let pending = await center.pendingNotificationRequests()
        let ids = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
    }

    private static func performRefresh(store: AppStore, now: Date = Date()) async {
        let prefs = store.notifications
        let center = UNUserNotificationCenter.current()
        // 只移除本应用前缀的通知，不清掉其他模块注册的通知（160）。
        await clearOwnPending(center: center)
        let status = await authorizationStatus()
        guard status == .authorized || status == .provisional || status == .ephemeral else {
            lastScheduledCount = 0
            lastError = ""
            lastMessage = status == .denied ? "通知权限已拒绝：已清除本应用旧通知，请在系统设置开启后重试"
                : "尚未授权通知：已清除本应用旧通知"
            return
        }
        let snap = store.dailySnapshot(now: now)
        var scheduled = 0
        var errors: [String] = []
        let cal = { () -> Calendar in
            var c = Calendar(identifier: .gregorian)
            c.timeZone = .current
            return c
        }()
        let today = cal.startOfDay(for: now)

        for rule in prefs.rules where rule.enabled {
            guard !rule.weekdays.isEmpty else { continue }
            // 动态通知内容（159）：按未来 7 天逐条排程，倒计时 / 进度内容不沿用创建时静态快照。
            for offset in 0..<7 {
                guard let day = cal.date(byAdding: .day, value: offset, to: today) else { continue }
                let weekday = Clock.isoWeekday(day)
                guard rule.weekdays.contains(weekday) else { continue }
                var title = rule.title
                var body = rule.body
                let done = max(snap.record.uniqueQuestionCount, snap.record.reviewedCount)
                switch rule.type {
                case "daily_study":
                    if title.isEmpty { title = "今天还有学习任务" }
                    body = "今日目标 " + String(snap.target) + " 题，已完成 " + String(done) + " 题"
                case "due_review":
                    if title.isEmpty { title = "有到期复习" }
                    body = snap.dueRefs.isEmpty ? "今天没有到期复习，可以提前做几道新题" : "有 " + String(snap.dueRefs.count) + " 道题到期复习"
                case "exam_countdown":
                    if title.isEmpty { title = "考试倒计时" }
                    guard snap.examDaysLeft != nil || !snap.examDate.isEmpty else { continue }
                    let nm = snap.examPlanName.isEmpty ? "考试" : snap.examPlanName
                    if let dl0 = snap.examDaysLeft {
                        let dl = dl0 - offset
                        if dl < 0 { continue }
                        body = dl > 0 ? nm + " 还有 " + String(dl) + " 天" : nm + " 今天开考"
                    } else {
                        body = nm
                    }
                case "plan_incomplete":
                    if title.isEmpty { title = "今日计划未完成" }
                    if offset == 0 && done >= snap.target { continue }
                    body = "今日还有 " + String(max(0, snap.target - done)) + " 道任务未完成"
                default:
                    if title.isEmpty { title = "智阅题库" }
                }
                var comps = cal.dateComponents([.year, .month, .day], from: day)
                comps.hour = min(23, max(0, rule.hour))
                comps.minute = min(59, max(0, rule.minute))
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let dayKey = Clock.dayKey(day).replacingOccurrences(of: "-", with: "")
                let id = prefix + rule.id + "-" + dayKey
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                let req = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
                do {
                    try await center.add(req)
                    scheduled += 1
                } catch {
                    errors.append(error.localizedDescription)
                }
            }
        }
        lastScheduledCount = scheduled
        lastError = errors.first ?? ""
        if errors.isEmpty {
            lastMessage = scheduled > 0 ? "已安排 " + String(scheduled) + " 条本地通知" : "当前没有启用的提醒规则"
        } else {
            lastMessage = "部分通知添加失败（成功 " + String(scheduled) + " 条）：" + (errors.first ?? "未知错误")
        }
    }
}
