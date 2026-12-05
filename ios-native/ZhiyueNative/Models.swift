import Foundation

// MARK: - 题型

enum QType: String, Codable, CaseIterable, Identifiable {
    case single
    case multi
    case judge
    case fill
    case shortAnswer = "short_answer"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .single: return "单选题"
        case .multi: return "多选题"
        case .judge: return "判断题"
        case .fill: return "填空题"
        case .shortAnswer: return "简答题"
        }
    }

    var short: String {
        switch self {
        case .single: return "单选"
        case .multi: return "多选"
        case .judge: return "判断"
        case .fill: return "填空"
        case .shortAnswer: return "简答"
        }
    }

    static func parse(_ raw: String?) -> QType {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch s {
        case "single", "单选", "单选题", "radio": return .single
        case "multi", "multiple", "多选", "多选题", "checkbox": return .multi
        case "judge", "true_false", "truefalse", "判断", "判断题", "bool": return .judge
        case "fill", "fill_blank", "填空", "填空题", "blank": return .fill
        case "short_answer", "shortanswer", "简答", "简答题", "essay", "qa": return .shortAnswer
        default: return .single
        }
    }
}

// MARK: - 宽容解码

extension KeyedDecodingContainer {
    private func key(named name: String) -> Key? {
        allKeys.first { $0.stringValue == name }
    }

    func dv<T: Decodable>(_ name: String, _ fallback: T) -> T {
        guard let k = key(named: name),
              let v = try? decodeIfPresent(T.self, forKey: k) else { return fallback }
        return v ?? fallback
    }

    func dvNum(_ name: String, _ fallback: Double) -> Double {
        guard let k = key(named: name) else { return fallback }
        if let v = try? decodeIfPresent(Double.self, forKey: k), let n = v { return n }
        if let v = try? decodeIfPresent(Int.self, forKey: k), let n = v { return Double(n) }
        if let v = try? decodeIfPresent(String.self, forKey: k), let s = v,
           let n = Double(s.trimmingCharacters(in: .whitespaces)) { return n }
        return fallback
    }

    func dvInt(_ name: String, _ fallback: Int) -> Int {
        Int(dvNum(name, Double(fallback)))
    }

    func dvAnswer(_ name: String) -> String {
        guard let k = key(named: name) else { return "" }
        if let v = try? decodeIfPresent(String.self, forKey: k), let s = v { return s }
        if let v = try? decodeIfPresent(Bool.self, forKey: k), let b = v { return b ? "true" : "false" }
        if let v = try? decodeIfPresent(Int.self, forKey: k), let n = v { return String(n) }
        if let v = try? decodeIfPresent([String].self, forKey: k), let a = v { return a.joined(separator: "|") }
        return ""
    }
}

// MARK: - 题目

struct Question: Codable, Identifiable, Hashable {
    var id: String
    var type: QType
    var question: String
    var options: [String]
    var answer: String
    var score: Double
    var explanation: String
    var tags: [String]

    init(id: String = UUID().uuidString,
         type: QType = .single,
         question: String = "",
         options: [String] = [],
         answer: String = "",
         score: Double = 5,
         explanation: String = "",
         tags: [String] = []) {
        self.id = id
        self.type = type
        self.question = question
        self.options = options
        self.answer = answer
        self.score = score
        self.explanation = explanation
        self.tags = tags
    }

    enum CodingKeys: String, CodingKey {
        case id, type, question, options, choices, answer, score, explanation, analysis, tags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = c.dv("id", "")
        id = rawId.isEmpty ? UUID().uuidString : rawId
        type = QType.parse(c.dv("type", ""))
        question = c.dv("question", "")
        var opts = c.dv("options", [String]())
        if opts.isEmpty { opts = c.dv("choices", [String]()) }
        options = opts
        answer = c.dvAnswer("answer")
        score = c.dvNum("score", 5)
        let exp = c.dv("explanation", "")
        explanation = exp.isEmpty ? c.dv("analysis", "") : exp
        tags = c.dv("tags", [String]())
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(type.rawValue, forKey: .type)
        try c.encode(question, forKey: .question)
        try c.encode(options, forKey: .options)
        try c.encode(answer, forKey: .answer)
        try c.encode(score, forKey: .score)
        try c.encode(explanation, forKey: .explanation)
        try c.encode(tags, forKey: .tags)
    }
}

// MARK: - 试卷

struct Paper: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var duration: Int
    var summary: String
    var createdAt: String
    var questions: [Question]

    init(id: String = UUID().uuidString,
         title: String = "未命名试卷",
         duration: Int = 30,
         summary: String = "",
         createdAt: String = Clock.iso(),
         questions: [Question] = []) {
        self.id = id
        self.title = title
        self.duration = duration
        self.summary = summary
        self.createdAt = createdAt
        self.questions = questions
    }

    enum CodingKeys: String, CodingKey {
        case id, title, duration, questions, createdAt
        case summary = "description"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = c.dv("id", "")
        id = rawId.isEmpty ? UUID().uuidString : rawId
        let t = c.dv("title", "")
        title = t.isEmpty ? "未命名试卷" : t
        duration = max(1, c.dvInt("duration", 30))
        summary = c.dv("summary", "")
        createdAt = c.dv("createdAt", Clock.iso())
        questions = c.dv("questions", [Question]())
    }

    var totalScore: Double {
        questions.reduce(0) { $0 + ($1.score > 0 ? $1.score : 5) }
    }
}

// MARK: - 错题

struct WrongItem: Codable, Identifiable, Hashable {
    var id: String
    var key: String
    var paperId: String
    var paperTitle: String
    var question: Question
    var userAnswer: String
    var got: Double
    var full: Double
    var wrongCount: Int
    var firstAt: String
    var lastAt: String
    var mastered: Bool
    var source: String

    init(id: String = UUID().uuidString,
         key: String,
         paperId: String = "",
         paperTitle: String = "",
         question: Question,
         userAnswer: String = "",
         got: Double = 0,
         full: Double = 0,
         wrongCount: Int = 1,
         firstAt: String = Clock.iso(),
         lastAt: String = Clock.iso(),
         mastered: Bool = false,
         source: String = "auto") {
        self.id = id
        self.key = key
        self.paperId = paperId
        self.paperTitle = paperTitle
        self.question = question
        self.userAnswer = userAnswer
        self.got = got
        self.full = full
        self.wrongCount = wrongCount
        self.firstAt = firstAt
        self.lastAt = lastAt
        self.mastered = mastered
        self.source = source
    }

    enum CodingKeys: String, CodingKey {
        case id, key, paperId, paperTitle, question, userAnswer, answer, got, full
        case wrongCount, firstAt, lastAt, mastered, source
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let q = c.dv("question", Question())
        question = q
        let rawId = c.dv("id", "")
        id = rawId.isEmpty ? UUID().uuidString : rawId
        let k = c.dv("key", "")
        key = k.isEmpty ? (id + "|" + q.question) : k
        paperId = c.dv("paperId", "")
        paperTitle = c.dv("paperTitle", "")
        userAnswer = c.dvAnswer("userAnswer")
        got = c.dvNum("got", 0)
        full = c.dvNum("full", q.score)
        wrongCount = max(1, c.dvInt("wrongCount", 1))
        firstAt = c.dv("firstAt", Clock.iso())
        lastAt = c.dv("lastAt", Clock.iso())
        mastered = c.dv("mastered", false)
        source = c.dv("source", "auto")
    }
}

// MARK: - 记录

struct RecordItem: Codable, Identifiable {
    var id: String
    var question: String
    var type: QType
    var userAnswer: String
    var answerDisplay: String
    var got: Double
    var full: Double
    var correct: Bool?
    var note: String
}

struct ExamRecord: Codable, Identifiable {
    var id: String
    var paperId: String
    var paperTitle: String
    var mode: String
    var startAt: String
    var endAt: String
    var usedSec: Int
    var fullScore: Double
    var gotScore: Double
    var autoFull: Double
    var autoGot: Double
    var pending: Int
    var correctCount: Int
    var wrongCount: Int
    var items: [RecordItem]

    var accuracy: Double {
        guard !items.isEmpty else { return 0 }
        return Double(correctCount) / Double(items.count)
    }
}

// MARK: - 时间

enum Clock {
    static func iso() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: Date())
    }

    static func date(_ iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: iso) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: iso) { return d }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df.date(from: iso)
    }

    static func short(_ iso: String) -> String {
        guard let d = date(iso) else { return iso }
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        return df.string(from: d)
    }

    static func day(_ iso: String) -> String {
        guard let d = date(iso) else { return iso }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: d)
    }

    static func mmss(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
