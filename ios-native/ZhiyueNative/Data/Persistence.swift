import Foundation

/// data.json 的完整内容。
///
/// 字段名与含义是数据契约：网页版与旧版原生都按这套结构读写，备份在两端之间可以直传。
struct DataPayload: Codable, Sendable {
    var version = 3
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

    init() {}

    init(papers: [Paper], wrong: [WrongItem], records: [ExamRecord], settings: Settings,
         chats: [String: ChatSession] = [:], attempts: [String: Attempt] = [:],
         study: StudyData = StudyData()) {
        self.papers = papers
        self.wrong = wrong
        self.records = records
        self.settings = settings
        self.chats = chats
        self.attempts = attempts
        self.study = study
    }

    enum CodingKeys: String, CodingKey {
        case version, papers, wrong, records, settings, chats, attempts, study
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.lenient("version", 2)
        papers = c.lenient("papers", [Paper]())
        wrong = c.lenient("wrong", [WrongItem]())
        records = c.lenient("records", [ExamRecord]())
        settings = c.lenient("settings", Settings())
        attempts = c.lenient("attempts", [String: Attempt]())
        study = c.lenient("study", StudyData())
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
