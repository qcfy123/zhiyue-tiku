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

    func knowledgePoints(for ref: String) -> [KnowledgePoint] {
        let r = resolveRef(ref)
        guard let link = knowledge.links[r] ?? knowledge.links[ref] else { return [] }
        let ids = Set(link.knowledgePointIds)
        return knowledge.activePoints.filter { ids.contains($0.id) }
    }

    @discardableResult
    func addKnowledgePoint(name: String, parentId: String = "", aliases: [String] = [],
                           description: String = "") -> KnowledgePoint? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return nil }
        let now = Clock.iso()
        let kp = KnowledgePoint(name: n, parentId: parentId,
                                aliases: aliases.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                                description: description, createdAt: now, updatedAt: now)
        knowledge.points.append(kp)
        touchStudy()
        save()
        return kp
    }

    func updateKnowledgePoint(_ id: String, name: String, parentId: String, aliases: [String], description: String) {
        guard let i = knowledge.points.firstIndex(where: { $0.id == id }) else { return }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { knowledge.points[i].name = n }
        knowledge.points[i].parentId = parentId == id ? "" : parentId
        knowledge.points[i].aliases = aliases.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        knowledge.points[i].description = description
        knowledge.points[i].updatedAt = Clock.iso()
        touchStudy()
        save()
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

    func setKnowledgePoints(_ ref: String, ids: [String], source: String = "manual", confidence: Double = 1.0) {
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
            let now = Clock.iso()
            kp = KnowledgePoint(name: n, createdAt: now, updatedAt: now)
            knowledge.points.append(kp)
        }
        var ids = knowledgePoints(for: ref).map { $0.id }
        if !ids.contains(kp.id) { ids.append(kp.id) }
        setKnowledgePoints(ref, ids: ids, source: "ai", confidence: 0.8)
        return kp.id
    }

    // MARK: AI 错题分析

    func analysisCacheKey(questionRef: String, question: Question, userAnswer: String) -> String {
        AIAnalysisService.cacheKey(questionRef: resolveRef(questionRef),
                                   questionHash: AIAnalysisService.questionHash(question),
                                   userAnswer: userAnswer.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func findAnalysis(questionRef: String, question: Question, userAnswer: String) -> WrongAnswerAnalysis? {
        let key = analysisCacheKey(questionRef: questionRef, question: question, userAnswer: userAnswer)
        return aiAnalyses.first { a in
            analysisCacheKey(questionRef: a.questionRef, question: a.questionSnapshot ?? question,
                             userAnswer: a.userAnswer) == key
        }
    }

    func saveAnalysis(_ analysis: WrongAnswerAnalysis) {
        let r = resolveRef(analysis.questionRef)
        let key = analysisCacheKey(questionRef: r, question: analysis.questionSnapshot ?? Question(),
                                   userAnswer: analysis.userAnswer)
        if let i = aiAnalyses.firstIndex(where: { a in
            a.id == analysis.id || analysisCacheKey(questionRef: a.questionRef,
                                                    question: a.questionSnapshot ?? Question(),
                                                    userAnswer: a.userAnswer) == key
        }) {
            aiAnalyses[i] = analysis
        } else {
            aiAnalyses.append(analysis)
        }
        if aiAnalyses.count > 500 { aiAnalyses.removeFirst(aiAnalyses.count - 500) }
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
        guard let snap = analysis.questionSnapshot else { return false }
        guard let hit = question(for: analysis.questionRef) else { return true }
        return AIAnalysisService.questionHash(hit.question) != AIAnalysisService.questionHash(snap)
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
        if examPlans.activePlanId == id && status != "active" {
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
        let items = QuestionSearchEngine.build(papers: papers, study: study, wrong: wrong, records: records)
        return SmartPaperBuilder.build(items: items, strategy: strategy, knowledge: knowledge,
                                       merges: questionMerges, filter: filter, title: title, now: now)
    }

    func saveImportTemplate(name: String, mapping: [String: String]) {
        let k = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        importTemplates[k] = mapping
        save()
    }
}
