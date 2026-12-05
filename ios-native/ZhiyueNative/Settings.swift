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

struct Settings: Codable {
    var theme = "light"
    var fontSize = 16.0
    var reduceMotion = false
    var practice = PracticeCfg()
    var exam = ExamCfg()
    var grading = GradingCfg()
    var wrong = WrongCfg()
    var sync = SyncCfg()

    static func load(_ data: Data?) -> Settings {
        guard let data = data else { return Settings() }
        return (try? JSONDecoder().decode(Settings.self, from: data)) ?? Settings()
    }
}
