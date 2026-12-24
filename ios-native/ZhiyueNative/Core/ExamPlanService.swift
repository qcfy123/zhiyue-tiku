import Foundation

/// 考试备考计划：阶段判断、倒计时与默认策略（与网页端一致）。
enum ExamPlanService {

    struct Phase: Sendable {
        var code: String
        var label: String
        var strategy: ExamPlanStrategy
    }

    static func examDate(_ plan: ExamPlan) -> Date? { plan.examDate() }

    /// 本地日历日差：今天 0 点 → 考试日 0 点。
    static func daysLeft(examAt: String, now: Date = Date()) -> Int? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        var exam: Date? = Clock.date(examAt)
        if exam == nil {
            if let d = df.date(from: String(examAt.prefix(10))) {
                // 日期型按当天 0 点处理
                exam = cal.startOfDay(for: d)
            }
        }
        guard let e = exam else { return nil }
        let a = cal.startOfDay(for: now)
        let b = cal.startOfDay(for: e)
        return cal.dateComponents([.day], from: a, to: b).day
    }

    static func phase(daysLeft: Int) -> Phase {
        if daysLeft > 30 {
            return Phase(code: "foundation", label: "基础积累",
                         strategy: ExamPlanStrategy(reviewRatio: 0.2, weakRatio: 0.3, newRatio: 0.5))
        }
        if daysLeft >= 15 {
            return Phase(code: "reinforce", label: "强化提升",
                         strategy: ExamPlanStrategy(reviewRatio: 0.3, weakRatio: 0.4, newRatio: 0.3))
        }
        if daysLeft >= 7 {
            return Phase(code: "sprint", label: "模拟冲刺",
                         strategy: ExamPlanStrategy(reviewRatio: 0.4, weakRatio: 0.4, newRatio: 0.2))
        }
        if daysLeft >= 1 {
            return Phase(code: "final", label: "考前回顾",
                         strategy: ExamPlanStrategy(reviewRatio: 0.6, weakRatio: 0.4, newRatio: 0.0))
        }
        if daysLeft == 0 {
            return Phase(code: "exam_day", label: "考试当天",
                         strategy: ExamPlanStrategy(reviewRatio: 0.5, weakRatio: 0.5, newRatio: 0.0))
        }
        return Phase(code: "finished", label: "已结束",
                     strategy: ExamPlanStrategy(reviewRatio: 0, weakRatio: 0, newRatio: 0))
    }

    static func phaseLabel(_ code: String) -> String {
        switch code {
        case "foundation": return "基础积累"
        case "reinforce": return "强化提升"
        case "sprint": return "模拟冲刺"
        case "final": return "考前回顾"
        case "exam_day": return "考试当天"
        case "finished": return "已结束"
        default: return ""
        }
    }

    static func effectiveStatus(_ plan: ExamPlan, now: Date = Date()) -> String {
        plan.effectiveStatus(now: now)
    }
}
