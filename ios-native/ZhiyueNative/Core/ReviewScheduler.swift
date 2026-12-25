import Foundation

extension Clock {
    /// 固定 UTC 输出 ISO8601（与网页版 `toISOString()` 字段一致）。
    static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f.string(from: date)
    }

    /// 设备本地日期键 yyyy-MM-dd：每日计划按用户本地日历日统计。
    static func dayKey(_ date: Date = Date()) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    /// 周一 = 1 … 周日 = 7。
    static func isoWeekday(_ date: Date = Date()) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let wd = cal.component(.weekday, from: date)
        return wd == 1 ? 7 : wd - 1
    }
}

/// 间隔复习调度器。
///
/// 纯函数、可重放、可测试；网页版 `自动批改网页.html` 里的 `ReviewScheduler` 必须使用
/// 同一套参数与规则（见 docs/study-data-schema.md 的测试向量），两端结果必须一致。
enum ReviewScheduler {
    static let algorithmVersion = 1
    static let minEase = 1.3
    static let maxEase = 3.2
    static let maxStage = 7
    /// Again：10 分钟后重新出现。
    static let againDelay: TimeInterval = 600
    static let newEase = 2.5

    static func freshState(questionRef: String, dueNow: Bool = true) -> ReviewState {
        ReviewState(questionRef: questionRef, stage: 0, repetitions: 0, intervalDays: 0,
                    easeFactor: newEase, lastReviewedAt: "",
                    nextReviewAt: dueNow ? Clock.isoMillis() : "", lastRating: "",
                    lapseCount: 0, updatedAt: Clock.isoMillis(), algorithmVersion: algorithmVersion)
    }

    /// 根据上次状态与本次评价计算新状态，并生成一条可合并的复习事件。
    static func schedule(current: ReviewState?, rating: ReviewRating,
                         reviewedAt: Date = Date(), answerCorrect: Bool? = nil) -> (state: ReviewState, event: ReviewEvent) {
        let base = current ?? ReviewState(questionRef: "")
        let prevInterval = base.intervalDays
        let prevStage = base.stage
        let prevEase = base.easeFactor
        var stage = base.stage
        var reps = base.repetitions
        var interval = base.intervalDays
        var ease = base.easeFactor
        var lapse = base.lapseCount
        let next: Date

        switch rating {
        case .again:
            stage = 0
            reps = 0
            interval = 0
            ease = max(minEase, ease - 0.2)
            lapse += 1
            next = reviewedAt.addingTimeInterval(againDelay)
        case .hard:
            stage = min(maxStage, max(1, stage))
            reps += 1
            ease = max(minEase, ease - 0.15)
            interval = prevInterval <= 0 ? 1 : max(1, (prevInterval * 1.2).rounded())
            next = reviewedAt.addingTimeInterval(interval * 86_400)
        case .good:
            stage = min(maxStage, stage + 1)
            reps += 1
            interval = prevInterval <= 0 ? 1 : max(prevInterval + 1, (prevInterval * ease).rounded())
            next = reviewedAt.addingTimeInterval(interval * 86_400)
        case .easy:
            stage = min(maxStage, stage + 2)
            reps += 1
            ease = min(maxEase, ease + 0.15)
            interval = prevInterval <= 0 ? 3 : max(prevInterval + 2, (prevInterval * ease * 1.3).rounded())
            next = reviewedAt.addingTimeInterval(interval * 86_400)
        }

        let atText = Clock.isoMillis(reviewedAt)
        let state = ReviewState(questionRef: base.questionRef, stage: stage, repetitions: reps,
                                intervalDays: interval, easeFactor: ease,
                                lastReviewedAt: atText, nextReviewAt: Clock.isoMillis(next),
                                lastRating: rating.rawValue, lapseCount: lapse,
                                updatedAt: atText, algorithmVersion: algorithmVersion)
        let event = ReviewEvent(questionRef: base.questionRef, rating: rating.rawValue,
                                reviewedAt: atText, prevIntervalDays: prevInterval,
                                newIntervalDays: interval, prevStage: prevStage, newStage: stage,
                                prevEase: prevEase, newEase: ease,
                                answerCorrect: answerCorrect, algorithmVersion: algorithmVersion)
        return (state, event)
    }

    /// 由复习事件按时间顺序重放，得到确定的最新状态。
    /// 多设备离线复习后合并事件，再用它重算状态，避免「最后写入者获胜」丢历史。
    static func replay(events: [ReviewEvent]) -> ReviewState? {
        let sorted = events.sorted {
            let a = Clock.date($0.reviewedAt) ?? .distantPast
            let b = Clock.date($1.reviewedAt) ?? .distantPast
            if a != b { return a < b }
            return $0.id < $1.id
        }
        guard let first = sorted.first else { return nil }
        // 事件被历史上限裁剪后，首条事件的 prev* 字段仍保留裁剪前的状态：
        // 用它作为重放起点，避免从零重放导致间隔/难度回退。
        var state = ReviewState(questionRef: first.questionRef,
                                stage: max(0, first.prevStage),
                                repetitions: max(0, first.prevStage),
                                intervalDays: max(0, first.prevIntervalDays),
                                easeFactor: first.prevEase > 0 ? first.prevEase : newEase,
                                lastReviewedAt: "", nextReviewAt: "",
                                lastRating: "", lapseCount: 0,
                                updatedAt: first.reviewedAt)
        for e in sorted {
            guard let rating = ReviewRating(rawValue: e.rating) else { continue }
            let at = Clock.date(e.reviewedAt) ?? Date()
            state.questionRef = e.questionRef
            state = schedule(current: state, rating: rating, reviewedAt: at,
                             answerCorrect: e.answerCorrect).state
        }
        return state
    }

    static func replayAll(events: [ReviewEvent]) -> [String: ReviewState] {
        var byRef: [String: [ReviewEvent]] = [:]
        for e in events where !e.questionRef.isEmpty {
            byRef[e.questionRef, default: []].append(e)
        }
        var out: [String: ReviewState] = [:]
        for (ref, list) in byRef {
            if let s = replay(events: list) { out[ref] = s }
        }
        return out
    }

    /// 是否到期：nextReviewAt 为空（刚加入）也算到期。
    static func isDue(_ state: ReviewState, now: Date = Date()) -> Bool {
        guard let next = Clock.date(state.nextReviewAt), !state.nextReviewAt.isEmpty else { return true }
        return next <= now
    }

    static func isOverdue(_ state: ReviewState, now: Date = Date()) -> Bool {
        guard let next = Clock.date(state.nextReviewAt), !state.nextReviewAt.isEmpty else { return false }
        let today = Clock.dayKey(now)
        return Clock.dayKey(next) < today && next < now
    }
}
