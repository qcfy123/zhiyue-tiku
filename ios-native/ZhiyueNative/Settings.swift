import Foundation

struct PracticeCfg: Codable {
    var instantFeedback = true
    var showExplanation = true
    var autoCollectWrong = true
    var shuffleQuestions = false
    var shuffleOptions = false
    var allowRetry = true
    var showNav = true
}

struct ExamCfg: Codable {
    var duration = 60
    var shuffleQuestions = true
    var shuffleOptions = true
    var showNav = true
    var confirmSubmit = true
    var autoSubmitOnTimeout = true
    var warnMinutes = 5
}

struct GradingCfg: Codable {
    var fillIgnoreCase = true
    var fillIgnoreSpace = true
    var fillFullWidth = true
    var fillPartialScore = true
    var fillLoose = false
    var multiPartialScore = false
    var judgeAcceptAB = true
    var shortMode = "auto"
    var shortGiveMode = "ratio"
    var shortPassRatio = 60.0
    var keywordSplit = "auto"

    // AI 复核（与网页版同名同义）
    var aiFill = false
    var aiShort = false
    var aiReviewMode = "rescue"   // rescue 只复核判错的题 / always 全部交 AI

    init() {}

    enum CodingKeys: String, CodingKey {
        case fillIgnoreCase, fillIgnoreSpace, fillFullWidth, fillPartialScore, fillLoose
        case multiPartialScore, judgeAcceptAB, shortMode, shortGiveMode, shortPassRatio
        case keywordSplit, aiFill, aiShort, aiReviewMode
    }

    /// 老备份没有 ai* 三键，逐个宽容取值，别让整份判分配置回落。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fillIgnoreCase = c.dv("fillIgnoreCase", true)
        fillIgnoreSpace = c.dv("fillIgnoreSpace", true)
        fillFullWidth = c.dv("fillFullWidth", true)
        fillPartialScore = c.dv("fillPartialScore", true)
        fillLoose = c.dv("fillLoose", false)
        multiPartialScore = c.dv("multiPartialScore", false)
        judgeAcceptAB = c.dv("judgeAcceptAB", true)
        shortMode = c.dv("shortMode", "auto")
        shortGiveMode = c.dv("shortGiveMode", "ratio")
        shortPassRatio = c.dvNum("shortPassRatio", 60)
        keywordSplit = c.dv("keywordSplit", "auto")
        aiFill = c.dv("aiFill", false)
        aiShort = c.dv("aiShort", false)
        aiReviewMode = c.dv("aiReviewMode", "rescue")
    }
}

struct WrongCfg: Codable {
    var autoCollect = true
    var maxItems = 1000
    var dedupe = true
}

struct SyncCfg: Codable {
    var enabled = false
    var provider = "local"
    var root = "智阅题库"
    var auto = false
    var davBase = ""
    var davUser = ""
    /// 仅为兼容旧数据解码；密码实际存系统钥匙串，落盘（data.json / 导出备份）永远写空。
    var davPass = ""
    var davRoot = "zhiyue-tiku"
    var davProxy = ""
    var lastUpload = ""

    init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, provider, root, auto, davBase, davUser, davPass, davRoot, davProxy, lastUpload
    }

    /// 宽容解码：旧备份缺键不能让整份同步配置回落。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.dv("enabled", false)
        provider = c.dv("provider", "local")
        root = c.dv("root", "智阅题库")
        auto = c.dv("auto", false)
        davBase = c.dv("davBase", "")
        davUser = c.dv("davUser", "")
        davPass = c.dv("davPass", "")
        davRoot = c.dv("davRoot", "zhiyue-tiku")
        davProxy = c.dv("davProxy", "")
        lastUpload = c.dv("lastUpload", "")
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

// MARK: - AI 辅导

struct AICfg: Codable {
    static let defaultSystem = "你是一位耐心严谨的老师。请围绕用户给出的题目讲解：先点明考点，再逐步推理，最后总结易错点。用简洁的中文回答用户的追问。"

    var format = "openai"
    var base = ""
    var model = ""
    var temperature = 0.3
    var system = AICfg.defaultSystem

    init() {}

    enum CodingKeys: String, CodingKey {
        case format, base, model, temperature, system
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let f = c.dv("format", "openai")
        format = f.isEmpty ? "openai" : f
        base = c.dv("base", "")
        model = c.dv("model", "")
        temperature = min(2, max(0, c.dvNum("temperature", 0.3)))
        let s = c.dv("system", "")
        system = s.isEmpty ? AICfg.defaultSystem : s
    }
}

struct Settings: Codable {
    var theme = "light"
    var fontSize = 16.0
    var reduceMotion = false
    /// 流动背景：给液态玻璃提供可弯折的内容，可在设置里关掉。
    var flowBackground = true
    var practice = PracticeCfg()
    var exam = ExamCfg()
    var grading = GradingCfg()
    var wrong = WrongCfg()
    var sync = SyncCfg()
    var ai = AICfg()

    init() {}

    enum CodingKeys: String, CodingKey {
        case theme, fontSize, reduceMotion, flowBackground, practice, exam, grading, wrong, sync, ai
    }

    /// 宽容解码：旧版 data.json、网页版导出的备份都可能缺键，不能让整份数据回落成空。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let t = c.dv("theme", "light")
        theme = (t == "auto" || Themes.ids.contains(t)) ? t : "light"
        fontSize = min(24, max(12, c.dvNum("fontSize", 16)))
        reduceMotion = c.dv("reduceMotion", false)
        flowBackground = c.dv("flowBackground", true)
        practice = c.dv("practice", PracticeCfg())
        exam = c.dv("exam", ExamCfg())
        grading = c.dv("grading", GradingCfg())
        wrong = c.dv("wrong", WrongCfg())
        sync = c.dv("sync", SyncCfg())
        ai = c.dv("ai", AICfg())
    }

    static func load(_ data: Data?) -> Settings {
        guard let data = data else { return Settings() }
        return (try? JSONDecoder().decode(Settings.self, from: data)) ?? Settings()
    }
}
