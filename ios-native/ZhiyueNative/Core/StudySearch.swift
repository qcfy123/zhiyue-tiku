import Foundation

// MARK: - 搜索与筛选

/// 题目搜索条件：iOS 与网页版共用同一套字段语义（见 docs/study-data-schema.md）。
struct QuestionSearchQuery: Codable, Hashable, Sendable {
    var keyword: String = ""
    /// "" = 全部试卷。
    var paperId: String = ""
    /// "" = 全部科目。
    var subject: String = ""
    var types: [String] = []
    var tags: [String] = []
    /// easy / medium / hard / unset
    var difficulty: [String] = []
    /// "" / yes / no
    var favorite: String = ""
    /// "" / wrong / never / mastered / unmastered
    var wrongState: String = ""
    /// "" / none / due / mastered / overdue
    var reviewState: String = ""
    /// "" / undone / done / correct / wrong
    var doneState: String = ""
    /// "" / high / mid / low
    var accuracy: String = ""
    /// "" / 7d / never
    var recent: String = ""
    /// relevance / recent / wrong / accuracy
    var sort: String = "relevance"

    var isEmpty: Bool {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && paperId.isEmpty && subject.isEmpty && types.isEmpty && tags.isEmpty
            && difficulty.isEmpty && favorite.isEmpty && wrongState.isEmpty
            && reviewState.isEmpty && doneState.isEmpty && accuracy.isEmpty && recent.isEmpty
    }

    /// 转成练习组卷用的统一筛选条件。
    func toPracticeFilter() -> PracticeFilter {
        var f = PracticeFilter()
        f.paperIds = paperId.isEmpty ? [] : [paperId]
        f.subjects = subject.isEmpty ? [] : [subject]
        f.types = types
        f.tags = tags
        f.difficulty = difficulty
        f.favorite = favorite == "yes" ? "favorite" : (favorite == "no" ? "notFavorite" : "")
        switch wrongState {
        case "wrong", "never": f.wrongState = wrongState
        case "mastered", "unmastered": f.wrongState = wrongState
        default: break
        }
        f.reviewState = reviewState
        f.doneState = doneState
        f.keyword = keyword
        return f
    }
}

struct QuestionSearchItem: Identifiable, Hashable, Sendable {
    var id: String { ref }
    let ref: String
    let paperId: String
    let paperTitle: String
    let subject: String
    var question: Question
    var isFavorite: Bool
    var difficulty: String
    var note: String
    var collectionIds: [String]
    var collectionNames: [String]
    var hasWrong: Bool
    var wrongCount: Int
    var wrongMastered: Bool
    var reviewState: ReviewState?
    var timesDone: Int
    var correctRate: Double
    var lastCorrect: Bool?
    var lastDoneAt: String
    /// 预先拼好的小写搜索文本（题干 / 选项 / 答案 / 解析 / 标签 / 试卷 / 备注 / 专题）。
    var searchText: String

    var difficultyLabel: String { StudyDifficulty.label(difficulty) }

    var accuracyText: String {
        guard timesDone > 0 else { return "未做过" }
        return "正确率 " + String(format: "%.0f%%", correctRate * 100) + " · 做过 " + String(timesDone) + " 次"
    }
}

/// 全局题目搜索 / 筛选索引。纯计算，不碰 UI，可在后台线程执行。
enum QuestionSearchEngine {

    static func build(papers: [Paper], study: StudyData, wrong: [WrongItem], records: [ExamRecord]) -> [QuestionSearchItem] {
        var wrongByRef: [String: WrongItem] = [:]
        for w in wrong {
            let ref = QuestionRef.make(w.paperId, w.question.id)
            if wrongByRef[ref] == nil { wrongByRef[ref] = w }
        }
        // 集合成员：ref → [collectionId]
        var memberships: [String: [String]] = [:]
        let collectionNames = Dictionary(uniqueKeysWithValues: study.activeCollections.map { ($0.id, $0.name) })
        for item in study.collectionItems.values where !item.isDeleted && collectionNames[item.collectionId] != nil {
            memberships[item.questionRef, default: []].append(item.collectionId)
        }
        // 做题统计：按时间从旧到新累加，最后一次作答结果记在 lastCorrect。
        struct Stat { var times = 0; var correct = 0; var lastCorrect: Bool?; var lastAt = "" }
        var stats: [String: Stat] = [:]
        for rec in records.reversed() {
            let refs = rec.source?.questionRefs
            for (i, item) in rec.items.enumerated() {
                let ref: String
                if let refs, i < refs.count { ref = refs[i] } else { ref = QuestionRef.make(rec.paperId, item.id) }
                var s = stats[ref] ?? Stat()
                s.times += 1
                if item.correct == true { s.correct += 1 }
                s.lastCorrect = item.correct
                s.lastAt = rec.endAt
                stats[ref] = s
            }
        }

        var out: [QuestionSearchItem] = []
        out.reserveCapacity(papers.reduce(0) { $0 + $1.questions.count })
        for p in papers {
            for q in p.questions {
                let ref = QuestionRef.make(p.id, q.id)
                let state = study.userQuestionStates[ref]
                let w = wrongByRef[ref]
                let st = stats[ref]
                let cols = memberships[ref] ?? []
                var item = QuestionSearchItem(
                    ref: ref, paperId: p.id, paperTitle: p.title, subject: p.subject, question: q,
                    isFavorite: state?.isFavorite ?? false,
                    difficulty: state?.difficulty ?? "",
                    note: state?.note ?? "",
                    collectionIds: cols.sorted(),
                    collectionNames: cols.compactMap { collectionNames[$0] }.sorted(),
                    hasWrong: w != nil,
                    wrongCount: w?.wrongCount ?? 0,
                    wrongMastered: w?.mastered ?? false,
                    reviewState: study.reviewStates[ref],
                    timesDone: st?.times ?? 0,
                    correctRate: (st?.times ?? 0) > 0 ? Double(st!.correct) / Double(st!.times) : 0,
                    lastCorrect: st?.lastCorrect,
                    lastDoneAt: st?.lastAt ?? "",
                    searchText: "")
                item.searchText = makeSearchText(item)
                out.append(item)
            }
        }
        return out
    }

    static func makeSearchText(_ item: QuestionSearchItem) -> String {
        var parts: [String] = [
            Markup.plain(item.question.question, imageHint: false),
            item.question.options.joined(separator: " "),
            item.question.answer,
            Markup.plain(item.question.explanation, imageHint: false),
            item.question.tags.joined(separator: " "),
            item.paperTitle, item.subject, item.note,
            item.collectionNames.joined(separator: " ")
        ]
        parts.append(contentsOf: item.question.tags)
        return parts.joined(separator: "\n").lowercased()
    }

    static func matches(_ item: QuestionSearchItem, query: QuestionSearchQuery, now: Date = Date()) -> Bool {
        if !query.paperId.isEmpty && item.paperId != query.paperId { return false }
        if !query.subject.isEmpty && item.subject != query.subject { return false }
        if !query.types.isEmpty && !query.types.contains(item.question.type.rawValue) { return false }
        if !query.tags.isEmpty {
            // 多选标签：命中任意一个即保留（与两端一致的「任一匹配」语义）。
            if !query.tags.contains(where: { item.question.tags.contains($0) }) { return false }
        }
        if !query.difficulty.isEmpty {
            let d = item.difficulty.isEmpty ? "unset" : item.difficulty
            if !query.difficulty.contains(d) { return false }
        }
        if query.favorite == "yes" && !item.isFavorite { return false }
        if query.favorite == "no" && item.isFavorite { return false }
        switch query.wrongState {
        case "wrong": if !item.hasWrong { return false }
        case "never": if item.hasWrong { return false }
        case "mastered": if !(item.hasWrong && item.wrongMastered) { return false }
        case "unmastered": if !(item.hasWrong && !item.wrongMastered) { return false }
        default: break
        }
        switch query.reviewState {
        case "none": if item.reviewState != nil { return false }
        case "due":
            guard let s = item.reviewState, ReviewScheduler.isDue(s, now: now) else { return false }
        case "overdue":
            guard let s = item.reviewState, ReviewScheduler.isOverdue(s, now: now) else { return false }
        case "mastered":
            guard let s = item.reviewState, s.stage >= 5 || s.intervalDays >= 30 else { return false }
        default: break
        }
        switch query.doneState {
        case "undone": if item.timesDone != 0 { return false }
        case "done": if item.timesDone == 0 { return false }
        case "correct": if item.lastCorrect != true { return false }
        case "wrong": if item.lastCorrect != false { return false }
        default: break
        }
        if !query.accuracy.isEmpty {
            guard item.timesDone > 0 else { return false }
            switch query.accuracy {
            case "high": if item.correctRate < 0.8 { return false }
            case "mid": if item.correctRate < 0.6 || item.correctRate >= 0.8 { return false }
            case "low": if item.correctRate >= 0.6 { return false }
            default: break
            }
        }
        if query.recent == "7d" {
            guard let d = Clock.date(item.lastDoneAt), d >= now.addingTimeInterval(-7 * 86_400) else { return false }
        } else if query.recent == "never" {
            if item.timesDone != 0 { return false }
        }
        let kw = query.keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !kw.isEmpty {
            let tokens = kw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            for t in tokens where !item.searchText.contains(t) { return false }
        }
        return true
    }

    static func filter(_ items: [QuestionSearchItem], query: QuestionSearchQuery,
                       now: Date = Date(), collectionRefs: Set<String>? = nil) -> [QuestionSearchItem] {
        var out = items.filter { item in
            if let collectionRefs, !collectionRefs.contains(item.ref) { return false }
            return matches(item, query: query, now: now)
        }
        switch query.sort {
        case "recent":
            out.sort { (Clock.date($0.lastDoneAt) ?? .distantPast) > (Clock.date($1.lastDoneAt) ?? .distantPast) }
        case "wrong":
            out.sort { ($0.wrongCount, $1.correctRate) > ($1.wrongCount, $0.correctRate) }
        case "accuracy":
            out.sort { ($0.timesDone > 0 ? $0.correctRate : 2) < ($1.timesDone > 0 ? $1.correctRate : 2) }
        default:
            break
        }
        return out
    }

    struct HighlightSegment: Equatable {
        let text: String
        let hit: Bool
    }

    /// 把文本按关键词命中切成片段，原生端用 Text 拼接成命中加粗的效果。
    static func highlightSegments(_ text: String, keyword: String) -> [HighlightSegment] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = kw.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return [HighlightSegment(text: text, hit: false)] }
        var out: [HighlightSegment] = []
        var rest = text
        while !rest.isEmpty {
            var best: Range<String.Index>?
            for t in tokens {
                if let r = rest.range(of: t, options: [.caseInsensitive]) {
                    if best == nil || r.lowerBound < best!.lowerBound { best = r }
                }
            }
            guard let hit = best else {
                out.append(HighlightSegment(text: rest, hit: false))
                break
            }
            if hit.lowerBound > rest.startIndex {
                out.append(HighlightSegment(text: String(rest[rest.startIndex..<hit.lowerBound]), hit: false))
            }
            out.append(HighlightSegment(text: String(rest[hit]), hit: true))
            rest = String(rest[hit.upperBound...])
        }
        return out
    }
}

// MARK: - 统一练习组卷

struct BuiltPractice: Identifiable, Hashable {
    let id = UUID()
    let paper: Paper
    let source: PracticeSource
    let mode: String
}

enum PracticeBuilder {

    /// 按条件组一套临时试卷：不写回正式题库，题目引用保留原始 paperId + questionId。
    static func build(items: [QuestionSearchItem], kind: String, filters: PracticeFilter = PracticeFilter(),
                      collectionId: String = "", title: String? = nil, limit: Int = 0,
                      order: String = "original", mode: String = "practice",
                      shuffleOptions: Bool = false) -> BuiltPractice? {
        var seen = Set<String>()
        var list: [QuestionSearchItem] = []
        for it in items where seen.insert(it.ref).inserted { list.append(it) }
        guard !list.isEmpty else { return nil }

        switch order {
        case "random":
            list.shuffle()
        case "weak":
            list.sort {
                if $0.wrongCount != $1.wrongCount { return $0.wrongCount > $1.wrongCount }
                let a = $0.timesDone > 0 ? $0.correctRate : 2
                let b = $1.timesDone > 0 ? $1.correctRate : 2
                if a != b { return a < b }
                return $0.timesDone > $1.timesDone
            }
        default:
            break
        }
        if limit > 0 && list.count > limit { list = Array(list.prefix(limit)) }

        var qs: [Question] = []
        var refs: [String] = []
        for it in list {
            var q = it.question
            // 临时卷的题号用 questionRef 保证跨卷合并后仍唯一；原始 ID 留在 questionRefs 里。
            q.id = it.ref
            if shuffleOptions && (q.type == .single || q.type == .multi) && q.options.count > 1 {
                let old = q.options
                let perm = Array(0..<old.count).shuffled()
                q.options = perm.map { old[$0] }
                if q.type == .single {
                    if let ch = q.answer.trimmingCharacters(in: .whitespaces).uppercased().first,
                       let idx = Grader.letters.firstIndex(of: ch), idx < old.count,
                       let newIdx = perm.firstIndex(of: idx) {
                        q.answer = String(Grader.letters[newIdx])
                    }
                } else {
                    var letters: [Character] = []
                    for ch in q.answer.uppercased() where "ABCDEFGH".contains(ch) {
                        if let idx = Grader.letters.firstIndex(of: ch), idx < old.count,
                           let newIdx = perm.firstIndex(of: idx) {
                            letters.append(Grader.letters[newIdx])
                        }
                    }
                    q.answer = String(letters.sorted())
                }
            }
            qs.append(q)
            refs.append(it.ref)
        }
        let label: String
        switch kind {
        case "wrong": label = "错题重练"
        case "favorite": label = "收藏练习"
        case "collection": label = "专题练习"
        case "filtered": label = "专项练习"
        case "review": label = "今日复习"
        case "random": label = "随机练习"
        default: label = title ?? "练习"
        }
        let paper = Paper(id: "tmp-" + UUID().uuidString,
                          title: title ?? (label + "（" + String(qs.count) + " 题）"),
                          subject: filters.subjects.count == 1 ? filters.subjects[0] : "",
                          duration: max(5, qs.count * 2),
                          summary: "临时练习卷，不写回题库",
                          questions: qs)
        let source = PracticeSource(kind: kind, filters: filters, questionRefs: refs, collectionId: collectionId)
        return BuiltPractice(paper: paper, source: source, mode: mode)
    }
}

// MARK: - 每日学习计划

struct DailyPlanSnapshot {
    var date: String
    var dueRefs: [String]
    var overdueRefs: [String]
    var newRefs: [String]
    var weakRefs: [String]
    var target: Int
    var newLimit: Int
    var reviewLimit: Int
    var record: DailyStudyRecord
    var streakDays: Int
    var examDaysLeft: Int?
    var isStudyDay: Bool
    var examDate: String
    // 1.6.0 考试备考计划
    var examPlanId: String = ""
    var examPlanName: String = ""
    var examPhase: String = ""
    var examPhaseLabel: String = ""
    var examTargetScore: Double = 0
    var estimatedMinutes: Int = 0

    var totalTasks: Int { dueRefs.count + newRefs.count + weakRefs.count }
    var completedCount: Int { max(record.uniqueQuestionCount, record.reviewedCount) }
    var progress: Double {
        let t = max(1, max(target, totalTasks))
        return min(1, Double(completedCount) / Double(t))
    }
}

enum DailyPlanService {

    static func snapshot(now: Date = Date(), plan: DailyPlanConfig,
                         reviewStates: [String: ReviewState], papers: [Paper],
                         wrong: [WrongItem], records: [ExamRecord],
                         dailyRecords: [String: DailyStudyRecord],
                         examPlan: ExamPlan? = nil,
                         knowledgeLinks: [String: [String]] = [:],
                         merges: [String: QuestionMerge] = [:]) -> DailyPlanSnapshot {
        let date = Clock.dayKey(now)
        let today = dailyRecords[date] ?? DailyStudyRecord(date: date)

        // 所有仍存在于题库中的题目引用。
        var existing: Set<String> = []
        var order: [String] = []
        for p in papers {
            for q in p.questions {
                let ref = QuestionRef.make(p.id, q.id)
                existing.insert(ref)
                order.append(ref)
            }
        }

        var dueList: [(ref: String, overdue: Bool, next: Date)] = []
        for (ref, s) in reviewStates where existing.contains(ref) && ReviewScheduler.isDue(s, now: now) {
            let overdue = ReviewScheduler.isOverdue(s, now: now)
            dueList.append((ref, overdue, Clock.date(s.nextReviewAt) ?? .distantPast))
        }
        dueList.sort {
            if $0.overdue != $1.overdue { return $0.overdue && !$1.overdue }
            if $0.next != $1.next { return $0.next < $1.next }
            return $0.ref < $1.ref
        }
        let overdueRefs = dueList.filter { $0.overdue }.map { $0.ref }
        let dueAll = dueList.map { $0.ref }

        // 做过的题（任意一次记录里出现过，解析合并映射）。
        var doneRefs = Set<String>()
        for rec in records {
            if let refs = rec.source?.questionRefs {
                for r in refs { doneRefs.insert(RefMerge.resolve(r, merges)) }
            } else {
                for it in rec.items {
                    doneRefs.insert(RefMerge.resolve(QuestionRef.make(rec.paperId, it.id), merges))
                }
            }
        }

        let sortedWrong = wrong.filter { !$0.mastered }.sorted {
            if $0.wrongCount != $1.wrongCount { return $0.wrongCount > $1.wrongCount }
            return $0.lastAt > $1.lastAt
        }

        var dueRefs: [String] = []
        var newRefs: [String] = []
        var weakRefs: [String] = []
        var activeExam: ExamPlan? = nil
        var phaseCode = ""
        var phaseLabel = ""
        var phaseDaysLeft: Int? = nil

        if let ep = examPlan, ep.effectiveStatus(now: now) == "active" {
            activeExam = ep
        }

        let scopeIds = Set(activeExam?.knowledgePointIds ?? [])
        func inScope(_ ref: String) -> Bool {
            guard !scopeIds.isEmpty else { return true }
            let ids = knowledgeLinks[ref] ?? []
            return ids.contains { scopeIds.contains($0) }
        }

        if let ep = activeExam {
            let dl = ExamPlanService.daysLeft(examAt: ep.examAt, now: now) ?? 0
            let ph = ExamPlanService.phase(daysLeft: dl)
            phaseCode = ph.code
            phaseLabel = ph.label
            phaseDaysLeft = dl
            let ratios: ExamPlanStrategy = ep.strategy.sum > 0.000001 ? ep.strategy.normalized : ph.strategy
            let timeBudget = max(1, Int(floor(Double(max(5, ep.dailyMinutes)) / 2.0)))
            let totalTarget = min(max(1, plan.dailyQuestionTarget), timeBudget)
            let reviewLimit = max(1, plan.reviewLimit)
            let newLimit = max(0, plan.newQuestionLimit)
            let newAll = order.filter { !doneRefs.contains($0) && reviewStates[$0] == nil && inScope($0) }
            var weakAll: [String] = []
            for w in sortedWrong {
                let ref = RefMerge.resolve(QuestionRef.make(w.paperId, w.question.id), merges)
                guard existing.contains(ref), inScope(ref), !weakAll.contains(ref) else { continue }
                weakAll.append(ref)
            }
            let dueCap = min(reviewLimit, totalTarget)
            var dueWant = Int((Double(totalTarget) * ratios.reviewRatio).rounded())
            if ratios.reviewRatio > 0 && dueWant < 1 { dueWant = 1 }
            dueRefs = Array(dueAll.prefix(min(dueCap, dueWant)))
            let remainAfterDue = max(0, totalTarget - dueRefs.count)
            var weakWant = Int((Double(totalTarget) * ratios.weakRatio).rounded())
            if ratios.weakRatio > 0 && weakWant < 1 { weakWant = 1 }
            let weakPool = weakAll.filter { !dueRefs.contains($0) }
            weakRefs = Array(weakPool.prefix(min(remainAfterDue, weakWant)))
            let remainAfterWeak = max(0, totalTarget - dueRefs.count - weakRefs.count)
            var newWant = Int((Double(totalTarget) * ratios.newRatio).rounded())
            if ratios.newRatio > 0 && newWant < 1 { newWant = 1 }
            let newPool = newAll.filter { !dueRefs.contains($0) && !weakRefs.contains($0) }
            newRefs = Array(newPool.prefix(min(remainAfterWeak, min(newLimit, newWant))))
            // 剩余额度按「到期 → 薄弱 → 新题」补齐
            var left = totalTarget - dueRefs.count - weakRefs.count - newRefs.count
            if left > 0 {
                for r in dueAll where left > 0 && dueRefs.count < dueCap && !dueRefs.contains(r) {
                    dueRefs.append(r); left -= 1
                }
            }
            if left > 0 {
                for r in weakPool where left > 0 && !weakRefs.contains(r) {
                    weakRefs.append(r); left -= 1
                }
            }
            if left > 0 && newRefs.count < newLimit {
                for r in newPool where left > 0 && newRefs.count < newLimit && !newRefs.contains(r) {
                    newRefs.append(r); left -= 1
                }
            }
        } else {
            dueRefs = Array(dueAll.prefix(max(1, plan.reviewLimit)))
            let remaining = max(0, plan.dailyQuestionTarget - dueRefs.count)
            if plan.newQuestionLimit > 0 && remaining > 0 {
                for ref in order where !doneRefs.contains(ref) && reviewStates[ref] == nil {
                    newRefs.append(ref)
                    if newRefs.count >= min(plan.newQuestionLimit, remaining) { break }
                }
            }
            let blocked = Set(dueRefs)
            let remainAfterNew = max(0, remaining - newRefs.count)
            if remainAfterNew > 0 {
                for w in sortedWrong {
                    let ref = RefMerge.resolve(QuestionRef.make(w.paperId, w.question.id), merges)
                    guard existing.contains(ref), !blocked.contains(ref), !newRefs.contains(ref),
                          !weakRefs.contains(ref) else { continue }
                    weakRefs.append(ref)
                    if weakRefs.count >= remainAfterNew { break }
                }
            }
        }

        // 连续学习天数：从今天（或昨天）往前数有作答 / 复习记录的天数。
        var streak = 0
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let cursor = now
        for offset in 0..<366 {
            guard let d = cal.date(byAdding: .day, value: -offset, to: cursor) else { break }
            let key = Clock.dayKey(d)
            let r = dailyRecords[key]
            let active = (r?.answerCount ?? 0) > 0 || (r?.reviewedCount ?? 0) > 0 || (r?.practiceCount ?? 0) > 0
            if active { streak += 1 }
            else if offset == 0 { continue }   // 今天还没学不算断签
            else { break }
        }

        var daysLeft: Int? = nil
        if let dl = phaseDaysLeft {
            daysLeft = dl
        } else if !plan.examDate.isEmpty {
            let df = DateFormatter()
            df.calendar = cal
            df.timeZone = .current
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyy-MM-dd"
            if let exam = df.date(from: plan.examDate) {
                let startOfToday = cal.startOfDay(for: now)
                let startOfExam = cal.startOfDay(for: exam)
                daysLeft = cal.dateComponents([.day], from: startOfToday, to: startOfExam).day
            }
        }
        let isStudyDay = plan.enabled && plan.weekdays.contains(Clock.isoWeekday(now))
        let totalCount = dueRefs.count + newRefs.count + weakRefs.count
        var snap = DailyPlanSnapshot(date: date, dueRefs: dueRefs, overdueRefs: overdueRefs,
                                     newRefs: newRefs, weakRefs: weakRefs,
                                     target: plan.dailyQuestionTarget, newLimit: plan.newQuestionLimit,
                                     reviewLimit: plan.reviewLimit, record: today, streakDays: streak,
                                     examDaysLeft: daysLeft, isStudyDay: isStudyDay,
                                     examDate: activeExam.map { String($0.examAt.prefix(10)) } ?? plan.examDate)
        if let ep = activeExam {
            snap.examPlanId = ep.id
            snap.examPlanName = ep.name
            snap.examPhase = phaseCode
            snap.examPhaseLabel = phaseLabel
            snap.examTargetScore = ep.targetScore
            snap.estimatedMinutes = totalCount * 2
        }
        return snap
    }
}
