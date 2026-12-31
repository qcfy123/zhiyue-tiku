import Foundation

/// data.json 的完整内容。
///
/// 字段名与含义是数据契约：网页版与旧版原生都按这套结构读写，备份在两端之间可以直传。
struct DataPayload: Codable, Sendable {
    var version = 3
    var questionSchemaVersion = 1
    var papers: [Paper] = []
    var wrong: [WrongItem] = []
    var records: [ExamRecord] = []
    var settings = Settings()
    /// AI 会话：key = aiChatKey(题目) 或 free|UUID。
    var chats: [String: ChatSession] = [:]
    /// 已保存的作答进度：key = paperId|mode。
    var attempts: [String: Attempt] = [:]
    /// 独立的学习数据层：收藏 / 笔记 / 难度 / 专题 / 复习 / 每日计划与记录。
    var study: StudyData = StudyData()
    // 1.6.0 扩展
    var assets = AssetIndex()
    var knowledge = KnowledgeData()
    var aiAnalyses: [WrongAnswerAnalysis] = []
    var examPlans = ExamPlanData()
    var notifications = NotificationPrefs.defaults()
    var questionMerges: [String: QuestionMerge] = [:]
    var importTemplates: [String: [String: String]] = [:]
    /// JSON 备份内嵌的资源文件（assetId → base64）：完整备份不丢题图（A69）。
    var assetBlobs: [String: String] = [:]

    init() {}

    init(papers: [Paper], wrong: [WrongItem], records: [ExamRecord], settings: Settings,
         chats: [String: ChatSession] = [:], attempts: [String: Attempt] = [:],
         study: StudyData = StudyData(), assets: AssetIndex = AssetIndex(),
         knowledge: KnowledgeData = KnowledgeData(),
         aiAnalyses: [WrongAnswerAnalysis] = [], examPlans: ExamPlanData = ExamPlanData(),
         notifications: NotificationPrefs = NotificationPrefs.defaults(),
         questionMerges: [String: QuestionMerge] = [:],
         importTemplates: [String: [String: String]] = [:],
         assetBlobs: [String: String] = [:]) {
        self.papers = papers
        self.wrong = wrong
        self.records = records
        self.settings = settings
        self.chats = chats
        self.attempts = attempts
        self.study = study
        self.assets = assets
        self.knowledge = knowledge
        self.aiAnalyses = aiAnalyses
        self.examPlans = examPlans
        self.notifications = notifications
        self.questionMerges = questionMerges
        self.importTemplates = importTemplates
        self.assetBlobs = assetBlobs
    }

    enum CodingKeys: String, CodingKey {
        case version, questionSchemaVersion, papers, wrong, records, settings, chats, attempts, study
        case assets, knowledge, aiAnalyses, examPlans, notifications, questionMerges, importTemplates
        case assetBlobs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.lenient("version", 2)
        questionSchemaVersion = c.lenientInt("questionSchemaVersion", 1)
        // 核心集合/配置字段：键缺失（旧版本）才用默认值；字段存在但类型损坏则抛错，
        // 交由 AppStore 归档原文件并提示，绝不用空数组/默认设置覆盖（F-002）。
        papers = try c.strict("papers", [Paper]())
        wrong = try c.strict("wrong", [WrongItem]())
        records = try c.strict("records", [ExamRecord]())
        settings = try c.strict("settings", Settings())
        attempts = try c.strict("attempts", [String: Attempt]())
        study = try c.strict("study", StudyData())
        assets = try c.strict("assets", AssetIndex())
        knowledge = try c.strict("knowledge", KnowledgeData())
        aiAnalyses = try c.strict("aiAnalyses", [WrongAnswerAnalysis]())
        examPlans = try c.strict("examPlans", ExamPlanData())
        notifications = try c.strict("notifications", NotificationPrefs.defaults())
        questionMerges = try c.strict("questionMerges", [String: QuestionMerge]())
        importTemplates = try c.strict("importTemplates", [String: [String: String]]())
        assetBlobs = try c.strict("assetBlobs", [String: String]())
        // chats：兼容旧格式 [String: [AIChatMessage]]
        if let sessions = try? c.decode([String: ChatSession].self, forKey: .chats) {
            chats = sessions
        } else if let old = try? c.decode([String: [AIChatMessage]].self, forKey: .chats) {
            var migrated: [String: ChatSession] = [:]
            let now = Clock.iso()
            for (k, v) in old {
                let title = k.contains("·") ? String(k.split(separator: "·", maxSplits: 1).last ?? "") : k
                migrated[k] = ChatSession(id: k, kind: "question", title: title, question: nil,
                                          turns: v, createdAt: now, updatedAt: now)
            }
            chats = migrated
        } else {
            chats = [:]
        }
    }
}

/// 本机数据目录与文件位置。
enum DataFile {
    /// Documents/tiku：可在「文件」App → 我的 iPhone → 智阅题库 → tiku 里直接取。
    static var directory: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let d = base.appendingPathComponent("tiku", isDirectory: true)
        if !fm.fileExists(atPath: d.path) {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return d
    }

    static var dataURL: URL { directory.appendingPathComponent("data.json") }

    /// 首次启动写入示例题库后留下的标记。
    static var seededFlagURL: URL { directory.appendingPathComponent(".seeded") }

    /// data.json 解析失败时把原文件改名留档，绝不当空库覆盖。
    /// 返回新文件名；改名失败时 name 为 nil、error 带原因。
    @discardableResult
    static func archiveBroken() -> (name: String?, error: String?) {
        let stamp = Clock.string()
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: " ", with: "_")
        let dst = directory.appendingPathComponent("data.broken-" + stamp + ".json")
        do {
            try FileManager.default.moveItem(at: dataURL, to: dst)
            return (dst.lastPathComponent, nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }
}
