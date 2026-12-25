import Foundation

// MARK: - AppStore 的学习数据操作
//
// 收藏、笔记、难度、专题、复习、每日计划全部走这里，页面不直接改 study 内部数组，
// 保证任何一个入口修改后，搜索、专题统计、复习队列、云同步读到的是同一份数据。

extension AppStore {

    // MARK: 默认专题

    /// 首次建立学习数据时预置三个可改名 / 可删除的默认专题；用户删光后（留墓碑）不会反复重建。
    func ensureDefaultCollections() {
        guard study.collections.isEmpty else { return }
        let now = Clock.iso()
        let defs: [(String, String, String)] = [
            ("考试重点", "考前必须复习的题目", "orange"),
            ("易错题", "反复做错、容易混淆的题目", "red"),
            ("必须记住", "需要背下来的公式与结论", "blue")
        ]
        study.collections = defs.enumerated().map { i, d in
            StudyCollection(id: "col-default-" + String(i + 1), name: d.0, description: d.1,
                            color: d.2, sortOrder: i, createdAt: now, updatedAt: now)
        }
        touchStudy()
    }

    // MARK: 用户题目状态

    func userState(_ ref: String) -> UserQuestionState {
        let r = resolveRef(ref)
        if let s = study.userQuestionStates[r] { return s }
        if r != ref, let old = study.userQuestionStates[ref] {
            var m = old
            m.id = r
            let p = QuestionRef.parse(r)
            m.paperId = p?.paperId ?? m.paperId
            m.questionId = p?.questionId ?? m.questionId
            return m
        }
        let parsed = QuestionRef.parse(r)
        return UserQuestionState(id: r, paperId: parsed?.paperId ?? "", questionId: parsed?.questionId ?? "")
    }

    func isFavorite(_ ref: String) -> Bool { userState(ref).isFavorite }
    func questionNote(_ ref: String) -> String { userState(ref).note }
    func questionDifficulty(_ ref: String) -> String { userState(ref).difficulty }

    private func mutateState(_ ref: String, _ body: (inout UserQuestionState) -> Void) {
        let r = resolveRef(ref)
        var s = userState(r)
        body(&s)
        let parsed = QuestionRef.parse(r)
        s.id = r
        if s.paperId.isEmpty { s.paperId = parsed?.paperId ?? "" }
        if s.questionId.isEmpty { s.questionId = parsed?.questionId ?? "" }
        s.updatedAt = Clock.iso()
        if s.isEmpty {
            study.userQuestionStates.removeValue(forKey: r)
            study.userQuestionStates.removeValue(forKey: ref)
        } else {
            if s.createdAt.isEmpty { s.createdAt = s.updatedAt }
            study.userQuestionStates[r] = s
            if ref != r { study.userQuestionStates.removeValue(forKey: ref) }
        }
        touchStudy()
    }

    func toggleFavorite(_ ref: String) {
        mutateState(ref) { $0.isFavorite.toggle() }
        save()
    }

    func setFavorite(_ ref: String, _ on: Bool) {
        mutateState(ref) { $0.isFavorite = on }
        save()
    }

    /// 笔记与原始解析完全独立，只存在用户学习数据里；清空后若没有收藏 / 难度就删除记录。
    func setQuestionNote(_ ref: String, _ note: String) {
        mutateState(ref) { $0.note = note }
        save()
    }

    func setQuestionDifficulty(_ ref: String, _ difficulty: String) {
        mutateState(ref) { $0.difficulty = StudyDifficulty.all.contains(difficulty) ? difficulty : "" }
        save()
    }

    // MARK: 专题夹

    func activeCollections() -> [StudyCollection] { study.activeCollections }

    func collectionRefs(_ id: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for it in study.activeItems(in: id) {
            let r = resolveRef(it.questionRef)
            if seen.insert(r).inserted { out.append(r) }
        }
        return out
    }

    func collectionsContaining(_ ref: String) -> [StudyCollection] {
        let r = resolveRef(ref)
        let ids = Set(study.collectionItems.values.filter {
            !$0.isDeleted && resolveRef($0.questionRef) == r
        }.map(\.collectionId))
        return study.activeCollections.filter { ids.contains($0.id) }
    }

    func collectionNameExists(_ name: String, excluding id: String? = nil) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return false }
        return study.activeCollections.contains { $0.id != id && $0.name == n }
    }

    @discardableResult
    func createCollection(name: String, description: String = "", color: String = "orange") -> StudyCollection? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !collectionNameExists(n) else { return nil }
        let now = Clock.iso()
        let order = (study.collections.map(\.sortOrder).max() ?? -1) + 1
        let c = StudyCollection(name: n, description: description, color: color, sortOrder: order,
                                createdAt: now, updatedAt: now)
        study.collections.append(c)
        touchStudy()
        save()
        return c
    }

    func updateCollection(_ id: String, name: String, description: String, color: String) {
        guard let i = study.collections.firstIndex(where: { $0.id == id }) else { return }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !collectionNameExists(n, excluding: id) else { return }
        study.collections[i].name = n
        study.collections[i].description = description
        study.collections[i].color = color
        study.collections[i].updatedAt = Clock.iso()
        touchStudy()
        save()
    }

    /// 删除专题只打墓碑并移除成员关系，不删除原始题目与任何个人笔记 / 收藏。
    func deleteCollection(_ id: String) {
        guard let i = study.collections.firstIndex(where: { $0.id == id }) else { return }
        let now = Clock.iso()
        if study.collections[i].deletedAt == nil {
            study.collections[i].deletedAt = now
            study.collections[i].updatedAt = now
        }
        let keys = study.collectionItems.values
            .filter { $0.collectionId == id && $0.deletedAt == nil }
            .map(\.id)
        for k in keys {
            guard var item = study.collectionItems[k] else { continue }
            item.deletedAt = now
            item.updatedAt = now
            study.collectionItems[k] = item
        }
        touchStudy()
        save()
    }

    func addQuestion(_ ref: String, toCollection id: String) {
        guard study.activeCollections.contains(where: { $0.id == id }) else { return }
        let r = resolveRef(ref)
        let key = id + "|" + r
        let now = Clock.iso()
        if var item = study.collectionItems[key] {
            if item.deletedAt != nil {
                item.deletedAt = nil
                item.questionRef = r
                item.updatedAt = now
                study.collectionItems[key] = item
            }
        } else {
            study.collectionItems[key] = CollectionItem(collectionId: id, questionRef: r,
                                                        addedAt: now, updatedAt: now)
        }
        // 旧引用成员同时清理，避免同一题在专题里出现两条
        if r != ref, var old = study.collectionItems[id + "|" + ref], old.deletedAt == nil {
            old.deletedAt = now
            old.updatedAt = now
            study.collectionItems[id + "|" + ref] = old
        }
        touchStudy()
        save()
    }

    func removeQuestion(_ ref: String, fromCollection id: String) {
        let r = resolveRef(ref)
        let now = Clock.iso()
        var changed = false
        for k in [id + "|" + r, id + "|" + ref] {
            if var item = study.collectionItems[k], item.deletedAt == nil {
                item.deletedAt = now
                item.updatedAt = now
                study.collectionItems[k] = item
                changed = true
            }
        }
        guard changed else { return }
        touchStudy()
        save()
    }

    func toggleQuestion(_ ref: String, inCollection id: String) {
        let r = resolveRef(ref)
        let key = id + "|" + r
        if let item = study.collectionItems[key], item.deletedAt == nil {
            removeQuestion(ref, fromCollection: id)
        } else {
            addQuestion(ref, toCollection: id)
        }
    }

    // MARK: 间隔复习

    /// 加入复习；返回 true = 新加入，false = 已在复习队列里。
    @discardableResult
    func addToReview(_ ref: String) -> Bool {
        let r = resolveRef(ref)
        if study.reviewStates[r] == nil {
            if r != ref, let old = study.reviewStates[ref] {
                var st = old
                st.questionRef = r
                study.reviewStates[r] = st
                study.reviewStates.removeValue(forKey: ref)
            } else {
                study.reviewStates[r] = ReviewScheduler.freshState(questionRef: r, dueNow: true)
            }
            // 旧事件引用一并迁移
            if r != ref {
                for i in study.reviewEvents.indices where study.reviewEvents[i].questionRef == ref {
                    study.reviewEvents[i].questionRef = r
                }
            }
            touchStudy()
            save()
            return true
        }
        if r != ref, study.reviewStates[ref] != nil {
            study.reviewStates.removeValue(forKey: ref)
            touchStudy()
            save()
        }
        return false
    }

    /// 移出复习：状态与历史事件一并移除，避免云同步重放事件时又被恢复。
    func removeFromReview(_ ref: String) {
        let r = resolveRef(ref)
        let hasState = study.reviewStates[r] != nil || study.reviewStates[ref] != nil
        let hasEvents = study.reviewEvents.contains { $0.questionRef == r || $0.questionRef == ref }
        guard hasState || hasEvents else { return }
        study.reviewStates.removeValue(forKey: r)
        study.reviewStates.removeValue(forKey: ref)
        study.reviewEvents.removeAll { $0.questionRef == r || $0.questionRef == ref }
        touchStudy()
        save()
    }

    /// 完成一次复习评价：更新调度状态、追加复习事件、计入每日计划。
    @discardableResult
    func reviewQuestion(_ ref: String, rating: ReviewRating, answerCorrect: Bool? = nil,
                        now: Date = Date()) -> ReviewState {
        let r = resolveRef(ref)
        let cur = study.reviewStates[r] ?? study.reviewStates[ref] ?? ReviewScheduler.freshState(questionRef: r)
        // 多窗口同时评分去重：同一题 3 秒内重复提交相同评价只记一次（179）。
        if let last = study.reviewEvents.last(where: { $0.questionRef == r }),
           last.rating == rating.rawValue,
           let lastDate = Clock.date(last.reviewedAt),
           abs(lastDate.timeIntervalSince(now)) < 3 {
            return cur
        }
        let out = ReviewScheduler.schedule(current: cur, rating: rating, reviewedAt: now,
                                           answerCorrect: answerCorrect)
        var st = out.state
        st.questionRef = r
        study.reviewStates[r] = st
        study.reviewStates.removeValue(forKey: ref)
        var ev = out.event
        ev.questionRef = r
        if let hit = question(for: r) {
            ev.paperTitle = hit.paper.title
            let plain = Markup.plain(hit.question.question, imageHint: false)
            ev.questionPreview = plain.count > 80 ? String(plain.prefix(80)) + "…" : plain
        }
        study.reviewEvents.append(ev)
        if study.reviewEvents.count > 10_000 {
            study.reviewEvents.removeFirst(study.reviewEvents.count - 10_000)
        }
        touchStudy()
        recordDailyReview(ref: r, now: now)
        save()
        return st
    }

    func reviewEvents(for ref: String? = nil) -> [ReviewEvent] {
        let list: [ReviewEvent]
        if let ref {
            let target = resolveRef(ref)
            list = study.reviewEvents.filter { $0.questionRef == target || $0.questionRef == ref }
        } else {
            list = study.reviewEvents
        }
        return list.sorted {
            let a = Clock.date($0.reviewedAt) ?? .distantPast
            let b = Clock.date($1.reviewedAt) ?? .distantPast
            if a != b { return a > b }
            return $0.id > $1.id
        }
    }

    // MARK: 最近搜索

    func addRecentSearch(_ keyword: String) {
        guard settings.studySearchHistory else { return }
        let k = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        var list = study.recentSearches.filter { $0 != k }
        list.insert(k, at: 0)
        if list.count > 10 { list = Array(list.prefix(10)) }
        study.recentSearches = list
        touchStudy()
        save()
    }

    func clearRecentSearches() {
        study.recentSearches = []
        touchStudy()
        save()
    }

    /// 删除单条搜索历史。
    func removeRecentSearch(_ keyword: String) {
        let before = study.recentSearches.count
        study.recentSearches.removeAll { $0 == keyword }
        guard study.recentSearches.count != before else { return }
        touchStudy()
        save()
    }

    // MARK: 每日计划与统计

    func updateDailyPlan(_ body: (inout DailyPlanConfig) -> Void) {
        var p = study.dailyPlan
        body(&p)
        p.dailyQuestionTarget = max(1, p.dailyQuestionTarget)
        p.dailyMinuteTarget = max(1, p.dailyMinuteTarget)
        p.newQuestionLimit = max(0, p.newQuestionLimit)
        p.reviewLimit = max(1, p.reviewLimit)
        // 保留显式空数组（用户取消了全部星期），只剔除越界值；不再强制回落全周。
        p.weekdays = Array(Set(p.weekdays.filter { (1...7).contains($0) })).sorted()
        p.updatedAt = Clock.iso()
        study.dailyPlan = p
        // 目标/学习日变化后按新目标重算全部日期记录的完成状态。
        for date in Array(study.dailyRecords.keys) {
            guard var rec = study.dailyRecords[date] else { continue }
            let was = rec.completed
            refreshDailyCompletion(&rec, plan: p)
            if rec.completed != was { study.dailyRecords[date] = rec }
        }
        touchStudy()
        save()
    }

    private func refreshDailyCompletion(_ rec: inout DailyStudyRecord, plan: DailyPlanConfig) {
        let target = max(1, plan.dailyQuestionTarget)
        let done = max(rec.uniqueQuestionCount, rec.reviewedCount)
        let was = rec.completed
        rec.completed = done >= target
        if rec.completed && !was { rec.completedAt = Clock.iso() }
        if !rec.completed { rec.completedAt = "" }
    }

    /// 交卷后更新当日统计：同一道题当天重复作答只算一个 uniqueQuestionCount。
    /// 必须在 records.insert 之前调用，才能准确判断哪些是「新题」。
    func recordDailyPractice(refs: [String], usedSec: Int) {
        guard !refs.isEmpty else { return }
        let date = Clock.dayKey()
        var rec = study.dailyRecords[date] ?? DailyStudyRecord(date: date)
        var doneBefore = Set<String>()
        for r in records {
            if let rs = r.source?.questionRefs {
                doneBefore.formUnion(rs)
            } else {
                for it in r.items { doneBefore.insert(QuestionRef.make(r.paperId, it.id)) }
            }
        }
        let uniqueNew = Set(refs)
        let newCount = uniqueNew.filter { !doneBefore.contains($0) }.count
        // 分会话计数：合并时按会话并集求和，不丢多设备当天增量（A39）。
        let sid = UUID().uuidString
        if rec.answerBySession.isEmpty && rec.answerCount > 0 { rec.answerBySession["legacy"] = rec.answerCount }
        if rec.newBySession.isEmpty && rec.newQuestionCount > 0 { rec.newBySession["legacy"] = rec.newQuestionCount }
        if rec.secondsBySession.isEmpty && rec.usedSeconds > 0 { rec.secondsBySession["legacy"] = rec.usedSeconds }
        if rec.practiceSessions.isEmpty && rec.practiceCount > 0 { rec.practiceSessions = ["legacy"] }
        rec.answerBySession[sid] = refs.count
        rec.newBySession[sid] = newCount
        rec.secondsBySession[sid] = max(0, usedSec)
        if !rec.practiceSessions.contains(sid) { rec.practiceSessions.append(sid) }
        rec.newQuestionCount = max(rec.newQuestionCount, rec.newBySession.values.reduce(0, +))
        rec.refs = Array(Set(rec.refs).union(refs)).sorted()
        rec.uniqueQuestionCount = max(rec.uniqueQuestionCount, rec.refs.count)
        rec.answerCount = max(rec.answerCount, rec.answerBySession.values.reduce(0, +))
        rec.practiceCount = max(rec.practiceCount, rec.practiceSessions.count)
        rec.usedSeconds = max(rec.usedSeconds, rec.secondsBySession.values.reduce(0, +))
        rec.updatedAt = Clock.iso()
        refreshDailyCompletion(&rec, plan: study.dailyPlan)
        study.dailyRecords[date] = rec
        touchStudy()
    }

    /// 复习评价后更新当日统计：同一道题重复复习只算一次 reviewedCount。
    func recordDailyReview(ref: String, now: Date = Date()) {
        let date = Clock.dayKey(now)
        var rec = study.dailyRecords[date] ?? DailyStudyRecord(date: date)
        if !rec.reviewRefs.contains(ref) {
            rec.reviewRefs.append(ref)
            rec.reviewRefs.sort()
        }
        rec.reviewedCount = rec.reviewRefs.count
        if !rec.refs.contains(ref) {
            rec.refs.append(ref)
            rec.refs.sort()
        }
        rec.uniqueQuestionCount = max(rec.uniqueQuestionCount, rec.refs.count)
        rec.updatedAt = Clock.iso(now)
        refreshDailyCompletion(&rec, plan: study.dailyPlan)
        study.dailyRecords[date] = rec
        touchStudy()
    }
}

// MARK: - 云端学习数据合并（纯函数，便于测试）

enum StudyMerge {

    static func mergeState(_ a: UserQuestionState?, _ b: UserQuestionState) -> UserQuestionState {
        guard let a else { return b }
        let ua = Clock.date(a.updatedAt) ?? .distantPast
        let ub = Clock.date(b.updatedAt) ?? .distantPast
        var m = ub > ua ? b : a
        if ua == ub {
            m.isFavorite = a.isFavorite || b.isFavorite
            // 稳定版本合并：时间戳相同且两边笔记不同时，选更完整的一份（长度大者优先，再按字典序），
            // 不再把两份拼成「冲突副本」反复追加导致重复膨胀。
            if a.note != b.note {
                if a.note.isEmpty { m.note = b.note }
                else if b.note.isEmpty { m.note = a.note }
                else if a.note.count != b.note.count { m.note = a.note.count > b.note.count ? a.note : b.note }
                else { m.note = a.note >= b.note ? a.note : b.note }
            }
        }
        m.createdAt = min(a.createdAt, b.createdAt)
        m.updatedAt = max(a.updatedAt, b.updatedAt)
        return m
    }

    static func mergeStates(_ local: [String: UserQuestionState],
                            _ remote: [UserQuestionState]) -> (states: [String: UserQuestionState], changed: Bool) {
        var out = local
        var changed = false
        for r in remote {
            let key = r.id.isEmpty ? QuestionRef.make(r.paperId, r.questionId) : r.id
            let merged = mergeState(out[key], r)
            if merged != out[key] { out[key] = merged; changed = true }
        }
        return (out, changed)
    }

    static func mergeCollections(_ local: [StudyCollection], _ remote: [StudyCollection]) -> (list: [StudyCollection], changed: Bool) {
        var out = local
        var changed = false
        for r in remote {
            guard !r.id.isEmpty else { continue }
            if let i = out.firstIndex(where: { $0.id == r.id }) {
                let l = out[i]
                let ul = Clock.date(l.updatedAt) ?? .distantPast
                let ur = Clock.date(r.updatedAt) ?? .distantPast
                if ur > ul || (ur == ul && r.deletedAt != nil && l.deletedAt == nil) {
                    out[i] = r
                    changed = true
                }
            } else {
                out.append(r)
                changed = true
            }
        }
        return (out, changed)
    }

    static func mergeItems(_ local: [String: CollectionItem], _ remote: [CollectionItem]) -> (items: [String: CollectionItem], changed: Bool) {
        var out = local
        var changed = false
        for r in remote {
            let key = r.id.isEmpty ? (r.collectionId + "|" + r.questionRef) : r.id
            guard let l = out[key] else {
                out[key] = r
                changed = true
                continue
            }
            let ul = Clock.date(l.updatedAt) ?? .distantPast
            let ur = Clock.date(r.updatedAt) ?? .distantPast
            if ur > ul || (ur == ul && r.deletedAt != nil && l.deletedAt == nil) {
                out[key] = r
                changed = true
            }
        }
        return (out, changed)
    }

    static func mergeReview(localEvents: [ReviewEvent], remoteEvents: [ReviewEvent],
                            localStates: [String: ReviewState],
                            remoteStates: [String: ReviewState]) -> (events: [ReviewEvent], states: [String: ReviewState], changed: Bool) {
        var byId: [String: ReviewEvent] = [:]
        for e in localEvents { byId[e.id] = e }
        var changed = false
        for e in remoteEvents where byId[e.id] == nil {
            byId[e.id] = e
            changed = true
        }
        let events = byId.values.sorted {
            let a = Clock.date($0.reviewedAt) ?? .distantPast
            let b = Clock.date($1.reviewedAt) ?? .distantPast
            if a != b { return a < b }
            return $0.id < $1.id
        }
        var states = localStates
        for (ref, rs) in remoteStates {
            if let ls = states[ref] {
                let ul = Clock.date(ls.updatedAt) ?? .distantPast
                let ur = Clock.date(rs.updatedAt) ?? .distantPast
                if ur > ul { states[ref] = rs; changed = true }
            } else {
                states[ref] = rs
                changed = true
            }
        }
        // 复习状态以事件重放为准：多设备离线复习各自产生事件，合并后重算不会丢历史。
        for (ref, replayed) in ReviewScheduler.replayAll(events: events) {
            if states[ref] != replayed { states[ref] = replayed; changed = true }
        }
        return (events, states, changed)
    }

    static func mergePlan(_ local: DailyPlanConfig, _ remote: DailyPlanConfig) -> DailyPlanConfig {
        let ul = Clock.date(local.updatedAt) ?? .distantPast
        let ur = Clock.date(remote.updatedAt) ?? .distantPast
        return ur > ul ? remote : local
    }

    static func mergeDaily(_ a: DailyStudyRecord?, _ b: DailyStudyRecord) -> DailyStudyRecord {
        guard let a else { return b }
        var m = (Clock.date(a.updatedAt) ?? .distantPast) >= (Clock.date(b.updatedAt) ?? .distantPast) ? a : b
        m.refs = Array(Set(a.refs).union(b.refs)).sorted()
        m.reviewRefs = Array(Set(a.reviewRefs).union(b.reviewRefs)).sorted()
        m.reviewedCount = max(max(a.reviewedCount, b.reviewedCount), m.reviewRefs.count)
        // 按会话并集合并增量计数（A39）；旧记录没有分项时保留 max 兜底。
        var ans = a.answerBySession
        for (k, v) in b.answerBySession { ans[k] = max(ans[k] ?? 0, v) }
        var newc = a.newBySession
        for (k, v) in b.newBySession { newc[k] = max(newc[k] ?? 0, v) }
        var secs = a.secondsBySession
        for (k, v) in b.secondsBySession { secs[k] = max(secs[k] ?? 0, v) }
        let sessions = Array(Set(a.practiceSessions).union(b.practiceSessions))
        m.answerBySession = ans
        m.newBySession = newc
        m.secondsBySession = secs
        m.practiceSessions = sessions.sorted()
        m.newQuestionCount = max(max(a.newQuestionCount, b.newQuestionCount), newc.values.reduce(0, +))
        m.practiceCount = max(max(a.practiceCount, b.practiceCount), sessions.count)
        m.answerCount = max(max(a.answerCount, b.answerCount), ans.values.reduce(0, +))
        m.usedSeconds = max(max(a.usedSeconds, b.usedSeconds), secs.values.reduce(0, +))
        m.uniqueQuestionCount = max(max(a.uniqueQuestionCount, b.uniqueQuestionCount), m.refs.count)
        // 完成状态跟随 updatedAt 更新较晚的一方（允许撤销/回滚），不再简单 OR。
        let ta = Clock.date(a.updatedAt) ?? .distantPast
        let tb = Clock.date(b.updatedAt) ?? .distantPast
        if ta >= tb { m.completed = a.completed; m.completedAt = a.completedAt }
        else { m.completed = b.completed; m.completedAt = b.completedAt }
        m.updatedAt = max(a.updatedAt, b.updatedAt)
        return m
    }

    static func mergeDailyRecords(_ local: [String: DailyStudyRecord], _ remote: [DailyStudyRecord]) -> (records: [String: DailyStudyRecord], changed: Bool) {
        var out = local
        var changed = false
        for r in remote {
            let date = r.date.isEmpty ? "" : r.date
            guard !date.isEmpty else { continue }
            let merged = mergeDaily(out[date], r)
            if merged != out[date] { out[date] = merged; changed = true }
        }
        return (out, changed)
    }
}
