import Foundation

// MARK: - 1.6.0 学习数据扩展：知识点、AI 分析、备考计划、报告与智能组卷

enum AnalysisOutcome {
    case success(WrongAnswerAnalysis)
    case failure(String)
}

extension AppStore {

    // MARK: 引用解析

    func resolveRef(_ ref: String) -> String {
        RefMerge.resolve(ref, questionMerges)
    }

    func question(for ref: String) -> (paper: Paper, question: Question)? {
        let resolved = resolveRef(ref)
        guard let parsed = QuestionRef.parse(resolved),
              let idx = indexOfPaper(parsed.paperId), idx < papers.count else { return nil }
        let p = papers[idx]
        guard let q = p.questions.first(where: { $0.id == parsed.questionId }) else { return nil }
        return (p, q)
    }

    // MARK: 通知默认

    func ensureDefaultNotifications() {
        if notifications.rules.isEmpty {
            notifications = NotificationPrefs.defaults()
        }
    }

    // MARK: 知识点

    func activeKnowledgePoints() -> [KnowledgePoint] {
        knowledge.activePoints
    }

    /// 每个知识点关联的题目数（只统计仍存在于题库的引用，一次遍历得出，避免 O(K×links) 与孤儿计数）。
    func knowledgeLinkCounts() -> [String: Int] {
        var existing = Set<String>()
        for p in papers { for q in p.questions { existing.insert(QuestionRef.make(p.id, q.id)) } }
        var counts: [String: Int] = [:]
        for (ref, link) in knowledge.links {
            let r = resolveRef(ref)
            // 一条 link 解析后可能对应多个知识点；题目存在才计入
            guard existing.contains(r) else { continue }
            for id in Set(link.knowledgePointIds) { counts[id, default: 0] += 1 }
        }
        return counts
    }

    /// 知识点详情关联题目（解析合并映射、去重、只保留现存题目）。
    func existingLinkedRefs(knowledgePointId: String) -> [String] {
        let map = SmartPaperBuilder.resolveLinks(knowledge, merges: questionMerges)
        var existing = Set<String>()
        var order: [String] = []
        for p in papers {
            for q in p.questions {
                let ref = QuestionRef.make(p.id, q.id)
                existing.insert(ref)
                order.append(ref)
            }
        }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        var seen = Set<String>()
        var out: [String] = []
        for (ref, ids) in map where ids.contains(knowledgePointId) {
            let r = resolveRef(ref)
            guard existing.contains(r), seen.insert(r).inserted else { continue }
            out.append(r)
        }
        // 按题库顺序排列（试卷 / 题目顺序可理解），而不是按内部 ref 字符串排序。
        return out.sorted { (rank[$0] ?? Int.max) < (rank[$1] ?? Int.max) }
    }

    func knowledgePoints(for ref: String) -> [KnowledgePoint] {
        let r = resolveRef(ref)
        guard let link = knowledge.links[r] ?? knowledge.links[ref] else { return [] }
        let ids = Set(link.knowledgePointIds)
        return knowledge.activePoints.filter { ids.contains($0.id) }
    }

    func knowledgePointNameExists(_ name: String, excluding id: String? = nil) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !n.isEmpty else { return false }
        return knowledge.activePoints.contains {
            $0.id != id && ($0.name.lowercased() == n || $0.aliases.contains { $0.lowercased() == n })
        }
    }

    /// 某知识点的全部后代 id（用于阻止把父节点设成自己的后代形成环）。
    func knowledgeDescendantIds(of id: String) -> Set<String> {
        var out = Set<String>()
        var stack = [id]
        while let cur = stack.popLast() {
            for p in knowledge.points where p.parentId == cur && !p.isDeleted {
                if out.insert(p.id).inserted { stack.append(p.id) }
            }
        }
        return out
    }

    @discardableResult
    func addKnowledgePoint(name: String, parentId: String = "", aliases: [String] = [],
                           description: String = "") -> KnowledgePoint? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !knowledgePointNameExists(n) else { return nil }
        let cleanAliases = aliases.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // 别名也不允许和现有名称/别名冲突
        for a in cleanAliases where knowledgePointNameExists(a) { return nil }
        let validParent = knowledge.activePoints.contains(where: { $0.id == parentId }) ? parentId : ""
        let now = Clock.iso()
        let kp = KnowledgePoint(name: n, parentId: validParent,
                                aliases: cleanAliases,
                                description: description, createdAt: now, updatedAt: now)
        knowledge.points.append(kp)
        touchStudy()
        save()
        return kp
    }

    @discardableResult
    func updateKnowledgePoint(_ id: String, name: String, parentId: String, aliases: [String], description: String) -> Bool {
        guard let i = knowledge.points.firstIndex(where: { $0.id == id }) else { return false }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !knowledgePointNameExists(n, excluding: id) else { return false }
        let cleanAliases = aliases.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for a in cleanAliases where knowledgePointNameExists(a, excluding: id) { return false }
        // 父节点不能是自己或自己的后代，否则会形成环。
        let descendants = knowledgeDescendantIds(of: id)
        let safeParent = (parentId == id || descendants.contains(parentId)) ? "" : parentId
        let validParent = (safeParent.isEmpty || knowledge.activePoints.contains(where: { $0.id == safeParent })) ? safeParent : ""
        knowledge.points[i].name = n
        knowledge.points[i].parentId = validParent
        knowledge.points[i].aliases = cleanAliases
        knowledge.points[i].description = description
        knowledge.points[i].updatedAt = Clock.iso()
        touchStudy()
        save()
        return true
    }

    func deleteKnowledgePoint(_ id: String) {
        guard let i = knowledge.points.firstIndex(where: { $0.id == id }) else { return }
        let now = Clock.iso()
        knowledge.points[i].deletedAt = now
        knowledge.points[i].updatedAt = now
        // 子节点上移
        for j in knowledge.points.indices where knowledge.points[j].parentId == id {
            knowledge.points[j].parentId = ""
            knowledge.points[j].updatedAt = now
        }
        for (ref, link) in knowledge.links {
            let ids = link.knowledgePointIds.filter { $0 != id }
            if ids.isEmpty { knowledge.links.removeValue(forKey: ref) }
            else if ids.count != link.knowledgePointIds.count {
                var l = link
                l.knowledgePointIds = ids
                l.updatedAt = now
                knowledge.links[ref] = l
            }
        }
        touchStudy()
        save()
    }

    @discardableResult
    func setKnowledgePoints(_ ref: String, ids: [String], source: String = "manual", confidence: Double = 1.0) -> Bool {
        let r = resolveRef(ref)
        let activeIds = Set(knowledge.activePoints.map { $0.id })
        var clean: [String] = []
        for id in ids where activeIds.contains(id) && !clean.contains(id) { clean.append(id) }
        if clean.isEmpty {
            knowledge.links.removeValue(forKey: r)
            knowledge.links.removeValue(forKey: ref)
        } else {
            knowledge.links[r] = QuestionKnowledgeLink(questionRef: r, knowledgePointIds: clean,
                                                        source: source, confidence: confidence,
                                                        updatedAt: Clock.iso())
        }
        touchStudy()
        save()
        // 写入后确认数据确实存在（空关联时删除即算成功）。
        return clean.isEmpty ? knowledge.links[r] == nil : knowledge.links[r]?.knowledgePointIds == clean
    }

    func findKnowledgePoint(named raw: String) -> KnowledgePoint? {
        let n = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !n.isEmpty else { return nil }
        return knowledge.activePoints.first { kp in
            kp.name.lowercased() == n || kp.aliases.contains { $0.lowercased() == n }
        }
    }

    /// 用题目标签建立/关联知识点（标签建议，用户触发确认）。
    @discardableResult
    func linkTagsAsKnowledge(_ ref: String) -> Int {
        guard let hit = question(for: ref) else { return 0 }
        let tags = hit.question.tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !DedupCheck.isInvalidTag($0) }
        guard !tags.isEmpty else { return 0 }
        var ids = knowledgePoints(for: ref).map { $0.id }
        var added = 0
        let now = Clock.iso()
        for tag in tags {
            if let exist = findKnowledgePoint(named: tag) {
                if !ids.contains(exist.id) { ids.append(exist.id); added += 1 }
            } else {
                let kp = KnowledgePoint(name: tag, createdAt: now, updatedAt: now)
                knowledge.points.append(kp)
                ids.append(kp.id)
                added += 1
            }
        }
        if added > 0 {
            let r = resolveRef(ref)
            knowledge.links[r] = QuestionKnowledgeLink(questionRef: r, knowledgePointIds: ids,
                                                        source: "tag", confidence: 0.6, updatedAt: now)
            touchStudy()
            save()
        }
        return added
    }

    /// 确认 AI 建议的知识点（不存在则创建），返回知识点 id。
    @discardableResult
    func confirmSuggestedKnowledge(ref: String, name: String) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return nil }
        let kp: KnowledgePoint
        if let exist = findKnowledgePoint(named: n) { kp = exist }
        else {
            guard let created = addKnowledgePoint(name: n) else { return nil }
            kp = created
        }
        var ids = knowledgePoints(for: ref).map { $0.id }
        if !ids.contains(kp.id) { ids.append(kp.id) }
        guard setKnowledgePoints(ref, ids: ids, source: "ai", confidence: 0.8) else { return nil }
        return kp.id
    }

    // MARK: AI 错题分析

    func analysisCacheKey(questionRef: String, question: Question, userAnswer: String,
                          model: String? = nil, promptVersion: Int? = nil) -> String {
        AIAnalysisService.cacheKey(questionRef: resolveRef(questionRef),
                                   questionHash: AIAnalysisService.questionHash(question),
                                   userAnswer: userAnswer.trimmingCharacters(in: .whitespacesAndNewlines),
                                   model: model ?? settings.ai.model.trimmingCharacters(in: .whitespacesAndNewlines),
                                   promptVersion: promptVersion ?? AIAnalysisService.promptVersion)
    }

    func findAnalysis(questionRef: String, question: Question, userAnswer: String) -> WrongAnswerAnalysis? {
        let model = settings.ai.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = resolveRef(questionRef)
        let ua = userAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        let qh = AIAnalysisService.questionHash(question)
        return aiAnalyses.first { a in
            guard resolveRef(a.questionRef) == r else { return false }
            guard a.userAnswer.trimmingCharacters(in: .whitespacesAndNewlines) == ua else { return false }
            guard a.model == model, a.promptVersion == AIAnalysisService.promptVersion else { return false }
            let ah = a.questionSnapshot.map { AIAnalysisService.questionHash($0) } ?? a.questionHash
            return ah == qh
        }
    }

    func saveAnalysis(_ analysis: WrongAnswerAnalysis) {
        let r = resolveRef(analysis.questionRef)
        let key = analysisCacheKey(questionRef: r, question: analysis.questionSnapshot ?? Question(),
                                   userAnswer: analysis.userAnswer, model: analysis.model,
                                   promptVersion: analysis.promptVersion)
        var incoming = analysis
        if let i = aiAnalyses.firstIndex(where: { a in
            a.id == analysis.id || analysisCacheKey(questionRef: a.questionRef,
                                                    question: a.questionSnapshot ?? Question(),
                                                    userAnswer: a.userAnswer, model: a.model,
                                                    promptVersion: a.promptVersion) == key
        }) {
            // 手动修正过的错误类型不被在途重新分析覆盖（129）。
            if incoming.userCorrectedType.isEmpty && !aiAnalyses[i].userCorrectedType.isEmpty {
                incoming.userCorrectedType = aiAnalyses[i].userCorrectedType
            }
            aiAnalyses[i] = incoming
        } else {
            aiAnalyses.append(incoming)
        }
        touchStudy()
        save()
    }

    func setAnalysisCorrectedType(_ id: String, type: String) {
        guard let i = aiAnalyses.firstIndex(where: { $0.id == id }) else { return }
        aiAnalyses[i].userCorrectedType = type.isEmpty ? "" : AnalysisErrorType.normalize(type)
        aiAnalyses[i].updatedAt = Clock.iso()
        touchStudy()
        save()
    }

    func deleteAnalysis(_ id: String) {
        aiAnalyses.removeAll { $0.id == id }
        touchStudy()
        save()
    }

    func questionChanged(analysis: WrongAnswerAnalysis) -> Bool {
        guard let hit = question(for: analysis.questionRef) else { return true }
        let cur = AIAnalysisService.questionHash(hit.question)
        if let snap = analysis.questionSnapshot { return cur != AIAnalysisService.questionHash(snap) }
        // 旧分析缺题目快照：有 questionHash 就与当前题目比对；连哈希都没有则视为过期。
        if !analysis.questionHash.isEmpty { return cur != analysis.questionHash }
        return true
    }

    /// 执行单题 AI 分析（带缓存）。不自动关联知识点、不修改标准答案。
    @MainActor
    func analyzeWrong(questionRef: String, userAnswer: String, attemptId: String = "",
                      force: Bool = false) async -> AnalysisOutcome {
        let r = resolveRef(questionRef)
        guard let hit = question(for: r) else { return .failure("题目已不存在") }
        let q = hit.question
        if !force, let cached = findAnalysis(questionRef: r, question: q, userAnswer: userAnswer) {
            return .success(cached)
        }
        let key = SecretStore.aiKey
        if key.isEmpty { return .failure("请先在设置 → AI 辅导 保存 API Key") }
        if settings.ai.model.trimmingCharacters(in: .whitespaces).isEmpty {
            return .failure("请先在设置 → AI 辅导 选择模型")
        }
        var historySummary = ""
        if settings.ai.shareHistory {
            let refs = records.reduce(0) { $0 + $1.items.count }
            let w = wrong.first { QuestionRef.make($0.paperId, $0.question.id) == r }
            let wrongInfo = w.map { "错 " + String($0.wrongCount) + " 次，最近得分 " + String(format: "%.1f", $0.got) + "/" + String(format: "%.0f", $0.full) } ?? "错题集暂无记录"
            historySummary = "累计作答 " + String(refs) + " 题；" + wrongInfo
        }
        let kpNames = knowledgePoints(for: r).map { $0.name }
        let correct = Grader(settings.grading).displayAnswer(q)
        do {
            var a = try await AIAnalysisService.analyze(question: q, questionRef: r, attemptId: attemptId,
                                                         userAnswer: userAnswer, correctAnswer: correct,
                                                         historySummary: historySummary,
                                                         knowledgeNames: kpNames,
                                                         cfg: settings.ai, key: key)
            a.id = "analysis-" + UUID().uuidString
            a.createdAt = Clock.iso()
            a.updatedAt = a.createdAt
            saveAnalysis(a)
            return .success(a)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    // MARK: 考试备考计划

    func refreshExamPlanStatuses(now: Date = Date()) {
        var changed = false
        let iso = Clock.iso(now)
        for i in examPlans.plans.indices {
            let p = examPlans.plans[i]
            if (p.status == "active" || p.status == "paused"), let d = p.examDate(), now > d {
                examPlans.plans[i].status = "completed"
                examPlans.plans[i].updatedAt = iso
                changed = true
            }
        }
        if changed {
            if let active = examPlans.activePlanId.isEmpty ? nil : examPlans.plans.first(where: { $0.id == examPlans.activePlanId }),
               active.effectiveStatus(now: now) != "active" {
                examPlans.activePlanId = examPlans.plans.first { $0.effectiveStatus(now: now) == "active" }?.id ?? ""
            }
        }
        // 状态变化必须落盘，否则重启后计划状态回退。
        if changed && !isLoading { save() }
    }

    func activeExamPlan(now: Date = Date()) -> ExamPlan? {
        examPlans.activePlan(now: now)
    }

    @discardableResult
    func addExamPlan(_ plan: ExamPlan) -> ExamPlan {
        var p = plan
        let now = Clock.iso()
        if p.createdAt.isEmpty { p.createdAt = now }
        p.updatedAt = now
        examPlans.plans.append(p)
        if examPlans.activePlanId.isEmpty { examPlans.activePlanId = p.id }
        refreshExamPlanStatuses()
        touchStudy()
        save()
        return p
    }

    func updateExamPlan(_ plan: ExamPlan) {
        guard let i = examPlans.plans.firstIndex(where: { $0.id == plan.id }) else { return }
        var p = plan
        // 已完成的计划修改了未来的考试日期后自动重新激活（107）。
        if p.status == "completed", let d = p.examDate(), d > Date() {
            p.status = "active"
            if examPlans.activePlanId.isEmpty { examPlans.activePlanId = p.id }
        }
        p.updatedAt = Clock.iso()
        examPlans.plans[i] = p
        refreshExamPlanStatuses()
        touchStudy()
        save()
    }

    func deleteExamPlan(_ id: String) {
        examPlans.plans.removeAll { $0.id == id }
        if examPlans.activePlanId == id {
            examPlans.activePlanId = examPlans.plans.first { $0.effectiveStatus() == "active" }?.id ?? ""
        }
        touchStudy()
        save()
    }

    func setActiveExamPlan(_ id: String) {
        guard var p = examPlans.plans.first(where: { $0.id == id }) else { return }
        if p.effectiveStatus() != "active" && p.status != "paused" { return }
        if p.status == "paused" { p.status = "active"; p.updatedAt = Clock.iso() }
        if let i = examPlans.plans.firstIndex(where: { $0.id == id }) { examPlans.plans[i] = p }
        examPlans.activePlanId = id
        touchStudy()
        save()
    }

    func setExamPlanStatus(_ id: String, status: String) {
        guard let i = examPlans.plans.firstIndex(where: { $0.id == id }) else { return }
        examPlans.plans[i].status = status
        examPlans.plans[i].updatedAt = Clock.iso()
        if status == "active" {
            // 恢复暂停 / 重新激活 / 取消归档时同步恢复 activePlanId（141 / 140）。
            if examPlans.plans[i].examDate().map({ $0 <= Date() }) ?? false {
                examPlans.plans[i].status = "completed"
            } else {
                examPlans.activePlanId = id
            }
        } else if examPlans.activePlanId == id && status != "active" {
            examPlans.activePlanId = examPlans.plans.first { $0.id != id && $0.effectiveStatus() == "active" }?.id ?? ""
        }
        touchStudy()
        save()
    }

    // MARK: 报告与智能组卷

    func resolvedKnowledgeLinks() -> [String: [String]] {
        SmartPaperBuilder.resolveLinks(knowledge, merges: questionMerges)
    }

    func buildReport(period: String = "all", now: Date = Date()) -> KnowledgeReportData {
        ReportEngine.build(period: period, now: now, papers: papers, wrong: wrong, records: records,
                           study: study, knowledge: knowledge, aiAnalyses: aiAnalyses,
                           merges: questionMerges)
    }

    /// 后台构建完整报告，避免大数据量卡主线程（077）。
    func buildReportAsync(period: String = "all", now: Date = Date()) async -> KnowledgeReportData {
        let papers = self.papers
        let wrong = self.wrong
        let records = self.records
        let study = self.study
        let knowledge = self.knowledge
        let aiAnalyses = self.aiAnalyses
        let merges = self.questionMerges
        return await Task.detached(priority: .userInitiated) {
            ReportEngine.build(period: period, now: now, papers: papers, wrong: wrong, records: records,
                               study: study, knowledge: knowledge, aiAnalyses: aiAnalyses, merges: merges)
        }.value
    }

    /// 单个知识点掌握度：只算该知识点并放后台（192）。
    func buildKnowledgeMasteryAsync(_ kpId: String, now: Date = Date()) async -> KnowledgeMastery? {
        let papers = self.papers
        let wrong = self.wrong
        let records = self.records
        let study = self.study
        let knowledge = self.knowledge
        let aiAnalyses = self.aiAnalyses
        let merges = self.questionMerges
        return await Task.detached(priority: .userInitiated) {
            ReportEngine.build(period: "all", now: now, papers: papers, wrong: wrong, records: records,
                               study: study, knowledge: knowledge, aiAnalyses: aiAnalyses,
                               merges: merges, onlyKnowledgePointId: kpId).mastery.first { $0.id == kpId }
        }.value
    }

    func dailySnapshot(now: Date = Date()) -> DailyPlanSnapshot {
        DailyPlanService.snapshot(now: now, plan: study.dailyPlan, reviewStates: study.reviewStates,
                                  papers: papers, wrong: wrong, records: records,
                                  dailyRecords: study.dailyRecords,
                                  examPlan: activeExamPlan(now: now),
                                  knowledgeLinks: resolvedKnowledgeLinks(),
                                  merges: questionMerges)
    }

    func buildSmartPaper(strategy: SmartPaperStrategy, filter: PracticeFilter = PracticeFilter(),
                         title: String? = nil, now: Date = Date()) -> SmartPaperBuilder.Result? {
        let items = searchItems()
        return SmartPaperBuilder.build(items: items, strategy: strategy, knowledge: knowledge,
                                       merges: questionMerges, filter: filter, title: title, now: now)
    }

    /// 后台线程构建候选索引并组卷，避免大题库卡主线程。
    func buildSmartPaperAsync(strategy: SmartPaperStrategy, filter: PracticeFilter = PracticeFilter(),
                              title: String? = nil, now: Date = Date()) async -> SmartPaperBuilder.Result? {
        let items = await searchItemsAsync()
        let knowledge = self.knowledge
        let merges = self.questionMerges
        return await Task.detached(priority: .userInitiated) {
            SmartPaperBuilder.build(items: items, strategy: strategy, knowledge: knowledge,
                                    merges: merges, filter: filter, title: title, now: now)
        }.value
    }

    /// 保存映射模板：同名不覆盖旧模板，自动追加 (2)/(3)…，返回实际使用的名称（082）。
    @discardableResult
    func saveImportTemplate(name: String, mapping: [String: String]) -> String {
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return "" }
        var k = base
        var n = 2
        while importTemplates[k] != nil {
            k = base + " (" + String(n) + ")"
            n += 1
        }
        importTemplates[k] = mapping
        save()
        return k
    }

    func deleteImportTemplate(name: String) {
        guard importTemplates.removeValue(forKey: name) != nil else { return }
        save()
    }
}
