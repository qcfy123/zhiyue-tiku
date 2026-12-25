import Foundation

// MARK: - 1.6.0 扩展数据模型（与网页版同名同义，见 docs/v1.6-feature-schema.md）

/// 题目合并映射：旧引用 → 保留引用；报告与统计通过解析层读取。
struct QuestionMerge: Codable, Hashable, Sendable {
    var oldQuestionRef: String
    var newQuestionRef: String
    var mergedAt: String
    var reason: String

    init(oldQuestionRef: String, newQuestionRef: String,
         mergedAt: String = Clock.iso(), reason: String = "user_confirmed") {
        self.oldQuestionRef = oldQuestionRef
        self.newQuestionRef = newQuestionRef
        self.mergedAt = mergedAt
        self.reason = reason
    }

    enum CodingKeys: String, CodingKey { case oldQuestionRef, newQuestionRef, mergedAt, reason }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        oldQuestionRef = c.lenient("oldQuestionRef", "")
        newQuestionRef = c.lenient("newQuestionRef", "")
        mergedAt = c.lenient("mergedAt", Clock.iso())
        reason = c.lenient("reason", "user_confirmed")
    }
}

enum RefMerge {
    /// 沿合并映射解析引用；显式环检测：遇到环时取环上字典序最小的引用，保证多端结果一致。
    static func resolve(_ ref: String, _ map: [String: QuestionMerge]) -> String {
        var cur = ref
        var path: [String] = []
        var seen = Set<String>()
        var guardCount = 0
        while guardCount < 64 {
            guardCount += 1
            guard let next = map[cur]?.newQuestionRef, !next.isEmpty else { break }
            if seen.contains(next) {
                // 环：cur → next 已在路径中，取环内字典序最小节点作为稳定规范引用。
                let start = path.firstIndex(of: next) ?? 0
                let cycle = path[start...] + [cur]
                return cycle.min() ?? ref
            }
            path.append(cur)
            seen.insert(cur)
            cur = next
        }
        return cur
    }
}

// MARK: - 资源

struct AssetMeta: Codable, Identifiable, Hashable, Sendable {
    var assetId: String
    /// 相对题库根目录的路径，如 assets/questions/asset-xxx.jpg
    var path: String
    var ownerType: String
    var ownerRef: String
    var role: String
    var mimeType: String
    var size: Int
    var sha256: String
    var createdAt: String
    var originalName: String
    var width: Int
    var height: Int

    var id: String { assetId }

    init(assetId: String = "asset-" + UUID().uuidString, path: String,
         ownerType: String = "attachment", ownerRef: String = "", role: String = "attachment",
         mimeType: String = "application/octet-stream", size: Int = 0, sha256: String = "",
         createdAt: String = Clock.iso(), originalName: String = "", width: Int = 0, height: Int = 0) {
        self.assetId = assetId
        self.path = path
        self.ownerType = ownerType
        self.ownerRef = ownerRef
        self.role = role
        self.mimeType = mimeType
        self.size = size
        self.sha256 = sha256
        self.createdAt = createdAt
        self.originalName = originalName
        self.width = width
        self.height = height
    }

    enum CodingKeys: String, CodingKey {
        case assetId, path, ownerType, ownerRef, role, mimeType, size, sha256
        case createdAt, originalName, width, height
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        assetId = c.lenient("assetId", "")
        path = c.lenient("path", "")
        ownerType = c.lenient("ownerType", "attachment")
        ownerRef = c.lenient("ownerRef", "")
        role = c.lenient("role", "attachment")
        mimeType = c.lenient("mimeType", "application/octet-stream")
        size = c.lenientInt("size", 0)
        sha256 = c.lenient("sha256", "")
        createdAt = c.lenient("createdAt", Clock.iso())
        originalName = c.lenient("originalName", "")
        width = c.lenientInt("width", 0)
        height = c.lenientInt("height", 0)
    }
}

struct AssetIndex: Codable, Hashable, Sendable {
    var assetSchemaVersion: Int = 1
    var items: [AssetMeta] = []

    init(assetSchemaVersion: Int = 1, items: [AssetMeta] = []) {
        self.assetSchemaVersion = assetSchemaVersion
        self.items = items
    }

    enum CodingKeys: String, CodingKey { case assetSchemaVersion, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        assetSchemaVersion = c.lenientInt("assetSchemaVersion", 1)
        items = c.lenient("items", [AssetMeta]())
    }

    func meta(_ assetId: String) -> AssetMeta? { items.first { $0.assetId == assetId } }
}

// MARK: - 知识点

struct KnowledgePoint: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var parentId: String
    var aliases: [String]
    var description: String
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?

    init(id: String = "kp-" + UUID().uuidString, name: String, parentId: String = "",
         aliases: [String] = [], description: String = "",
         createdAt: String = Clock.iso(), updatedAt: String = Clock.iso(), deletedAt: String? = nil) {
        self.id = id
        self.name = name
        self.parentId = parentId
        self.aliases = aliases
        self.description = description
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    var isDeleted: Bool { deletedAt != nil }

    enum CodingKeys: String, CodingKey {
        case id, name, parentId, aliases, description, createdAt, updatedAt, deletedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = c.lenient("id", "")
        id = raw.isEmpty ? "kp-" + UUID().uuidString : raw
        name = c.lenient("name", "未命名知识点")
        parentId = c.lenient("parentId", "")
        aliases = c.lenient("aliases", [String]())
        description = c.lenient("description", "")
        let now = Clock.iso()
        createdAt = c.lenient("createdAt", now)
        updatedAt = c.lenient("updatedAt", createdAt)
        let del = c.lenient("deletedAt", "")
        deletedAt = del.isEmpty ? nil : del
    }
}

struct QuestionKnowledgeLink: Codable, Hashable, Sendable {
    var questionRef: String
    var knowledgePointIds: [String]
    var source: String
    var confidence: Double
    var updatedAt: String

    init(questionRef: String, knowledgePointIds: [String], source: String = "manual",
         confidence: Double = 1.0, updatedAt: String = Clock.iso()) {
        self.questionRef = questionRef
        self.knowledgePointIds = knowledgePointIds
        self.source = source
        self.confidence = confidence
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey { case questionRef, knowledgePointIds, source, confidence, updatedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        questionRef = c.lenient("questionRef", "")
        knowledgePointIds = c.lenient("knowledgePointIds", [String]())
        source = c.lenient("source", "manual")
        confidence = c.lenientNumber("confidence", 1)
        updatedAt = c.lenient("updatedAt", Clock.iso())
    }
}

struct KnowledgeData: Codable, Hashable, Sendable {
    var knowledgeSchemaVersion: Int = 1
    var points: [KnowledgePoint] = []
    var links: [String: QuestionKnowledgeLink] = [:]

    init(knowledgeSchemaVersion: Int = 1, points: [KnowledgePoint] = [],
         links: [String: QuestionKnowledgeLink] = [:]) {
        self.knowledgeSchemaVersion = knowledgeSchemaVersion
        self.points = points
        self.links = links
    }

    enum CodingKeys: String, CodingKey { case knowledgeSchemaVersion, points, links }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        knowledgeSchemaVersion = c.lenientInt("knowledgeSchemaVersion", 1)
        points = c.lenient("points", [KnowledgePoint]())
        links = c.lenient("links", [String: QuestionKnowledgeLink]())
    }

    var activePoints: [KnowledgePoint] {
        points.filter { !$0.isDeleted }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

// MARK: - AI 错题分析

enum AnalysisErrorType: String, CaseIterable, Codable, Sendable {
    case conceptMisunderstanding = "concept_misunderstanding"
    case knowledgeGap = "knowledge_gap"
    case careless = "careless"
    case calculationError = "calculation_error"
    case memoryError = "memory_error"
    case questionMisread = "question_misread"
    case reasoningError = "reasoning_error"
    case unknown = "unknown"

    var label: String {
        switch self {
        case .conceptMisunderstanding: return "概念理解错误"
        case .knowledgeGap: return "知识缺失"
        case .careless: return "粗心"
        case .calculationError: return "计算错误"
        case .memoryError: return "记忆错误"
        case .questionMisread: return "审题错误"
        case .reasoningError: return "推理错误"
        case .unknown: return "无法确定"
        }
    }

    static func label(_ raw: String) -> String {
        AnalysisErrorType(rawValue: raw)?.label ?? "无法确定"
    }

    static func normalize(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return AnalysisErrorType(rawValue: s)?.rawValue ?? AnalysisErrorType.unknown.rawValue
    }
}

struct AnalysisBody: Codable, Hashable, Sendable {
    var errorType: String
    var knowledgePoint: String
    var reason: String
    var correctExplanation: String
    var memoryTip: String
    var suggestedActions: [String]

    init(errorType: String = "unknown", knowledgePoint: String = "", reason: String = "",
         correctExplanation: String = "", memoryTip: String = "", suggestedActions: [String] = []) {
        self.errorType = errorType
        self.knowledgePoint = knowledgePoint
        self.reason = reason
        self.correctExplanation = correctExplanation
        self.memoryTip = memoryTip
        self.suggestedActions = suggestedActions
    }

    enum CodingKeys: String, CodingKey {
        case errorType, knowledgePoint, reason, correctExplanation, memoryTip, suggestedActions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        errorType = AnalysisErrorType.normalize(c.lenient("errorType", "unknown"))
        knowledgePoint = c.lenient("knowledgePoint", "")
        reason = c.lenient("reason", "")
        correctExplanation = c.lenient("correctExplanation", "")
        memoryTip = c.lenient("memoryTip", "")
        suggestedActions = c.lenient("suggestedActions", [String]())
    }
}

struct WrongAnswerAnalysis: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var questionRef: String
    var attemptId: String
    var userAnswer: String
    var correctAnswer: String
    var analysis: AnalysisBody
    var model: String
    var promptVersion: Int
    var questionHash: String
    var questionSnapshot: Question?
    var createdAt: String
    var updatedAt: String
    var userCorrectedType: String

    init(id: String = "analysis-" + UUID().uuidString, questionRef: String,
         attemptId: String = "", userAnswer: String, correctAnswer: String,
         analysis: AnalysisBody, model: String = "", promptVersion: Int = 1,
         questionHash: String = "", questionSnapshot: Question? = nil,
         createdAt: String = Clock.iso(), updatedAt: String = Clock.iso(),
         userCorrectedType: String = "") {
        self.id = id
        self.questionRef = questionRef
        self.attemptId = attemptId
        self.userAnswer = userAnswer
        self.correctAnswer = correctAnswer
        self.analysis = analysis
        self.model = model
        self.promptVersion = promptVersion
        self.questionHash = questionHash
        self.questionSnapshot = questionSnapshot
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.userCorrectedType = userCorrectedType
    }

    var effectiveErrorType: String {
        userCorrectedType.isEmpty ? AnalysisErrorType.normalize(analysis.errorType) : userCorrectedType
    }

    enum CodingKeys: String, CodingKey {
        case id, questionRef, attemptId, userAnswer, correctAnswer, analysis, model
        case promptVersion, questionHash, questionSnapshot, createdAt, updatedAt, userCorrectedType
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = c.lenient("id", "")
        id = raw.isEmpty ? "analysis-" + UUID().uuidString : raw
        questionRef = c.lenient("questionRef", "")
        attemptId = c.lenient("attemptId", "")
        userAnswer = c.lenientAnswer("userAnswer")
        correctAnswer = c.lenientAnswer("correctAnswer")
        analysis = c.lenient("analysis", AnalysisBody())
        model = c.lenient("model", "")
        promptVersion = c.lenientInt("promptVersion", 1)
        questionHash = c.lenient("questionHash", "")
        questionSnapshot = try? c.decodeIfPresent(Question.self, forKey: .questionSnapshot)
        createdAt = c.lenient("createdAt", Clock.iso())
        updatedAt = c.lenient("updatedAt", createdAt)
        userCorrectedType = c.lenient("userCorrectedType", "")
    }
}

// MARK: - 考试备考计划

struct ExamPlanStrategy: Codable, Hashable, Sendable {
    var reviewRatio: Double
    var weakRatio: Double
    var newRatio: Double

    init(reviewRatio: Double = 0.4, weakRatio: Double = 0.4, newRatio: Double = 0.2) {
        self.reviewRatio = reviewRatio
        self.weakRatio = weakRatio
        self.newRatio = newRatio
    }

    enum CodingKeys: String, CodingKey { case reviewRatio, weakRatio, newRatio }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reviewRatio = max(0, c.lenientNumber("reviewRatio", 0.4))
        weakRatio = max(0, c.lenientNumber("weakRatio", 0.4))
        newRatio = max(0, c.lenientNumber("newRatio", 0.2))
    }

    var sum: Double { reviewRatio + weakRatio + newRatio }
    var normalized: ExamPlanStrategy {
        let s = sum
        if s <= 0.000001 { return ExamPlanStrategy() }
        return ExamPlanStrategy(reviewRatio: reviewRatio / s, weakRatio: weakRatio / s, newRatio: newRatio / s)
    }
}

struct ExamPlan: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var examAt: String
    var targetScore: Double
    /// active / paused / archived / completed
    var status: String
    var dailyMinutes: Int
    var knowledgePointIds: [String]
    var strategy: ExamPlanStrategy
    var note: String
    var createdAt: String
    var updatedAt: String

    init(id: String = "exam-" + UUID().uuidString, name: String, examAt: String,
         targetScore: Double = 85, status: String = "active", dailyMinutes: Int = 60,
         knowledgePointIds: [String] = [], strategy: ExamPlanStrategy = ExamPlanStrategy(),
         note: String = "", createdAt: String = Clock.iso(), updatedAt: String = Clock.iso()) {
        self.id = id
        self.name = name
        self.examAt = examAt
        self.targetScore = targetScore
        self.status = status
        self.dailyMinutes = dailyMinutes
        self.knowledgePointIds = knowledgePointIds
        self.strategy = strategy
        self.note = note
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, examAt, targetScore, status, dailyMinutes, knowledgePointIds
        case strategy, note, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = c.lenient("id", "")
        id = raw.isEmpty ? "exam-" + UUID().uuidString : raw
        name = c.lenient("name", "未命名考试")
        examAt = c.lenient("examAt", "")
        targetScore = c.lenientNumber("targetScore", 85)
        let st = c.lenient("status", "active")
        status = ["active", "paused", "archived", "completed"].contains(st) ? st : "active"
        dailyMinutes = max(5, c.lenientInt("dailyMinutes", 60))
        knowledgePointIds = c.lenient("knowledgePointIds", [String]())
        strategy = c.lenient("strategy", ExamPlanStrategy())
        note = c.lenient("note", "")
        let now = Clock.iso()
        createdAt = c.lenient("createdAt", now)
        updatedAt = c.lenient("updatedAt", createdAt)
    }

    func examDate() -> Date? {
        if let d = Clock.date(examAt) { return d }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df.date(from: examAt)
    }

    /// 已过考试时刻的 active/paused 计划视为已完成。
    func effectiveStatus(now: Date = Date()) -> String {
        if status == "archived" { return "archived" }
        if status == "completed" { return "completed" }
        if let d = examDate(), now > d { return "completed" }
        return status
    }
}

struct ExamPlanData: Codable, Hashable, Sendable {
    var examPlanSchemaVersion: Int = 1
    var plans: [ExamPlan] = []
    var activePlanId: String = ""

    init(examPlanSchemaVersion: Int = 1, plans: [ExamPlan] = [], activePlanId: String = "") {
        self.examPlanSchemaVersion = examPlanSchemaVersion
        self.plans = plans
        self.activePlanId = activePlanId
    }

    enum CodingKeys: String, CodingKey { case examPlanSchemaVersion, plans, activePlanId }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        examPlanSchemaVersion = c.lenientInt("examPlanSchemaVersion", 1)
        plans = c.lenient("plans", [ExamPlan]())
        activePlanId = c.lenient("activePlanId", "")
    }

    func activePlan(now: Date = Date()) -> ExamPlan? {
        guard let p = plans.first(where: { $0.id == activePlanId }) else { return nil }
        return p.effectiveStatus(now: now) == "active" ? p : nil
    }
}

// MARK: - 通知配置

struct NotificationRule: Codable, Identifiable, Hashable, Sendable {
    var id: String
    /// daily_study / due_review / exam_countdown / plan_incomplete
    var type: String
    var enabled: Bool
    var hour: Int
    var minute: Int
    /// 1 = 周一 … 7 = 周日
    var weekdays: [Int]
    var title: String
    var body: String

    init(id: String, type: String, enabled: Bool = false, hour: Int = 20, minute: Int = 0,
         weekdays: [Int] = [1, 2, 3, 4, 5, 6, 7], title: String = "", body: String = "") {
        self.id = id
        self.type = type
        self.enabled = enabled
        self.hour = hour
        self.minute = minute
        self.weekdays = weekdays
        self.title = title
        self.body = body
    }

    enum CodingKeys: String, CodingKey { case id, type, enabled, hour, minute, weekdays, title, body }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient("id", "rule-" + UUID().uuidString)
        type = c.lenient("type", "daily_study")
        enabled = c.lenient("enabled", false)
        hour = min(23, max(0, c.lenientInt("hour", 20)))
        minute = min(59, max(0, c.lenientInt("minute", 0)))
        // 显式空数组（用户取消全部星期）必须保留；只有缺键时用默认全周。
        if c.hasKey("weekdays") {
            let w = c.lenient("weekdays", [Int]())
            weekdays = Array(Set(w.filter { (1...7).contains($0) })).sorted()
        } else {
            weekdays = [1, 2, 3, 4, 5, 6, 7]
        }
        title = c.lenient("title", "")
        body = c.lenient("body", "")
    }
}

struct NotificationPrefs: Codable, Hashable, Sendable {
    var schemaVersion: Int = 1
    var rules: [NotificationRule] = []
    var updatedAt: String = Clock.iso()

    init(schemaVersion: Int = 1, rules: [NotificationRule] = [], updatedAt: String = Clock.iso()) {
        self.schemaVersion = schemaVersion
        self.rules = rules
        self.updatedAt = updatedAt
    }

    static func defaults() -> NotificationPrefs {
        NotificationPrefs(rules: [
            NotificationRule(id: "daily_study", type: "daily_study", hour: 20, minute: 30,
                             title: "今天还有学习任务", body: ""),
            NotificationRule(id: "due_review", type: "due_review", hour: 8, minute: 0,
                             title: "有到期复习", body: ""),
            NotificationRule(id: "exam_countdown", type: "exam_countdown", hour: 9, minute: 0,
                             title: "考试倒计时", body: ""),
            NotificationRule(id: "plan_incomplete", type: "plan_incomplete", hour: 21, minute: 0,
                             title: "今日计划未完成", body: "")
        ])
    }

    enum CodingKeys: String, CodingKey { case schemaVersion, rules, updatedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = c.lenientInt("schemaVersion", 1)
        let r = c.lenient("rules", [NotificationRule]())
        rules = r.isEmpty ? NotificationPrefs.defaults().rules : r
        updatedAt = c.lenient("updatedAt", Clock.iso())
    }

    func rule(_ type: String) -> NotificationRule? { rules.first { $0.type == type } }
}

// MARK: - 备份配置

struct BackupCfg: Codable, Equatable, Hashable, Sendable {
    var autoEnabled = false
    var keepCount = 3

    init(autoEnabled: Bool = false, keepCount: Int = 3) {
        self.autoEnabled = autoEnabled
        self.keepCount = keepCount
    }

    enum CodingKeys: String, CodingKey { case autoEnabled, keepCount }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoEnabled = c.lenient("autoEnabled", false)
        keepCount = min(20, max(1, c.lenientInt("keepCount", 3)))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(autoEnabled, forKey: .autoEnabled)
        try c.encode(min(20, max(1, keepCount)), forKey: .keepCount)
    }
}

// MARK: - 备份清单

struct BackupManifestAsset: Codable, Hashable, Sendable {
    var assetId: String
    var path: String
    var mimeType: String
    var size: Int
    var sha256: String

    enum CodingKeys: String, CodingKey { case assetId, path, mimeType, size, sha256 }
}

struct BackupManifestCounts: Codable, Hashable, Sendable {
    var papers: Int = 0
    var wrong: Int = 0
    var records: Int = 0
    var aiAnalyses: Int = 0
    var examPlans: Int = 0
    var knowledgePoints: Int = 0
    var assets: Int = 0

    enum CodingKeys: String, CodingKey {
        case papers, wrong, records, aiAnalyses, examPlans, knowledgePoints, assets
    }
}

struct BackupManifestData: Codable, Hashable, Sendable {
    var version: Int = 3
    var questionSchemaVersion: Int = 1
    var counts: BackupManifestCounts = BackupManifestCounts()

    enum CodingKeys: String, CodingKey { case version, questionSchemaVersion, counts }
}

struct BackupManifest: Codable, Hashable, Sendable {
    var app: String = "zhiyue-tiku"
    var backupSchemaVersion: Int = 1
    var backupId: String = "backup-" + UUID().uuidString
    var createdAt: String = Clock.iso()
    var appVersion: String = "1.6.1"
    var platform: String = "ios"
    var data: BackupManifestData = BackupManifestData()
    var assets: [BackupManifestAsset] = []
    var files: [String] = []

    enum CodingKeys: String, CodingKey {
        case app, backupSchemaVersion, backupId, createdAt, appVersion, platform, data, assets, files
    } 
}

struct BackupChecksums: Codable, Hashable, Sendable {
    var algorithm: String = "sha256"
    var files: [String: String] = [:]

    enum CodingKeys: String, CodingKey { case algorithm, files }
}

struct BackupRecord: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var fileName: String
    var createdAt: String
    var size: Int
    var appVersion: String
    var platform: String
    var note: String
    var auto: Bool
    var counts: BackupManifestCounts
}

// MARK: - 导入草稿

struct ImportQuestionDraft: Codable, Identifiable, Hashable, Sendable {
    var draftId: String
    var sourceFileId: String
    var sourcePage: Int?
    var sourceSheet: String
    var sourceParagraph: Int?
    /// single / multi / judge / fill / short_answer / programming
    var type: String
    var question: String
    var options: [String]
    var answer: String
    var explanation: String
    var score: Double
    var tags: [String]
    var assetIds: [String]
    var confidence: Double
    var warnings: [String]

    var id: String { draftId }

    init(draftId: String = "draft-" + UUID().uuidString, sourceFileId: String = "",
         sourcePage: Int? = nil, sourceSheet: String = "", sourceParagraph: Int? = nil,
         type: String = "single", question: String, options: [String] = [], answer: String = "",
         explanation: String = "", score: Double = 5, tags: [String] = [], assetIds: [String] = [],
         confidence: Double = 0.8, warnings: [String] = []) {
        self.draftId = draftId
        self.sourceFileId = sourceFileId
        self.sourcePage = sourcePage
        self.sourceSheet = sourceSheet
        self.sourceParagraph = sourceParagraph
        self.type = type
        self.question = question
        self.options = options
        self.answer = answer
        self.explanation = explanation
        self.score = score
        self.tags = tags
        self.assetIds = assetIds
        self.confidence = confidence
        self.warnings = warnings
    }

    enum CodingKeys: String, CodingKey {
        case draftId, sourceFileId, sourcePage, sourceSheet, sourceParagraph
        case type, question, options, answer, explanation, score, tags, assetIds, confidence, warnings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        draftId = c.lenient("draftId", "draft-" + UUID().uuidString)
        sourceFileId = c.lenient("sourceFileId", "")
        sourcePage = try? c.decodeIfPresent(Int.self, forKey: .sourcePage)
        sourceSheet = c.lenient("sourceSheet", "")
        sourceParagraph = try? c.decodeIfPresent(Int.self, forKey: .sourceParagraph)
        type = c.lenient("type", "single")
        question = c.lenient("question", "")
        options = c.lenient("options", [String]())
        answer = c.lenientAnswer("answer")
        explanation = c.lenient("explanation", "")
        score = c.lenientNumber("score", 5)
        tags = c.lenient("tags", [String]())
        assetIds = c.lenient("assetIds", [String]())
        confidence = c.lenientNumber("confidence", 0.8)
        warnings = c.lenient("warnings", [String]())
    }
}

struct DataIssue: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var code: String
    var severity: String
    var message: String
    var paperId: String
    var paperTitle: String
    var questionRef: String
    var questionId: String
    var autoFixable: Bool
    var assetId: String
}

struct DataCheckReport: Codable, Hashable, Sendable {
    var issues: [DataIssue] = []
    var errorCount: Int { issues.filter { $0.severity == "error" }.count }
    var warningCount: Int { issues.filter { $0.severity == "warning" }.count }
}

struct DedupItem: Codable, Identifiable, Hashable, Sendable {
    var ref: String
    var paperId: String
    var paperTitle: String
    var questionPreview: String
    var question: Question
    var id: String { ref }
}

struct DedupGroup: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var items: [DedupItem]
    var similarity: Double
    var level: String
    var reason: [String]
    var status: String
}

// MARK: - 智能组卷策略

struct SmartPaperStrategy: Codable, Hashable, Sendable {
    var preset: String
    var totalQuestions: Int
    var totalScore: Double
    var duration: Int
    var mode: String
    var difficulty: [String: Double]
    var typeQuotas: [String: Double]
    var knowledgeWeights: [String: Double]
    var sources: [String]
    var collectionId: String
    var avoidRecentlyCorrect: Bool
    var seed: String

    init(preset: String = "balanced", totalQuestions: Int = 20, totalScore: Double = 0,
         duration: Int = 30, mode: String = "practice",
         difficulty: [String: Double] = ["easy": 0.2, "medium": 0.5, "hard": 0.3],
         typeQuotas: [String: Double] = [:], knowledgeWeights: [String: Double] = [:],
         sources: [String] = ["bank"], collectionId: String = "",
         avoidRecentlyCorrect: Bool = true, seed: String = "") {
        self.preset = preset
        self.totalQuestions = totalQuestions
        self.totalScore = totalScore
        self.duration = duration
        self.mode = mode
        self.difficulty = difficulty
        self.typeQuotas = typeQuotas
        self.knowledgeWeights = knowledgeWeights
        self.sources = sources
        self.collectionId = collectionId
        self.avoidRecentlyCorrect = avoidRecentlyCorrect
        self.seed = seed
    }

    enum CodingKeys: String, CodingKey {
        case preset, totalQuestions, totalScore, duration, mode, difficulty, typeQuotas
        case knowledgeWeights, sources, collectionId, avoidRecentlyCorrect, seed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preset = c.lenient("preset", "balanced")
        totalQuestions = max(1, c.lenientInt("totalQuestions", 20))
        totalScore = max(0, c.lenientNumber("totalScore", 0))
        duration = max(5, c.lenientInt("duration", 30))
        mode = c.lenient("mode", "practice")
        let d = c.lenient("difficulty", [String: Double]())
        difficulty = d.isEmpty ? ["easy": 0.2, "medium": 0.5, "hard": 0.3] : d
        typeQuotas = c.lenient("typeQuotas", [String: Double]())
        knowledgeWeights = c.lenient("knowledgeWeights", [String: Double]())
        let s = c.lenient("sources", [String]())
        sources = s.isEmpty ? ["bank"] : s
        collectionId = c.lenient("collectionId", "")
        avoidRecentlyCorrect = c.lenient("avoidRecentlyCorrect", true)
        seed = c.lenient("seed", "")
    }
}

struct SmartGenerationSnapshot: Codable, Hashable, Sendable {
    var candidateCount: Int
    var selectedCount: Int
    var typeCounts: [String: Int]
    var difficultyCounts: [String: Int]
    var createdAt: String
    /// 各来源实际命中候选数（014）。
    var sourceCounts: [String: Int] = [:]

    init(candidateCount: Int = 0, selectedCount: Int = 0, typeCounts: [String: Int] = [:],
         difficultyCounts: [String: Int] = [:], createdAt: String = Clock.iso(),
         sourceCounts: [String: Int] = [:]) {
        self.candidateCount = candidateCount
        self.selectedCount = selectedCount
        self.typeCounts = typeCounts
        self.difficultyCounts = difficultyCounts
        self.createdAt = createdAt
        self.sourceCounts = sourceCounts
    }

    enum CodingKeys: String, CodingKey {
        case candidateCount, selectedCount, typeCounts, difficultyCounts, createdAt, sourceCounts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        candidateCount = c.lenientInt("candidateCount", 0)
        selectedCount = c.lenientInt("selectedCount", 0)
        typeCounts = c.lenient("typeCounts", [String: Int]())
        difficultyCounts = c.lenient("difficultyCounts", [String: Int]())
        createdAt = c.lenient("createdAt", Clock.iso())
        sourceCounts = c.lenient("sourceCounts", [String: Int]())
    }
}

// MARK: - 学习报告

struct KnowledgeMastery: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var totalQuestions: Int
    var sampleCount: Int
    var accuracy: Double
    var reviewScore: Double
    var coverage: Double
    var mastery: Double
    /// mastered / basic / needs_boost / weak / insufficient
    var status: String
    var risk: Double
    var linkedRefs: [String]
}

struct TrendBucket: Codable, Hashable, Sendable {
    var key: String
    var label: String
    var answered: Int
    var correct: Int
    var accuracy: Double
}

struct ErrorTypeCount: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var label: String
    var count: Int
}

struct KnowledgeReportData: Codable, Hashable, Sendable {
    var period: String = "all"
    var answeredCount: Int = 0
    var questionCount: Int = 0
    var accuracy: Double = 0
    var avgSeconds: Double = 0
    var progressDelta: Double = 0
    var hasProgress: Bool = false
    var daily: [TrendBucket] = []
    var weekly: [TrendBucket] = []
    var monthly: [TrendBucket] = []
    var mastery: [KnowledgeMastery] = []
    var errorTypes: [ErrorTypeCount] = []
    var weakRefs: [String] = []
}
