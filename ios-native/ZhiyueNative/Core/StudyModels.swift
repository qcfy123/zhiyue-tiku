import Foundation

// MARK: - 统一题目引用

/// 所有个人学习数据都通过 paperId + questionId 组成的 questionRef 关联题目，
/// 不把收藏、笔记、难度写进 Question，也不拿题干文本当 ID。
enum QuestionRef {
    static func make(_ paperId: String, _ questionId: String) -> String {
        paperId + ":" + questionId
    }

    /// paperId 不允许含冒号（Paper.isValidID 已限制），所以按第一个冒号拆分是安全的。
    static func parse(_ ref: String) -> (paperId: String, questionId: String)? {
        guard let i = ref.firstIndex(of: ":") else { return nil }
        let p = String(ref[..<i])
        let q = String(ref[ref.index(after: i)...])
        guard !p.isEmpty, !q.isEmpty else { return nil }
        return (p, q)
    }
}

/// 个人难度：第一版只做个人掌握难度，用户手动设置优先，系统不自动覆盖。
enum StudyDifficulty {
    static let all = ["easy", "medium", "hard"]

    static func label(_ v: String) -> String {
        switch v {
        case "easy": return "简单"
        case "medium": return "中等"
        case "hard": return "困难"
        default: return "未设置"
        }
    }
}

// MARK: - 用户题目状态（收藏 / 难度 / 笔记）

struct UserQuestionState: Codable, Identifiable, Hashable, Sendable {
    /// 等于 questionRef。
    var id: String
    var paperId: String
    var questionId: String
    var isFavorite: Bool
    var difficulty: String
    var note: String
    var createdAt: String
    var updatedAt: String

    init(id: String, paperId: String = "", questionId: String = "",
         isFavorite: Bool = false, difficulty: String = "", note: String = "",
         createdAt: String = Clock.iso(), updatedAt: String = Clock.iso()) {
        self.id = id
        self.paperId = paperId
        self.questionId = questionId
        self.isFavorite = isFavorite
        self.difficulty = difficulty
        self.note = note
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 空状态（没收藏、没难度、没笔记）不保留记录，避免生成大量无用条目。
    var isEmpty: Bool { !isFavorite && difficulty.isEmpty && note.isEmpty }

    enum CodingKeys: String, CodingKey {
        case id, paperId, questionId, isFavorite, difficulty, note, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = c.lenient("id", "")
        let pid = c.lenient("paperId", "")
        let qid = c.lenient("questionId", "")
        let parsed = QuestionRef.parse(rawId)
        paperId = pid.isEmpty ? (parsed?.paperId ?? "") : pid
        questionId = qid.isEmpty ? (parsed?.questionId ?? "") : qid
        id = rawId.isEmpty ? QuestionRef.make(paperId, questionId) : rawId
        isFavorite = c.lenient("isFavorite", false)
        let d = c.lenient("difficulty", "")
        difficulty = StudyDifficulty.all.contains(d) ? d : ""
        note = c.lenient("note", "")
        let now = Clock.iso()
        createdAt = c.lenient("createdAt", now)
        updatedAt = c.lenient("updatedAt", createdAt)
    }
}

// MARK: - 自定义专题夹

struct StudyCollection: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var description: String
    var color: String
    var sortOrder: Int
    var createdAt: String
    var updatedAt: String
    /// 删除墓碑：删除不立即消失，云同步才能把「已删除」传播给另一台设备。
    var deletedAt: String?

    init(id: String = UUID().uuidString, name: String, description: String = "",
         color: String = "orange", sortOrder: Int = 0,
         createdAt: String = Clock.iso(), updatedAt: String = Clock.iso(), deletedAt: String? = nil) {
        self.id = id
        self.name = name
        self.description = description
        self.color = color
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    var isDeleted: Bool { deletedAt != nil }

    enum CodingKeys: String, CodingKey {
        case id, name, description, color, sortOrder, createdAt, updatedAt, deletedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = c.lenient("id", "")
        id = rawId.isEmpty ? UUID().uuidString : rawId
        name = c.lenient("name", "未命名专题")
        description = c.lenient("description", "")
        color = c.lenient("color", "orange")
        sortOrder = c.lenientInt("sortOrder", 0)
        let now = Clock.iso()
        createdAt = c.lenient("createdAt", now)
        updatedAt = c.lenient("updatedAt", createdAt)
        let del = c.lenient("deletedAt", "")
        deletedAt = del.isEmpty ? nil : del
    }
}

struct CollectionItem: Codable, Identifiable, Hashable, Sendable {
    /// collectionId|questionRef
    var id: String
    var collectionId: String
    var questionRef: String
    var addedAt: String
    var updatedAt: String
    var deletedAt: String?

    init(collectionId: String, questionRef: String,
         addedAt: String = Clock.iso(), updatedAt: String = Clock.iso(), deletedAt: String? = nil) {
        self.id = collectionId + "|" + questionRef
        self.collectionId = collectionId
        self.questionRef = questionRef
        self.addedAt = addedAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    var isDeleted: Bool { deletedAt != nil }

    enum CodingKeys: String, CodingKey {
        case id, collectionId, questionRef, addedAt, updatedAt, deletedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let cid = c.lenient("collectionId", "")
        let ref = c.lenient("questionRef", "")
        let rawId = c.lenient("id", "")
        collectionId = cid
        questionRef = ref
        id = rawId.isEmpty ? (cid + "|" + ref) : rawId
        let now = Clock.iso()
        addedAt = c.lenient("addedAt", now)
        updatedAt = c.lenient("updatedAt", addedAt)
        let del = c.lenient("deletedAt", "")
        deletedAt = del.isEmpty ? nil : del
    }
}

// MARK: - 间隔复习

enum ReviewRating: String, CaseIterable, Codable, Sendable {
    case again, hard, good, easy

    var label: String {
        switch self {
        case .again: return "忘记"
        case .hard: return "困难"
        case .good: return "一般"
        case .easy: return "简单"
        }
    }
}

struct ReviewState: Codable, Hashable, Sendable {
    var questionRef: String
    var stage: Int
    var repetitions: Int
    var intervalDays: Double
    var easeFactor: Double
    var lastReviewedAt: String
    var nextReviewAt: String
    var lastRating: String
    var lapseCount: Int
    var updatedAt: String
    var algorithmVersion: Int

    init(questionRef: String, stage: Int = 0, repetitions: Int = 0,
         intervalDays: Double = 0, easeFactor: Double = 2.5,
         lastReviewedAt: String = "", nextReviewAt: String = "",
         lastRating: String = "", lapseCount: Int = 0,
         updatedAt: String = Clock.iso(), algorithmVersion: Int = 1) {
        self.questionRef = questionRef
        self.stage = stage
        self.repetitions = repetitions
        self.intervalDays = intervalDays
        self.easeFactor = easeFactor
        self.lastReviewedAt = lastReviewedAt
        self.nextReviewAt = nextReviewAt
        self.lastRating = lastRating
        self.lapseCount = lapseCount
        self.updatedAt = updatedAt
        self.algorithmVersion = algorithmVersion
    }

    /// 新加入复习、还没评过。
    var isNew: Bool { lastReviewedAt.isEmpty }

    var nextDate: Date? { Clock.date(nextReviewAt) }

    enum CodingKeys: String, CodingKey {
        case questionRef, stage, repetitions, intervalDays, easeFactor
        case lastReviewedAt, nextReviewAt, lastRating, lapseCount, updatedAt, algorithmVersion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        questionRef = c.lenient("questionRef", "")
        stage = c.lenientInt("stage", 0)
        repetitions = c.lenientInt("repetitions", 0)
        intervalDays = c.lenientNumber("intervalDays", 0)
        easeFactor = c.lenientNumber("easeFactor", 2.5)
        lastReviewedAt = c.lenient("lastReviewedAt", "")
        nextReviewAt = c.lenient("nextReviewAt", "")
        lastRating = c.lenient("lastRating", "")
        lapseCount = c.lenientInt("lapseCount", 0)
        updatedAt = c.lenient("updatedAt", Clock.iso())
        algorithmVersion = c.lenientInt("algorithmVersion", 1)
    }
}

struct ReviewEvent: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var questionRef: String
    var rating: String
    var reviewedAt: String
    var prevIntervalDays: Double
    var newIntervalDays: Double
    var prevStage: Int
    var newStage: Int
    var prevEase: Double
    var newEase: Double
    var answerCorrect: Bool?
    var algorithmVersion: Int
    /// 题目快照摘要：原题删除后复习历史仍能看懂当时复习的是什么（151）。
    var questionPreview: String = ""
    var paperTitle: String = ""

    init(id: String = UUID().uuidString, questionRef: String, rating: String,
         reviewedAt: String = Clock.iso(), prevIntervalDays: Double = 0, newIntervalDays: Double = 0,
         prevStage: Int = 0, newStage: Int = 0, prevEase: Double = 2.5, newEase: Double = 2.5,
         answerCorrect: Bool? = nil, algorithmVersion: Int = 1,
         questionPreview: String = "", paperTitle: String = "") {
        self.id = id
        self.questionRef = questionRef
        self.rating = rating
        self.reviewedAt = reviewedAt
        self.prevIntervalDays = prevIntervalDays
        self.newIntervalDays = newIntervalDays
        self.prevStage = prevStage
        self.newStage = newStage
        self.prevEase = prevEase
        self.newEase = newEase
        self.answerCorrect = answerCorrect
        self.algorithmVersion = algorithmVersion
        self.questionPreview = questionPreview
        self.paperTitle = paperTitle
    }

    enum CodingKeys: String, CodingKey {
        case id, questionRef, rating, reviewedAt, prevIntervalDays, newIntervalDays
        case prevStage, newStage, prevEase, newEase, answerCorrect, algorithmVersion
        case questionPreview, paperTitle
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = c.lenient("id", "")
        id = rawId.isEmpty ? UUID().uuidString : rawId
        questionRef = c.lenient("questionRef", "")
        rating = c.lenient("rating", "good")
        reviewedAt = c.lenient("reviewedAt", Clock.iso())
        prevIntervalDays = c.lenientNumber("prevIntervalDays", 0)
        newIntervalDays = c.lenientNumber("newIntervalDays", 0)
        prevStage = c.lenientInt("prevStage", 0)
        newStage = c.lenientInt("newStage", 0)
        prevEase = c.lenientNumber("prevEase", 2.5)
        newEase = c.lenientNumber("newEase", 2.5)
        if let key = c.allKeys.first(where: { $0.stringValue == "answerCorrect" }),
           let v = try? c.decode(Bool.self, forKey: key) {
            answerCorrect = v
        } else {
            answerCorrect = nil
        }
        algorithmVersion = c.lenientInt("algorithmVersion", 1)
        questionPreview = c.lenient("questionPreview", "")
        paperTitle = c.lenient("paperTitle", "")
    }
}

// MARK: - 每日学习计划

struct DailyPlanConfig: Codable, Hashable, Sendable {
    var id: String
    var dailyQuestionTarget: Int
    var dailyMinuteTarget: Int
    var newQuestionLimit: Int
    var reviewLimit: Int
    var enabled: Bool
    /// 1 = 周一 … 7 = 周日。
    var weekdays: [Int]
    /// 本地日期 yyyy-MM-dd；空 = 未设置。
    var examDate: String
    var updatedAt: String

    init(id: String = "default", dailyQuestionTarget: Int = 30, dailyMinuteTarget: Int = 20,
         newQuestionLimit: Int = 15, reviewLimit: Int = 50, enabled: Bool = true,
         weekdays: [Int] = [1, 2, 3, 4, 5, 6, 7], examDate: String = "",
         updatedAt: String = Clock.iso()) {
        self.id = id
        self.dailyQuestionTarget = dailyQuestionTarget
        self.dailyMinuteTarget = dailyMinuteTarget
        self.newQuestionLimit = newQuestionLimit
        self.reviewLimit = reviewLimit
        self.enabled = enabled
        self.weekdays = weekdays
        self.examDate = examDate
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, dailyQuestionTarget, dailyMinuteTarget, newQuestionLimit, reviewLimit
        case enabled, weekdays, examDate, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient("id", "default")
        dailyQuestionTarget = max(1, c.lenientInt("dailyQuestionTarget", 30))
        dailyMinuteTarget = max(1, c.lenientInt("dailyMinuteTarget", 20))
        newQuestionLimit = max(0, c.lenientInt("newQuestionLimit", 15))
        reviewLimit = max(1, c.lenientInt("reviewLimit", 50))
        enabled = c.lenient("enabled", true)
        // 显式空数组 = 用户取消了所有星期，必须原样保留；只有旧数据缺键时才回落全周。
        if c.hasKey("weekdays") {
            let w = c.lenient("weekdays", [Int]())
            weekdays = Array(Set(w.filter { (1...7).contains($0) })).sorted()
        } else {
            weekdays = [1, 2, 3, 4, 5, 6, 7]
        }
        examDate = c.lenient("examDate", "")
        updatedAt = c.lenient("updatedAt", Clock.iso())
    }
}

struct DailyStudyRecord: Codable, Hashable, Sendable {
    /// 本地日期 yyyy-MM-dd。
    var date: String
    var reviewedCount: Int
    var newQuestionCount: Int
    var practiceCount: Int
    var uniqueQuestionCount: Int
    var answerCount: Int
    var usedSeconds: Int
    var completed: Bool
    var completedAt: String
    var updatedAt: String
    /// 当天做过的题目引用集合（合并去重与 uniqueQuestionCount 口径）。
    var refs: [String]
    /// 当天完成过复习的题目引用集合（同一题重复复习只算一次）。
    var reviewRefs: [String]
    /// 增量合并用的分设备 / 分会话计数（A39）：answerCount / practiceCount / newQuestionCount /
    /// usedSeconds 由这些分项求和得出，云端合并做并集而不丢多设备增量。
    var answerBySession: [String: Int] = [:]
    var newBySession: [String: Int] = [:]
    var secondsBySession: [String: Int] = [:]
    var practiceSessions: [String] = []

    init(date: String, reviewedCount: Int = 0, newQuestionCount: Int = 0, practiceCount: Int = 0,
         uniqueQuestionCount: Int = 0, answerCount: Int = 0, usedSeconds: Int = 0,
         completed: Bool = false, completedAt: String = "", updatedAt: String = Clock.iso(),
         refs: [String] = [], reviewRefs: [String] = [],
         answerBySession: [String: Int] = [:], newBySession: [String: Int] = [:],
         secondsBySession: [String: Int] = [:], practiceSessions: [String] = []) {
        self.date = date
        self.reviewedCount = reviewedCount
        self.newQuestionCount = newQuestionCount
        self.practiceCount = practiceCount
        self.uniqueQuestionCount = uniqueQuestionCount
        self.answerCount = answerCount
        self.usedSeconds = usedSeconds
        self.completed = completed
        self.completedAt = completedAt
        self.updatedAt = updatedAt
        self.refs = refs
        self.reviewRefs = reviewRefs
        self.answerBySession = answerBySession
        self.newBySession = newBySession
        self.secondsBySession = secondsBySession
        self.practiceSessions = practiceSessions
    }

    enum CodingKeys: String, CodingKey {
        case date, reviewedCount, newQuestionCount, practiceCount, uniqueQuestionCount
        case answerCount, usedSeconds, completed, completedAt, updatedAt, refs, reviewRefs
        case answerBySession, newBySession, secondsBySession, practiceSessions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = c.lenient("date", "")
        reviewedCount = c.lenientInt("reviewedCount", 0)
        newQuestionCount = c.lenientInt("newQuestionCount", 0)
        practiceCount = c.lenientInt("practiceCount", 0)
        uniqueQuestionCount = c.lenientInt("uniqueQuestionCount", 0)
        answerCount = c.lenientInt("answerCount", 0)
        usedSeconds = c.lenientInt("usedSeconds", 0)
        completed = c.lenient("completed", false)
        completedAt = c.lenient("completedAt", "")
        updatedAt = c.lenient("updatedAt", Clock.iso())
        refs = c.lenient("refs", [String]())
        reviewRefs = c.lenient("reviewRefs", [String]())
        answerBySession = c.lenient("answerBySession", [String: Int]())
        newBySession = c.lenient("newBySession", [String: Int]())
        secondsBySession = c.lenient("secondsBySession", [String: Int]())
        practiceSessions = c.lenient("practiceSessions", [String]())
    }
}

// MARK: - 练习来源

struct PracticeFilter: Codable, Hashable, Sendable {
    var paperIds: [String] = []
    var subjects: [String] = []
    var types: [String] = []
    var tags: [String] = []
    var difficulty: [String] = []
    /// "", "favorite", "notFavorite"
    var favorite: String = ""
    /// "", "missed", "notMissed", "mastered", "unmastered"
    var wrongState: String = ""
    /// "", "none", "due", "mastered", "overdue"
    var reviewState: String = ""
    /// "", "undone", "done", "correct", "wrong"
    var doneState: String = ""
    var keyword: String = ""

    init() {}

    init(paperIds: [String] = [], subjects: [String] = [], types: [String] = [], tags: [String] = [],
         difficulty: [String] = [], favorite: String = "", wrongState: String = "",
         reviewState: String = "", doneState: String = "", keyword: String = "") {
        self.paperIds = paperIds
        self.subjects = subjects
        self.types = types
        self.tags = tags
        self.difficulty = difficulty
        self.favorite = favorite
        self.wrongState = wrongState
        self.reviewState = reviewState
        self.doneState = doneState
        self.keyword = keyword
    }

    var isEmpty: Bool {
        paperIds.isEmpty && subjects.isEmpty && types.isEmpty && tags.isEmpty && difficulty.isEmpty
            && favorite.isEmpty && wrongState.isEmpty && reviewState.isEmpty && doneState.isEmpty
            && keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct PracticeSource: Codable, Hashable, Sendable {
    /// paper / wrong / favorite / collection / filtered / review / random / smart
    var kind: String
    var filters: PracticeFilter
    var questionRefs: [String]
    var collectionId: String
    /// 智能组卷策略与生成快照（1.6.0）
    var smartStrategy: SmartPaperStrategy?
    var smartSnapshot: SmartGenerationSnapshot?

    init(kind: String = "paper", filters: PracticeFilter = PracticeFilter(),
         questionRefs: [String] = [], collectionId: String = "",
         smartStrategy: SmartPaperStrategy? = nil, smartSnapshot: SmartGenerationSnapshot? = nil) {
        self.kind = kind
        self.filters = filters
        self.questionRefs = questionRefs
        self.collectionId = collectionId
        self.smartStrategy = smartStrategy
        self.smartSnapshot = smartSnapshot
    }

    var label: String {
        switch kind {
        case "paper": return "整套试卷"
        case "wrong": return "错题重练"
        case "favorite": return "收藏练习"
        case "collection": return "专题练习"
        case "filtered": return "专项练习"
        case "review": return "今日复习"
        case "random": return "随机练习"
        case "smart": return "智能组卷"
        default: return "练习"
        }
    }

    enum CodingKeys: String, CodingKey {
        case kind, filters, questionRefs, collectionId, smartStrategy, smartSnapshot
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.lenient("kind", "paper")
        filters = c.lenient("filters", PracticeFilter())
        questionRefs = c.lenient("questionRefs", [String]())
        collectionId = c.lenient("collectionId", "")
        smartStrategy = try? c.decodeIfPresent(SmartPaperStrategy.self, forKey: .smartStrategy)
        smartSnapshot = try? c.decodeIfPresent(SmartGenerationSnapshot.self, forKey: .smartSnapshot)
    }
}

// MARK: - 学习数据集合

struct StudyData: Codable, Sendable {
    var studySchemaVersion: Int
    var userQuestionStates: [String: UserQuestionState]
    var collections: [StudyCollection]
    var collectionItems: [String: CollectionItem]
    var reviewStates: [String: ReviewState]
    var reviewEvents: [ReviewEvent]
    var dailyPlan: DailyPlanConfig
    var dailyRecords: [String: DailyStudyRecord]
    /// 最近搜索词（仅本机，不参与云端合并）。
    var recentSearches: [String]

    init() {
        studySchemaVersion = 1
        userQuestionStates = [:]
        collections = []
        collectionItems = [:]
        reviewStates = [:]
        reviewEvents = []
        dailyPlan = DailyPlanConfig()
        dailyRecords = [:]
        recentSearches = []
    }

    enum CodingKeys: String, CodingKey {
        case studySchemaVersion, userQuestionStates, collections, collectionItems
        case reviewStates, reviewEvents, dailyPlan, dailyRecords, recentSearches
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        studySchemaVersion = c.lenientInt("studySchemaVersion", 1)
        userQuestionStates = c.lenient("userQuestionStates", [String: UserQuestionState]())
        collections = c.lenient("collections", [StudyCollection]())
        collectionItems = c.lenient("collectionItems", [String: CollectionItem]())
        reviewStates = c.lenient("reviewStates", [String: ReviewState]())
        reviewEvents = c.lenient("reviewEvents", [ReviewEvent]())
        dailyPlan = c.lenient("dailyPlan", DailyPlanConfig())
        dailyRecords = c.lenient("dailyRecords", [String: DailyStudyRecord]())
        recentSearches = c.lenient("recentSearches", [String]())
    }

    /// 当前有效的专题（未删除）。
    var activeCollections: [StudyCollection] {
        collections.filter { !$0.isDeleted }.sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
    }

    /// 专题内有效成员。
    func activeItems(in collectionId: String) -> [CollectionItem] {
        collectionItems.values
            .filter { $0.collectionId == collectionId && !$0.isDeleted }
            .sorted { $0.addedAt < $1.addedAt }
    }
}
