import Foundation

// MARK: - 题型

enum QType: String, Codable, CaseIterable, Identifiable {
    case single
    case multi
    case judge
    case fill
    case shortAnswer = "short_answer"
    case programming

    var id: String { rawValue }

    var label: String {
        switch self {
        case .single: return "单选题"
        case .multi: return "多选题"
        case .judge: return "判断题"
        case .fill: return "填空题"
        case .shortAnswer: return "简答题"
        case .programming: return "编程题"
        }
    }

    var short: String {
        switch self {
        case .single: return "单选"
        case .multi: return "多选"
        case .judge: return "判断"
        case .fill: return "填空"
        case .shortAnswer: return "简答"
        case .programming: return "编程"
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
        case "programming", "program", "code", "coding", "c", "c语言", "编程", "编程题", "程序设计": return .programming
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
        guard let k = key(named: name) else { return fallback }
        guard let v: T = try? decode(T.self, forKey: k) else { return fallback }
        return v
    }

    func dvNum(_ name: String, _ fallback: Double) -> Double {
        guard let k = key(named: name) else { return fallback }
        if let v: Double = try? decode(Double.self, forKey: k) { return v }
        if let v: Int = try? decode(Int.self, forKey: k) { return Double(v) }
        if let v: String = try? decode(String.self, forKey: k),
           let n = Double(v.trimmingCharacters(in: .whitespaces)) { return n }
        return fallback
    }

    func dvInt(_ name: String, _ fallback: Int) -> Int {
        Int(dvNum(name, Double(fallback)))
    }

    func dvAnswer(_ name: String) -> String {
        guard let k = key(named: name) else { return "" }
        if let v: String = try? decode(String.self, forKey: k) { return v }
        if let v: Bool = try? decode(Bool.self, forKey: k) { return v ? "true" : "false" }
        if let v: Int = try? decode(Int.self, forKey: k) { return String(v) }
        if let v: [String] = try? decode([String].self, forKey: k) { return v.joined(separator: "|") }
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
        if opts.isEmpty, let s = try? c.decode(String.self, forKey: .options) {
            opts = Question.splitOptionText(s)
        }
        if opts.isEmpty, let map = try? c.decode([String: String].self, forKey: .options) {
            opts = map.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map { $0.value }
        }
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

    /// 选项容错：规范允许 `"A.甲;B.乙"` 字符串与 `{"A":"甲"}` 对象。
    static func splitOptionText(_ raw: String) -> [String] {
        let seps = Set<Character>(";；\n|｜")
        let parts: [String] = raw.contains(where: { seps.contains($0) })
            ? raw.split(whereSeparator: { seps.contains($0) }).map { String($0) }
            : [raw]
        return parts.map { part -> String in
            let t = part.trimmingCharacters(in: .whitespaces)
            let chars = Array(t)
            if chars.count >= 2, chars[0].isLetter, chars[0].isASCII, ".、．)）:：".contains(chars[1]) {
                return String(chars.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            return t
        }.filter { !$0.isEmpty }
    }
}

// MARK: - 试卷

struct Paper: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var subject: String
    var duration: Int
    var summary: String
    var createdAt: String
    var questions: [Question]

    init(id: String = UUID().uuidString,
         title: String = "未命名试卷",
         subject: String = "",
         duration: Int = 30,
         summary: String = "",
         createdAt: String = Clock.iso(),
         questions: [Question] = []) {
        self.id = id
        self.title = title
        self.subject = subject
        self.duration = duration
        self.summary = summary
        self.createdAt = createdAt
        self.questions = questions
    }

    enum CodingKeys: String, CodingKey {
        case id, title, duration, questions, createdAt
        case subject, subjectCN = "科目"
        case summary = "description"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = c.dv("id", "")
        id = rawId.isEmpty ? UUID().uuidString : rawId
        let t = c.dv("title", "")
        title = t.isEmpty ? "未命名试卷" : t
        duration = max(1, c.dvInt("duration", 30))
        let s = c.dv("summary", "")
        summary = s.isEmpty ? c.dv("description", "") : s
        createdAt = c.dv("createdAt", Clock.iso())
        questions = c.dv("questions", [Question]())
        var subj = c.dv("subject", "")
        if subj.isEmpty { subj = c.dv("科目", "") }
        subject = subj
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(subject, forKey: .subject)
        try c.encode(duration, forKey: .duration)
        try c.encode(summary, forKey: .summary)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(questions, forKey: .questions)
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
    var subject: String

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
         source: String = "auto",
         subject: String = "") {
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
        self.subject = subject
    }

    enum CodingKeys: String, CodingKey {
        case id, key, paperId, paperTitle, question, userAnswer, got, full
        case wrongCount, firstAt, lastAt, mastered, source, subject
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
        subject = c.dv("subject", "")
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
    /// 交卷时的选项 / 答案 / 解析快照：选项乱序卷也能正确对照，AI 讲解不会指错选项。
    var options: [String] = []
    var answer: String = ""
    var explanation: String = ""
}

extension RecordItem {
    enum CodingKeys: String, CodingKey {
        case id, question, type, userAnswer, answerDisplay, got, full, correct, note
        case options, answer, explanation
    }

    /// 旧记录的 items 没有快照字段，全部按缺省值容错，不影响老备份读取。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.dv("id", UUID().uuidString)
        question = c.dv("question", "")
        type = QType.parse(c.dv("type", ""))
        userAnswer = c.dvAnswer("userAnswer")
        answerDisplay = c.dv("answerDisplay", "")
        got = c.dvNum("got", 0)
        full = c.dvNum("full", 0)
        let noBool: Bool? = nil
        correct = c.dv("correct", noBool)
        note = c.dv("note", "")
        options = c.dv("options", [String]())
        answer = c.dv("answer", "")
        explanation = c.dv("explanation", "")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(question, forKey: .question)
        try c.encode(type.rawValue, forKey: .type)
        try c.encode(userAnswer, forKey: .userAnswer)
        try c.encode(answerDisplay, forKey: .answerDisplay)
        try c.encode(got, forKey: .got)
        try c.encode(full, forKey: .full)
        try c.encodeIfPresent(correct, forKey: .correct)
        try c.encode(note, forKey: .note)
        try c.encode(options, forKey: .options)
        try c.encode(answer, forKey: .answer)
        try c.encode(explanation, forKey: .explanation)
    }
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
    var subject: String

    init(id: String, paperId: String, paperTitle: String, mode: String,
         startAt: String, endAt: String, usedSec: Int,
         fullScore: Double, gotScore: Double, autoFull: Double, autoGot: Double,
         pending: Int, correctCount: Int, wrongCount: Int, items: [RecordItem],
         subject: String = "") {
        self.id = id
        self.paperId = paperId
        self.paperTitle = paperTitle
        self.mode = mode
        self.startAt = startAt
        self.endAt = endAt
        self.usedSec = usedSec
        self.fullScore = fullScore
        self.gotScore = gotScore
        self.autoFull = autoFull
        self.autoGot = autoGot
        self.pending = pending
        self.correctCount = correctCount
        self.wrongCount = wrongCount
        self.items = items
        self.subject = subject
    }

    enum CodingKeys: String, CodingKey {
        case id, paperId, paperTitle, mode, startAt, endAt, usedSec
        case fullScore, gotScore, autoFull, autoGot, pending
        case correctCount, wrongCount, items, subject
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.dv("id", UUID().uuidString)
        paperId = c.dv("paperId", "")
        paperTitle = c.dv("paperTitle", "")
        mode = c.dv("mode", "practice")
        startAt = c.dv("startAt", "")
        endAt = c.dv("endAt", "")
        usedSec = c.dvInt("usedSec", 0)
        fullScore = c.dvNum("fullScore", 0)
        gotScore = c.dvNum("gotScore", 0)
        autoFull = c.dvNum("autoFull", 0)
        autoGot = c.dvNum("autoGot", 0)
        pending = c.dvInt("pending", 0)
        correctCount = c.dvInt("correctCount", 0)
        wrongCount = c.dvInt("wrongCount", 0)
        items = c.dv("items", [RecordItem]())
        subject = c.dv("subject", "")
    }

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

    /// 本地时区「yyyy-MM-dd HH:mm:ss」：记录落库即所见，不再差 8 小时。
    static func string(from date: Date = Date()) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df.string(from: date)
    }

    /// 展示任意存量时间串（旧 ISO/UTC 或新本地格式）为本地时区文本。
    static func display(_ stored: String) -> String {
        if !stored.contains("T"), stored.count >= 16 { return stored }
        guard let d = date(stored) else { return stored }
        return string(from: d)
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


// MARK: - 作答进度（保存后继续作答）

struct Attempt: Codable, Identifiable {
    var id: String                    // paperId|mode
    var paperId: String
    var paperTitle: String
    var mode: String                  // practice / exam
    var index: Int
    var answers: [String: String]
    var flagged: Set<String>
    var revealed: Set<String>
    var elapsed: Int
    var total: Int
    var startAt: Date
    var aiOverrides: [String: GradeResult]
    var order: [String]               // 题目顺序（乱序卷按保存时的顺序恢复）
    var draft: Data?                  // 手写-草稿（PKDrawing 数据）
    var answerSheet: Data?            // 手写-答题
    var savedAt: Date

    init(id: String, paperId: String, paperTitle: String, mode: String,
         index: Int = 0, answers: [String: String] = [:], flagged: Set<String> = [],
         revealed: Set<String> = [], elapsed: Int = 0, total: Int = 0,
         startAt: Date = Date(), aiOverrides: [String: GradeResult] = [:],
         order: [String] = [], draft: Data? = nil, answerSheet: Data? = nil,
         savedAt: Date = Date()) {
        self.id = id
        self.paperId = paperId
        self.paperTitle = paperTitle
        self.mode = mode
        self.index = index
        self.answers = answers
        self.flagged = flagged
        self.revealed = revealed
        self.elapsed = elapsed
        self.total = total
        self.startAt = startAt
        self.aiOverrides = aiOverrides
        self.order = order
        self.draft = draft
        self.answerSheet = answerSheet
        self.savedAt = savedAt
    }
}

// MARK: - AI 会话（题目讲解 + 自由会话，共用存储）

struct ChatSession: Codable, Identifiable {
    var id: String            // 题目会话 = aiChatKey(q)；自由会话 = free|UUID
    var kind: String          // question / free
    var title: String         // 题干前缀或会话标题
    var question: Question?   // 题目会话快照
    var turns: [AIChatMessage]
    var createdAt: String
    var updatedAt: String

    init(id: String, kind: String = "question", title: String = "", question: Question? = nil,
         turns: [AIChatMessage] = [], createdAt: String = Clock.iso(), updatedAt: String = Clock.iso()) {
        self.id = id
        self.kind = kind
        self.title = title
        self.question = question
        self.turns = turns
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, question, turns, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.dv("id", UUID().uuidString)
        kind = c.dv("kind", "question")
        title = c.dv("title", "")
        question = (try? c.decodeIfPresent(Question.self, forKey: .question)) ?? nil
        turns = c.dv("turns", [AIChatMessage]())
        createdAt = c.dv("createdAt", Clock.iso())
        updatedAt = c.dv("updatedAt", createdAt)
    }
}

