import Foundation

/// 智能组卷：可解释规则评分 + 可复现随机种子 + 题型/难度配额。
/// 与网页版 `smartBuildWeb` 必须逐位一致（见 docs/v1.6-feature-schema.md）。
enum SmartPaperBuilder {

    /// 确定性 PRNG（mulberry32），与 JS 版实现一致。
    struct Mulberry32 {
        var state: UInt32
        init(seed: UInt32) { state = seed }
        mutating func next() -> Double {
            state = state &+ 0x6D2B79F5
            var t = state
            t = (t ^ (t >> 15)) &* (t | 1)
            t = (t &+ ((t ^ (t >> 7)) &* (t | 61))) ^ t
            return Double(t ^ (t >> 14)) / 4294967296.0
        }
    }

    struct Features: Sendable {
        var w: Double
        var d: Double
        var r: Double
        var k: Double
        var n: Double
        var score: Double
    }

    static let difficultyOrder = ["easy", "medium", "hard"]

    static func preset(_ name: String) -> SmartPaperStrategy {
        switch name {
        case "weak":
            return SmartPaperStrategy(preset: "weak", difficulty: ["easy": 0.2, "medium": 0.4, "hard": 0.4],
                                      sources: ["bank", "wrong"], avoidRecentlyCorrect: true)
        case "exam":
            return SmartPaperStrategy(preset: "exam", difficulty: ["easy": 0.2, "medium": 0.5, "hard": 0.3],
                                      sources: ["bank"], avoidRecentlyCorrect: true)
        case "random":
            return SmartPaperStrategy(preset: "random", difficulty: ["easy": 0.3, "medium": 0.4, "hard": 0.3],
                                      sources: ["bank"], avoidRecentlyCorrect: false)
        default:
            return SmartPaperStrategy(preset: "balanced", difficulty: ["easy": 0.3, "medium": 0.4, "hard": 0.3],
                                      sources: ["bank"], avoidRecentlyCorrect: true)
        }
    }

    static func presetLabel(_ name: String) -> String {
        switch name {
        case "weak": return "薄弱强化"
        case "exam": return "考试模拟"
        case "random": return "随机练习"
        case "custom": return "自定义"
        default: return "均衡练习"
        }
    }

    // MARK: - 候选与特征

    static func resolveLinks(_ knowledge: KnowledgeData, merges: [String: QuestionMerge]) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for (ref, link) in knowledge.links {
            let r = RefMerge.resolve(ref, merges)
            var list = out[r] ?? []
            for id in link.knowledgePointIds where !list.contains(id) { list.append(id) }
            out[r] = list
        }
        return out
    }

    /// 单个来源是否命中某一题。
    static func matchesSource(_ it: QuestionSearchItem, source: String,
                              strategy: SmartPaperStrategy) -> Bool {
        switch source {
        case "bank": return true
        case "wrong": return it.hasWrong
        case "favorite": return it.isFavorite
        case "collection":
            if strategy.collectionId.isEmpty { return !it.collectionIds.isEmpty }
            return it.collectionIds.contains(strategy.collectionId)
        case "review": return it.reviewState != nil
        default: return false
        }
    }

    static func sourceHitCounts(_ items: [QuestionSearchItem], strategy: SmartPaperStrategy) -> [String: Int] {
        var out: [String: Int] = [:]
        for s in strategy.sources {
            out[s] = items.filter { matchesSource($0, source: s, strategy: strategy) }.count
        }
        return out
    }

    static func candidates(_ items: [QuestionSearchItem], strategy: SmartPaperStrategy,
                           merges: [String: QuestionMerge]) -> [QuestionSearchItem] {
        let sources = Set(strategy.sources)
        var seen = Set<String>()
        var out: [QuestionSearchItem] = []
        for it in items {
            let ok: Bool
            if sources.contains("bank") { ok = true }
            else {
                var hit = false
                if sources.contains("wrong") && it.hasWrong { hit = true }
                if sources.contains("favorite") && it.isFavorite { hit = true }
                if sources.contains("collection") {
                    if strategy.collectionId.isEmpty { hit = hit || !it.collectionIds.isEmpty }
                    else { hit = hit || it.collectionIds.contains(strategy.collectionId) }
                }
                if sources.contains("review") && it.reviewState != nil { hit = true }
                ok = hit
            }
            if !ok { continue }
            let resolved = RefMerge.resolve(it.ref, merges)
            if seen.contains(resolved) { continue }
            seen.insert(resolved)
            if resolved == it.ref { out.append(it) }
            else {
                var copy = it
                copy = QuestionSearchItem(
                    ref: resolved, paperId: it.paperId, paperTitle: it.paperTitle, subject: it.subject,
                    question: it.question, isFavorite: it.isFavorite, difficulty: it.difficulty,
                    note: it.note, collectionIds: it.collectionIds, collectionNames: it.collectionNames,
                    hasWrong: it.hasWrong, wrongCount: it.wrongCount, wrongMastered: it.wrongMastered,
                    reviewState: it.reviewState, timesDone: it.timesDone, correctRate: it.correctRate,
                    lastCorrect: it.lastCorrect, lastDoneAt: it.lastDoneAt, searchText: it.searchText)
                out.append(copy)
            }
        }
        return out.sorted { $0.ref < $1.ref }
    }

    static func effectiveDifficulty(_ item: QuestionSearchItem) -> String {
        difficultyOrder.contains(item.difficulty) ? item.difficulty : "medium"
    }

    static func features(_ item: QuestionSearchItem, strategy: SmartPaperStrategy,
                         linkedIds: [String], maxKnowledgeWeight: Double, now: Date) -> Features {
        let w: Double = (item.hasWrong && !item.wrongMastered)
            ? min(1.0, Double(max(0, item.wrongCount)) / 3.0) : 0
        let d: Double
        switch item.difficulty {
        case "hard": d = 1.0
        case "medium": d = 0.6
        case "easy": d = 0.2
        default: d = item.timesDone > 0 ? max(0, min(1, 1 - item.correctRate)) : 0.5
        }
        var r = 0.0
        if let s = item.reviewState {
            if ReviewScheduler.isOverdue(s, now: now) { r = 1.0 }
            else if ReviewScheduler.isDue(s, now: now) { r = 0.9 }
            else if let next = Clock.date(s.nextReviewAt), next.timeIntervalSince(now) <= 7 * 86400 { r = 0.5 }
            else { r = 0.1 }
        }
        var k = 0.0
        if maxKnowledgeWeight > 0.000001 {
            var best = 0.0
            for id in linkedIds {
                if let v = strategy.knowledgeWeights[id], v > best { best = v }
            }
            k = max(0, min(1, best / maxKnowledgeWeight))
        }
        let days: Double
        if item.timesDone == 0 || item.lastDoneAt.isEmpty { days = -1 } else if let dt = Clock.date(item.lastDoneAt) {
            days = max(0, now.timeIntervalSince(dt) / 86400)
        } else { days = 0 }
        var n: Double = days < 0 ? 1.0 : min(1.0, days / 14.0)
        if strategy.avoidRecentlyCorrect, item.lastCorrect == true, days >= 0, days < 7 { n *= 0.2 }
        let raw = 0.35 * w + 0.25 * d + 0.20 * r + 0.10 * k + 0.10 * n
        let score = (raw * 1_000_000).rounded() / 1_000_000
        return Features(w: w, d: d, r: r, k: k, n: n, score: score)
    }

    // MARK: - 配额

    /// 最大余数法：weights 需按确定顺序传入，余数相同时先到先得。
    static func allocate(total: Int, keys: [String], weights: [String: Double]) -> [String: Int] {
        var out: [String: Int] = [:]
        guard total > 0, !keys.isEmpty else { return out }
        let vals = keys.map { max(0, weights[$0] ?? 0) }
        let sum = vals.reduce(0, +)
        guard sum > 0.000001 else { return out }
        var used = 0
        var remainders: [(String, Double)] = []
        for (i, key) in keys.enumerated() {
            let exact = Double(total) * vals[i] / sum
            let base = Int(floor(exact))
            out[key] = base
            used += base
            remainders.append((key, exact - Double(base)))
        }
        var left = total - used
        // 余数降序；相同余数保持 keys 传入顺序
        let sorted = remainders.enumerated().sorted {
            if abs($0.element.1 - $1.element.1) > 1e-12 { return $0.element.1 > $1.element.1 }
            return $0.offset < $1.offset
        }
        var idx = 0
        while left > 0 && !sorted.isEmpty {
            let key = sorted[idx % sorted.count].element.0
            out[key, default: 0] += 1
            left -= 1
            idx += 1
        }
        return out
    }

    static func weightedSample(_ pool: inout [QuestionSearchItem], count: Int, weights: [String: Double],
                               rng: inout Mulberry32) -> [QuestionSearchItem] {
        var picked: [QuestionSearchItem] = []
        guard count > 0 else { return picked }
        var guardCount = 0
        while picked.count < count, !pool.isEmpty, guardCount < 10_000 {
            guardCount += 1
            var total = 0.0
            for it in pool { total += max(0.000001, (weights[it.ref] ?? 0) + 0.02) }
            let r = rng.next() * total
            var acc = 0.0
            var chosen = pool.count - 1
            for (i, it) in pool.enumerated() {
                acc += max(0.000001, (weights[it.ref] ?? 0) + 0.02)
                if r < acc { chosen = i; break }
            }
            picked.append(pool.remove(at: chosen))
        }
        return picked
    }

    // MARK: - 组卷

    struct Result: Sendable {
        var practice: BuiltPractice
        var snapshot: SmartGenerationSnapshot
        var strategy: SmartPaperStrategy
    }

    static func build(items: [QuestionSearchItem], strategy input: SmartPaperStrategy,
                      knowledge: KnowledgeData, merges: [String: QuestionMerge] = [:],
                      filter: PracticeFilter = PracticeFilter(),
                      title: String? = nil, now: Date = Date(),
                      forceSeed: String? = nil) -> Result? {
        var strategy = input
        if let fs = forceSeed, !fs.isEmpty { strategy.seed = fs }
        if strategy.seed.isEmpty {
            strategy.seed = String(HashUtil.fnv1a32Value(String(Int64(now.timeIntervalSince1970 * 1000))))
        }
        let seedValue = UInt32(strategy.seed) ?? HashUtil.fnv1a32Value(strategy.seed)
        var rng = Mulberry32(seed: seedValue)
        let hits = sourceHitCounts(items, strategy: strategy)
        let pool = candidates(items, strategy: strategy, merges: merges)
        guard !pool.isEmpty else { return nil }

        let linkMap = resolveLinks(knowledge, merges: merges)
        let maxKW = strategy.knowledgeWeights.values.max() ?? 0
        var scoreByRef: [String: Double] = [:]
        var diffByRef: [String: String] = [:]
        for it in pool {
            let f = features(it, strategy: strategy, linkedIds: linkMap[it.ref] ?? [],
                             maxKnowledgeWeight: maxKW, now: now)
            scoreByRef[it.ref] = f.score
            diffByRef[it.ref] = effectiveDifficulty(it)
        }
        let total = max(1, strategy.totalQuestions)
        let diffWeights = strategy.difficulty
        let typeWeights = strategy.typeQuotas
        let hasTypeQuota = typeWeights.values.contains { $0 > 0.000001 }

        var selected: [QuestionSearchItem] = []
        var selectedRefs = Set<String>()

        func pickBucket(_ bucket: [QuestionSearchItem], quota: Int) -> [QuestionSearchItem] {
            var remaining = bucket
            var out: [QuestionSearchItem] = []
            let diffKeys = difficultyOrder
            let dAlloc = allocate(total: quota, keys: diffKeys, weights: diffWeights)
            for dk in diffKeys {
                var dPool = remaining.filter { diffByRef[$0.ref] == dk }
                dPool.sort { $0.ref < $1.ref }
                let want = min(dAlloc[dk] ?? 0, dPool.count)
                if want > 0 {
                    let got = weightedSample(&dPool, count: want, weights: scoreByRef, rng: &rng)
                    for g in got {
                        out.append(g)
                        if let i = remaining.firstIndex(where: { $0.ref == g.ref }) { remaining.remove(at: i) }
                    }
                }
            }
            if out.count < quota && !remaining.isEmpty {
                remaining.sort { $0.ref < $1.ref }
                out.append(contentsOf: weightedSample(&remaining, count: quota - out.count,
                                                      weights: scoreByRef, rng: &rng))
            }
            return out
        }

        if hasTypeQuota {
            // 所有候选题型按字典序确定，保证跨端一致
            let allTypes = Array(Set(pool.map { $0.question.type.rawValue })).sorted()
            var tAlloc = allocate(total: total, keys: allTypes, weights: typeWeights)
            // 先按可用数量截断
            for t in allTypes {
                let bucket = pool.filter { $0.question.type.rawValue == t && !selectedRefs.contains($0.ref) }
                let want = min(tAlloc[t] ?? 0, bucket.count)
                let got = pickBucket(bucket, quota: want)
                for g in got { selected.append(g); selectedRefs.insert(g.ref) }
                tAlloc[t] = got.count
            }
            // 配额不足（题型无候选）时把剩余名额按题型字典序补到还有候选的题型
            var left = total - selected.count
            if left > 0 {
                for t in allTypes where left > 0 {
                    let bucket = pool.filter { $0.question.type.rawValue == t && !selectedRefs.contains($0.ref) }
                    if bucket.isEmpty { continue }
                    let got = pickBucket(bucket, quota: min(left, bucket.count))
                    for g in got { selected.append(g); selectedRefs.insert(g.ref) }
                    left = total - selected.count
                }
            }
        } else {
            let got = pickBucket(pool, quota: total)
            for g in got { selected.append(g); selectedRefs.insert(g.ref) }
        }

        // 候选仍不足时全局补齐，绝不重复抽同一道题
        if selected.count < total {
            var rest = pool.filter { !selectedRefs.contains($0.ref) }
            rest.sort { $0.ref < $1.ref }
            let more = weightedSample(&rest, count: total - selected.count, weights: scoreByRef, rng: &rng)
            for g in more { selected.append(g); selectedRefs.insert(g.ref) }
        }
        guard !selected.isEmpty else { return nil }
        selected.sort {
            let a = scoreByRef[$0.ref] ?? 0
            let b = scoreByRef[$1.ref] ?? 0
            if a != b { return a > b }
            return $0.ref < $1.ref
        }

        // 分值归一（0.5 粒度）
        var scores = selected.map { max(0.5, $0.question.score > 0 ? $0.question.score : 5) }
        if strategy.totalScore > 0 && !scores.isEmpty {
            let n = scores.count
            let sum = scores.reduce(0, +)
            if strategy.totalScore >= 0.5 * Double(n) && sum > 0 {
                var out: [Double] = []
                var used = 0.0
                for i in 0..<(n - 1) {
                    let v = max(0.5, ((scores[i] * strategy.totalScore / sum) * 2).rounded() / 2)
                    out.append(v)
                    used += v
                }
                let last = strategy.totalScore - used
                if last >= 0.5 {
                    out.append(last)
                    scores = out
                }
            }
        }

        var qs: [Question] = []
        var refs: [String] = []
        var typeCounts: [String: Int] = [:]
        var diffCounts: [String: Int] = [:]
        for (i, it) in selected.enumerated() {
            var q = it.question
            q.id = it.ref
            q.score = scores[i]
            qs.append(q)
            refs.append(it.ref)
            let t = q.type.rawValue
            typeCounts[t, default: 0] += 1
            let dk = diffByRef[it.ref] ?? "medium"
            diffCounts[dk, default: 0] += 1
        }
        let subjects = Set(selected.map { $0.subject }.filter { !$0.isEmpty })
        let paper = Paper(id: "tmp-" + UUID().uuidString,
                          title: title ?? ("智能组卷 · " + presetLabel(strategy.preset) + "（" + String(qs.count) + " 题）"),
                          subject: subjects.count == 1 ? (subjects.first ?? "") : "",
                          duration: max(5, strategy.duration),
                          summary: "智能组卷，不写回题库",
                          questions: qs)
        var f = filter
        if f.subjects.isEmpty, subjects.count == 1, let s = subjects.first { f.subjects = [s] }
        let snapshot = SmartGenerationSnapshot(candidateCount: pool.count, selectedCount: qs.count,
                                               typeCounts: typeCounts, difficultyCounts: diffCounts,
                                               createdAt: Clock.iso(now), sourceCounts: hits)
        let source = PracticeSource(kind: "smart", filters: f, questionRefs: refs,
                                    collectionId: strategy.collectionId,
                                    smartStrategy: strategy, smartSnapshot: snapshot)
        let practice = BuiltPractice(paper: paper, source: source, mode: strategy.mode)
        return Result(practice: practice, snapshot: snapshot, strategy: strategy)
    }
}
