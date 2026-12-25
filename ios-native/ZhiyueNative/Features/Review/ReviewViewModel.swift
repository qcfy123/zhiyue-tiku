import Foundation

struct ReviewCardItem: Identifiable, Hashable {
    var id: String { ref }
    let ref: String
    let paperId: String
    let paperTitle: String
    let question: Question
    let state: ReviewState
    let overdue: Bool
}

struct ReviewRun: Identifiable, Hashable {
    let id = UUID()
    var refs: [String]
    var title: String
}

@MainActor
@Observable
final class ReviewViewModel {
    private let store: AppStore

    var run: ReviewRun?
    var historyFilterRating = ""   // "" / again / hard / good / easy

    @ObservationIgnored private var cachedCards: [ReviewCardItem] = []
    @ObservationIgnored private var cacheKey = ""
    @ObservationIgnored private var cachedSnapshot: DailyPlanSnapshot?
    @ObservationIgnored private var snapshotKey = ""

    init(store: AppStore) {
        self.store = store
    }

    private func refreshCacheIfNeeded() {
        let key = String(store.papersRevision) + "|" + String(store.studyRevision)
        guard cacheKey != key else { return }
        cacheKey = key
        var map: [String: (Paper, Question)] = [:]
        for p in store.papers {
            for q in p.questions { map[QuestionRef.make(p.id, q.id)] = (p, q) }
        }
        var out: [ReviewCardItem] = []
        for (ref, st) in store.study.reviewStates {
            guard let pair = map[ref] else { continue }
            out.append(ReviewCardItem(ref: ref, paperId: pair.0.id, paperTitle: pair.0.title,
                                      question: pair.1, state: st,
                                      overdue: ReviewScheduler.isOverdue(st)))
        }
        cachedCards = out.sorted {
            let a = $0.state.nextReviewAt
            let b = $1.state.nextReviewAt
            if $0.overdue != $1.overdue { return $0.overdue && !$1.overdue }
            if a != b { return a < b }
            return $0.ref < $1.ref
        }
    }

    var allCards: [ReviewCardItem] {
        refreshCacheIfNeeded()
        return cachedCards
    }

    var dueCards: [ReviewCardItem] {
        let now = Date()
        return allCards.filter { ReviewScheduler.isDue($0.state, now: now) }
    }

    var upcomingCards: [ReviewCardItem] {
        let now = Date()
        return allCards.filter { !ReviewScheduler.isDue($0.state, now: now) }
    }

    var snapshot: DailyPlanSnapshot {
        let minute = Int(Date().timeIntervalSince1970 / 60)
        let key = String(store.papersRevision) + "|" + String(store.wrongRevision) + "|"
            + String(store.studyRevision) + "|" + String(store.recordsRevision) + "|" + Clock.dayKey()
            + "|" + String(minute)
        if cachedSnapshot == nil || snapshotKey != key {
            cachedSnapshot = store.dailySnapshot()
            snapshotKey = key
        }
        return cachedSnapshot!
    }

    /// 今日复习队列：与每日计划快照一致，按逾期优先并受 reviewLimit 截断。
    var dueCount: Int { snapshot.dueRefs.count }
    var overdueCount: Int {
        let ids = Set(snapshot.dueRefs)
        return dueCards.filter { $0.overdue && ids.contains($0.ref) }.count
    }
    var hasAnyReview: Bool { !allCards.isEmpty }

    func startDue() {
        let refs = snapshot.dueRefs
        guard !refs.isEmpty else { store.toast("今天没有到期的复习"); return }
        run = ReviewRun(refs: refs, title: "今日复习")
    }

    func startSingle(_ ref: String) {
        run = ReviewRun(refs: [ref], title: "单题复习")
    }

    /// 一键把未掌握的错题加入复习队列（已加入的不重复）。
    func addUnmasteredWrongToReview() {
        let refs = store.wrong.filter { !$0.mastered }.map { QuestionRef.make($0.paperId, $0.question.id) }
        var added = 0
        for ref in refs where store.study.reviewStates[ref] == nil {
            store.addToReview(ref)
            added += 1
        }
        store.toast(added > 0 ? "已把 " + String(added) + " 道未掌握错题加入复习" : "未掌握错题都已在复习队列中")
    }

    var historyEvents: [ReviewEvent] {
        let list = historyFilterRating.isEmpty
            ? store.reviewEvents()
            : store.reviewEvents().filter { $0.rating == historyFilterRating }
        return list
    }

    func questionLabel(for ref: String) -> String {
        let resolved = store.resolveRef(ref)
        if let parsed = QuestionRef.parse(resolved),
           let i = store.indexOfPaper(parsed.paperId), i < store.papers.count {
            let p = store.papers[i]
            if let q = p.questions.first(where: { $0.id == parsed.questionId }) {
                let plain = Markup.plain(q.question, imageHint: false)
                return plain.count > 46 ? String(plain.prefix(46)) + "…" : plain
            }
        }
        // 原题删除：用事件里保存的题目快照摘要，而不是只显示内部 ref（151）。
        if let e = historyEvents.first(where: { $0.questionRef == ref || $0.questionRef == resolved }),
           !e.questionPreview.isEmpty { return e.questionPreview }
        return "题目已删除"
    }

    func paperTitle(for ref: String) -> String {
        let resolved = store.resolveRef(ref)
        if let parsed = QuestionRef.parse(resolved),
           let i = store.indexOfPaper(parsed.paperId), i < store.papers.count {
            return store.papers[i].title
        }
        if let e = historyEvents.first(where: { $0.questionRef == ref || $0.questionRef == resolved }),
           !e.paperTitle.isEmpty { return e.paperTitle }
        return ""
    }
}
