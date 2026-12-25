import Foundation

/// 学习报告与知识点掌握度计算：纯函数，两端公式一致（见 docs/v1.6-feature-schema.md 第 8 节）。
enum ReportEngine {

    private struct RefStat {
        var attempts = 0
        var correct = 0
    }

    private static func recordRef(_ rec: ExamRecord, _ idx: Int, _ item: RecordItem,
                                  _ merges: [String: QuestionMerge]) -> String {
        let raw: String
        if let refs = rec.source?.questionRefs, idx < refs.count {
            raw = refs[idx]
        } else {
            raw = QuestionRef.make(rec.paperId, item.id)
        }
        return RefMerge.resolve(raw, merges)
    }

    private static func recordDate(_ rec: ExamRecord) -> Date {
        Clock.date(rec.endAt) ?? Clock.date(rec.startAt) ?? .distantPast
    }

    private static func dayFormatter(_ format: String) -> DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.calendar = Calendar(identifier: .gregorian)
        df.timeZone = .current
        df.dateFormat = format
        return df
    }

    /// 解析时间段：start（nil = 全部）、上一相邻窗口。
    private static func range(_ period: String, now: Date) -> (start: Date?, prevStart: Date?, prevEnd: Date?) {
        switch period {
        case "7d":
            let start = now.addingTimeInterval(-7 * 86400)
            return (start, now.addingTimeInterval(-14 * 86400), start)
        case "30d":
            let start = now.addingTimeInterval(-30 * 86400)
            return (start, now.addingTimeInterval(-60 * 86400), start)
        default:
            return (nil, now.addingTimeInterval(-60 * 86400), now.addingTimeInterval(-30 * 86400))
        }
    }

    private static func inWindow(_ d: Date, start: Date?, end: Date) -> Bool {
        if d > end { return false }
        if let s = start, d < s { return false }
        return true
    }

    static func build(period: String = "all", now: Date, papers: [Paper], wrong: [WrongItem],
                      records: [ExamRecord], study: StudyData, knowledge: KnowledgeData,
                      aiAnalyses: [WrongAnswerAnalysis] = [],
                      merges: [String: QuestionMerge] = [:],
                      onlyKnowledgePointId: String? = nil) -> KnowledgeReportData {
        var out = KnowledgeReportData(period: period)
        let rng = range(period, now: now)

        // 当前题库引用集合（已解析合并）
        var existingRefs = Set<String>()
        for p in papers { for q in p.questions { existingRefs.insert(RefMerge.resolve(QuestionRef.make(p.id, q.id), merges)) } }

        // 关联表：解析后的 ref → 知识点 id 列表
        var linkMap: [String: [String]] = [:]
        for (ref, link) in knowledge.links where !link.knowledgePointIds.isEmpty {
            let r = RefMerge.resolve(ref, merges)
            var list = linkMap[r] ?? []
            for id in link.knowledgePointIds where !list.contains(id) { list.append(id) }
            linkMap[r] = list
        }
        // 复习状态：解析后的 ref → 状态（最新 updatedAt 优先）
        var reviewMap: [String: ReviewState] = [:]
        for (ref, st) in study.reviewStates {
            let r = RefMerge.resolve(ref, merges)
            if let old = reviewMap[r] {
                let a = Clock.date(old.updatedAt) ?? .distantPast
                let b = Clock.date(st.updatedAt) ?? .distantPast
                if b >= a { reviewMap[r] = st }
            } else { reviewMap[r] = st }
        }
        // 错题：解析后的 ref → 错题（未掌握优先）
        var wrongMap: [String: WrongItem] = [:]
        for w in wrong {
            let r = RefMerge.resolve(QuestionRef.make(w.paperId, w.question.id), merges)
            if let old = wrongMap[r] {
                if old.mastered && !w.mastered { wrongMap[r] = w }
            } else { wrongMap[r] = w }
        }

        var refStats: [String: RefStat] = [:]
        var totalGraded = 0
        var totalCorrect = 0
        var totalUsedSec = 0
        var distinctRefs = Set<String>()
        var prevGraded = 0
        var prevCorrect = 0

        // 趋势分桶
        let cal = { () -> Calendar in
            var c = Calendar(identifier: .gregorian)
            c.timeZone = .current
            return c
        }()
        let today = cal.startOfDay(for: now)
        struct Bucket {
            var key: String
            var label: String
            var start: Date
            var end: Date
            var answered: Int = 0
            var correct: Int = 0
        }
        var daily: [Bucket] = []
        let dayDF = dayFormatter("MM-dd")
        for offset in stride(from: 6, through: 0, by: -1) {
            if let d = cal.date(byAdding: .day, value: -offset, to: today),
               let end = cal.date(byAdding: .day, value: 1, to: d) {
                daily.append(Bucket(key: Clock.dayKey(d), label: dayDF.string(from: d), start: d, end: end))
            }
        }
        let weekday = Clock.isoWeekday(now)
        let weekStartToday = cal.date(byAdding: .day, value: -(weekday - 1), to: today) ?? today
        var weekly: [Bucket] = []
        for offset in stride(from: 7, through: 0, by: -1) {
            if let s = cal.date(byAdding: .day, value: -7 * offset, to: weekStartToday),
               let e = cal.date(byAdding: .day, value: 7, to: s) {
                let label = dayDF.string(from: s)
                weekly.append(Bucket(key: "W" + Clock.dayKey(s), label: label, start: s, end: e))
            }
        }
        var monthly: [Bucket] = []
        let monthDF = dayFormatter("yyyy-MM")
        let comps = cal.dateComponents([.year, .month], from: now)
        if let curMonth = cal.date(from: comps) {
            for offset in stride(from: 5, through: 0, by: -1) {
                if let s = cal.date(byAdding: .month, value: -offset, to: curMonth),
                   let e = cal.date(byAdding: .month, value: 1, to: s) {
                    monthly.append(Bucket(key: monthDF.string(from: s), label: monthDF.string(from: s), start: s, end: e))
                }
            }
        }

        func addToBuckets(_ d: Date, correct: Bool) {
            for i in daily.indices where d >= daily[i].start && d < daily[i].end {
                daily[i].answered += 1
                if correct { daily[i].correct += 1 }
            }
            for i in weekly.indices where d >= weekly[i].start && d < weekly[i].end {
                weekly[i].answered += 1
                if correct { weekly[i].correct += 1 }
            }
            for i in monthly.indices where d >= monthly[i].start && d < monthly[i].end {
                monthly[i].answered += 1
                if correct { monthly[i].correct += 1 }
            }
        }

        for rec in records {
            let d = recordDate(rec)
            let inCur = inWindow(d, start: rng.start, end: now)
            let inPrev = inWindow(d, start: rng.prevStart, end: rng.prevEnd ?? .distantPast)
            if !inCur && !inPrev { continue }
            var recGraded = 0
            for (i, it) in rec.items.enumerated() {
                guard let cor = it.correct else { continue }
                let ref = recordRef(rec, i, it, merges)
                if inPrev {
                    prevGraded += 1
                    if cor { prevCorrect += 1 }
                }
                if inCur {
                    totalGraded += 1
                    if cor { totalCorrect += 1 }
                    distinctRefs.insert(ref)
                    var st = refStats[ref] ?? RefStat()
                    st.attempts += 1
                    if cor { st.correct += 1 }
                    refStats[ref] = st
                    recGraded += 1
                    addToBuckets(d, correct: cor)
                }
            }
            if inCur && recGraded > 0 { totalUsedSec += max(0, rec.usedSec) }
        }
        out.answeredCount = totalGraded
        out.questionCount = distinctRefs.count
        out.accuracy = totalGraded > 0 ? Double(totalCorrect) / Double(totalGraded) : 0
        out.avgSeconds = totalGraded > 0 ? Double(totalUsedSec) / Double(totalGraded) : 0
        if prevGraded > 0 && totalGraded > 0 {
            out.hasProgress = true
            out.progressDelta = out.accuracy - Double(prevCorrect) / Double(prevGraded)
        } else {
            out.hasProgress = false
            out.progressDelta = 0
        }
        func convert(_ list: [Bucket]) -> [TrendBucket] {
            list.map { b in
                TrendBucket(key: b.key, label: b.label, answered: b.answered, correct: b.correct,
                            accuracy: b.answered > 0 ? Double(b.correct) / Double(b.answered) : 0)
            }
        }
        out.daily = convert(daily)
        out.weekly = convert(weekly)
        out.monthly = convert(monthly)

        // 知识点掌握度
        let ratingScore: [String: Double] = ["again": 0, "hard": 0.4, "good": 0.8, "easy": 1.0]
        var weakSet = Set<String>()
        for kp in knowledge.activePoints where onlyKnowledgePointId == nil || kp.id == onlyKnowledgePointId {
            let linked = existingRefs.filter { linkMap[$0]?.contains(kp.id) ?? false }.sorted()
            var attempts = 0
            var correct = 0
            var doneSet = Set<String>()
            for ref in linked {
                if let st = refStats[ref] { attempts += st.attempts; correct += st.correct; doneSet.insert(ref) }
            }
            let acc = attempts > 0 ? Double(correct) / Double(attempts) : 0
            var reviewSum = 0.0
            var reviewN = 0
            var reviewedRefs = Set<String>()
            var overdueN = 0
            for ref in linked {
                guard let s = reviewMap[ref], !s.lastReviewedAt.isEmpty else { continue }
                var v = ratingScore[s.lastRating] ?? 0
                if ReviewScheduler.isOverdue(s, now: now) { v *= 0.5; overdueN += 1 }
                else if ReviewScheduler.isDue(s, now: now) { v *= 0.75 }
                reviewSum += v
                reviewN += 1
                reviewedRefs.insert(ref)
            }
            let reviewScore = reviewN > 0 ? reviewSum / Double(reviewN) : 0
            let coverage = linked.isEmpty ? 0 : Double(doneSet.count) / Double(linked.count)
            let mastery = max(0, min(1, 0.55 * acc + 0.25 * reviewScore + 0.20 * coverage))
            let sample = doneSet.count
            let status: String
            if sample < 5 { status = "insufficient" }
            else if mastery >= 0.85 { status = "mastered" }
            else if mastery >= 0.70 { status = "basic" }
            else if mastery >= 0.50 { status = "needs_boost" }
            else { status = "weak" }
            // 遗忘风险
            let overdueRatio = reviewedRefs.isEmpty ? 0 : Double(overdueN) / Double(reviewedRefs.count)
            var wrongN = 0, unmasteredN = 0
            for ref in linked {
                if let w = wrongMap[ref] { wrongN += 1; if !w.mastered { unmasteredN += 1 } }
            }
            let wrongRatio = wrongN > 0 ? Double(unmasteredN) / Double(wrongN) : 0
            let risk = max(0, min(1, 0.4 * overdueRatio + 0.35 * (1 - acc) + 0.25 * wrongRatio))
            out.mastery.append(KnowledgeMastery(id: kp.id, name: kp.name, totalQuestions: linked.count,
                                               sampleCount: sample, accuracy: acc, reviewScore: reviewScore,
                                               coverage: coverage, mastery: mastery, status: status,
                                               risk: risk, linkedRefs: linked))
            if status == "weak" { for r in linked { weakSet.insert(r) } }
        }
        out.mastery.sort { a, b in
            if a.mastery != b.mastery { return a.mastery < b.mastery }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        out.weakRefs = weakSet.sorted()

        // 错误类型统计
        var errCount: [String: Int] = [:]
        for a in aiAnalyses {
            let d = Clock.date(a.createdAt) ?? .distantPast
            guard inWindow(d, start: rng.start, end: now) else { continue }
            errCount[a.effectiveErrorType, default: 0] += 1
        }
        out.errorTypes = errCount.map { ErrorTypeCount(id: $0.key, label: AnalysisErrorType.label($0.key), count: $0.value) }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.id < $1.id
            }
        return out
    }

    /// 题目内容哈希（与 AI 分析缓存键一致）。
    static func questionHash(_ q: Question) -> String {
        let raw = [q.type.rawValue, q.question, q.options.joined(separator: "\u{1}"),
                   q.answer, q.explanation, q.tags.joined(separator: ",")].joined(separator: "\u{2}")
        return HashUtil.fnv1a32(raw)
    }
}
