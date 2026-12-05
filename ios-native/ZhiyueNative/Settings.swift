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
    var davPass = ""
    var davRoot = "zhiyue-tiku"
    var davProxy = ""
    var lastUpload = ""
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
    var practice = PracticeCfg()
    var exam = ExamCfg()
    var grading = GradingCfg()
    var wrong = WrongCfg()
    var sync = SyncCfg()
    var ai = AICfg()

    init() {}

    enum CodingKeys: String, CodingKey {
        case theme, fontSize, reduceMotion, practice, exam, grading, wrong, sync, ai
    }

    /// 宽容解码：旧版 data.json、网页版导出的备份都可能缺键，不能让整份数据回落成空。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let t = c.dv("theme", "light")
        theme = (t == "dark" || t == "auto" || t == "light") ? t : "light"
        fontSize = min(24, max(12, c.dvNum("fontSize", 16)))
        reduceMotion = c.dv("reduceMotion", false)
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
