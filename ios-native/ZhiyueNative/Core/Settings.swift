import Foundation

/// 练习模式配置。
struct PracticeCfg: Codable, Equatable, Sendable {
    var instantFeedback = true
    var showExplanation = true
    var autoCollectWrong = true
    var shuffleQuestions = false
    var shuffleOptions = false
    var allowRetry = true
    var showNav = true
}

/// 考试模式配置。
struct ExamCfg: Codable, Equatable, Sendable {
    var duration = 60
    var shuffleQuestions = true
    var shuffleOptions = true
    var showNav = true
    var confirmSubmit = true
    var autoSubmitOnTimeout = true
    var warnMinutes = 5
}

/// 判分配置。字段名与网页版同名同义，两端备份可以直传。
struct GradingCfg: Codable, Equatable, Sendable {
    var fillIgnoreCase = true
    var fillIgnoreSpace = true
    var fillFullWidth = true
    var fillPartialScore = true
    var fillLoose = false
    var multiPartialScore = false
    var judgeAcceptAB = true
    /// auto = 按关键词自动给分；manual = 全部待人工批阅。
    var shortMode = "auto"
    /// ratio = 按命中比例给分；threshold = 命中率过线给满分，否则 0。
    var shortGiveMode = "ratio"
    var shortPassRatio = 60.0
    /// auto / pipe / sentence
    var keywordSplit = "auto"

    // AI 复核
    var aiFill = false
    var aiShort = false
    /// rescue = 只复核本地判错的题；always = 全部交 AI。
    var aiReviewMode = "rescue"

    init() {}

    enum CodingKeys: String, CodingKey {
        case fillIgnoreCase, fillIgnoreSpace, fillFullWidth, fillPartialScore, fillLoose
        case multiPartialScore, judgeAcceptAB, shortMode, shortGiveMode, shortPassRatio
        case keywordSplit, aiFill, aiShort, aiReviewMode
    }

    /// 老备份没有 ai* 三键：逐个宽容取值，别让整份判分配置回落。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fillIgnoreCase = c.lenient("fillIgnoreCase", true)
        fillIgnoreSpace = c.lenient("fillIgnoreSpace", true)
        fillFullWidth = c.lenient("fillFullWidth", true)
        fillPartialScore = c.lenient("fillPartialScore", true)
        fillLoose = c.lenient("fillLoose", false)
        multiPartialScore = c.lenient("multiPartialScore", false)
        judgeAcceptAB = c.lenient("judgeAcceptAB", true)
        shortMode = c.lenient("shortMode", "auto")
        shortGiveMode = c.lenient("shortGiveMode", "ratio")
        shortPassRatio = c.lenientNumber("shortPassRatio", 60)
        keywordSplit = c.lenient("keywordSplit", "auto")
        aiFill = c.lenient("aiFill", false)
        aiShort = c.lenient("aiShort", false)
        aiReviewMode = c.lenient("aiReviewMode", "rescue")
    }
}

/// 错题集配置。
struct WrongCfg: Codable, Equatable, Sendable {
    var autoCollect = true
    var maxItems = 1000
    var dedupe = true
}

/// 同步配置。密码只存系统钥匙串：这里保留 davPass 仅为兼容旧数据解码，落盘永远写空。
struct SyncCfg: Codable, Equatable, Sendable {
    var enabled = false
    /// local / webdav
    var provider = "local"
    var root = "智阅题库"
    var auto = false
    var davBase = ""
    var davUser = ""
    var davPass = ""
    var davRoot = "zhiyue-tiku"
    var davProxy = ""
    var lastUpload = ""

    init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, provider, root, auto, davBase, davUser, davPass, davRoot, davProxy, lastUpload
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.lenient("enabled", false)
        provider = c.lenient("provider", "local")
        root = c.lenient("root", "智阅题库")
        auto = c.lenient("auto", false)
        davBase = c.lenient("davBase", "")
        davUser = c.lenient("davUser", "")
        davPass = c.lenient("davPass", "")
        davRoot = c.lenient("davRoot", "zhiyue-tiku")
        davProxy = c.lenient("davProxy", "")
        lastUpload = c.lenient("lastUpload", "")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(provider, forKey: .provider)
        try c.encode(root, forKey: .root)
        try c.encode(auto, forKey: .auto)
        try c.encode(davBase, forKey: .davBase)
        try c.encode(davUser, forKey: .davUser)
        try c.encode("", forKey: .davPass)   // 密码只存钥匙串，不落盘不外传
        try c.encode(davRoot, forKey: .davRoot)
        try c.encode(davProxy, forKey: .davProxy)
        try c.encode(lastUpload, forKey: .lastUpload)
    }
}

/// AI 辅导配置。
struct AICfg: Codable, Equatable, Sendable {
    static let defaultSystem = "你是一位耐心严谨的老师。请围绕用户给出的题目讲解：先点明考点，再逐步推理，最后总结易错点。用简洁的中文回答用户的追问。"

    /// openai / deepseek / qwen
    var format = "openai"
    var base = ""
    var model = ""
    var temperature = 0.3
    var system = AICfg.defaultSystem
    /// 是否同意把历史作答摘要发给 AI（错题分析）
    var shareHistory = false

    init() {}

    enum CodingKeys: String, CodingKey {
        case format, base, model, temperature, system, shareHistory
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let f = c.lenient("format", "openai")
        format = f.isEmpty ? "openai" : f
        base = c.lenient("base", "")
        model = c.lenient("model", "")
        temperature = min(2, max(0, c.lenientNumber("temperature", 0.3)))
        let s = c.lenient("system", "")
        system = s.isEmpty ? AICfg.defaultSystem : s
        shareHistory = c.lenient("shareHistory", false)
    }
}

struct Settings: Codable, Equatable, Sendable {
    /// 主题 id（12 套之一）或 auto。
    var theme = "light"
    var fontSize = 16.0
    var reduceMotion = false
    /// 流动背景：给液态玻璃提供可弯折的内容，可在设置里关掉。
    var flowBackground = true
    /// 性能模式：背景静态化，列表卡片 / 标签 / 选项改用轻量底色，减少玻璃折射与动画开销。
    var performanceMode = false
    /// 搜索页保存最近搜索词（可关闭）。
    var studySearchHistory = true
    /// 手写板：仅用 Apple Pencil 书写，手指用来滑动平移画布；关掉时手指也能写。
    var handPenOnly = false
    var practice = PracticeCfg()
    var exam = ExamCfg()
    var grading = GradingCfg()
    var wrong = WrongCfg()
    var sync = SyncCfg()
    var ai = AICfg()
    var backup = BackupCfg()

    init() {}

    enum CodingKeys: String, CodingKey {
        case theme, fontSize, reduceMotion, flowBackground, performanceMode, studySearchHistory, handPenOnly
        case practice, exam, grading, wrong, sync, ai, backup
    }

    /// 宽容解码：旧版 data.json、网页版导出的备份都可能缺键，不能让整份数据回落成空。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let t = c.lenient("theme", "light")
        theme = (t == "auto" || Themes.ids.contains(t)) ? t : "light"
        fontSize = min(24, max(12, c.lenientNumber("fontSize", 16)))
        reduceMotion = c.lenient("reduceMotion", false)
        flowBackground = c.lenient("flowBackground", true)
        performanceMode = c.lenient("performanceMode", false)
        studySearchHistory = c.lenient("studySearchHistory", true)
        handPenOnly = c.lenient("handPenOnly", false)
        practice = c.lenient("practice", PracticeCfg())
        exam = c.lenient("exam", ExamCfg())
        grading = c.lenient("grading", GradingCfg())
        wrong = c.lenient("wrong", WrongCfg())
        sync = c.lenient("sync", SyncCfg())
        ai = c.lenient("ai", AICfg())
        backup = c.lenient("backup", BackupCfg())
    }

    static func load(_ data: Data?) -> Settings {
        guard let data = data else { return Settings() }
        return (try? JSONDecoder().decode(Settings.self, from: data)) ?? Settings()
    }
}
