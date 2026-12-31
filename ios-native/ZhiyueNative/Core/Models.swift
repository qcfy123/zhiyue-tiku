import Foundation

// MARK: - 题型

/// 六种题型。rawValue 与网页版 / 题库规范一致，备份在两端之间可以直传。
enum QType: String, Codable, CaseIterable, Identifiable, Sendable {
    case single
    case multi
    case judge
    case fill
    case shortAnswer = "short_answer"
    case programming

    var id: String { rawValue }

    /// 完整名称：题型标签、筛选菜单用。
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

    /// 两字简称：题号角标、气泡用。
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

    /// 题库里的题型写法五花八门（中英文、别名），统一归一到六个标准值。
    /// 空值按单选处理；无法识别的题型返回 nil，导入侧必须显式跳过并警告，
    /// 不能把未知题型静默当成单选判分。
    static func parse(_ raw: String?) -> QType? {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch s {
        case "":
            return .single
        case "single", "单选", "单选题", "radio":
            return .single
        case "multi", "multiple", "多选", "多选题", "checkbox":
            return .multi
        case "judge", "true_false", "truefalse", "判断", "判断题", "bool":
            return .judge
        case "fill", "fill_blank", "填空", "填空题", "blank":
            return .fill
        case "short_answer", "shortanswer", "简答", "简答题", "essay", "qa":
            return .shortAnswer
        case "programming", "program", "code", "coding", "c", "c语言", "编程", "编程题", "程序设计":
            return .programming
        default:
            return nil
        }
    }
}

// MARK: - 题目

struct Question: Codable, Identifiable, Hashable, Sendable {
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

    fileprivate enum CodingKeys: String, CodingKey {
        case id, type, question, answer, score, tags
        case options, choices
        case explanation, analysis
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = c.lenient("id", "")
        id = rawId.isEmpty ? UUID().uuidString : rawId
        let rawType = c.lenient("type", "")
        guard let t = QType.parse(rawType) else {
            throw DecodingError.dataCorruptedError(forKey: .type, in: c,
                                                   debugDescription: "无法识别的题型：" + rawType)
        }
        type = t
        question = c.lenient("question", "")

        // 选项三套写法都收：数组 / "A.甲;B.乙" 字符串 / {"A":"甲"} 对象。
        var opts = c.lenient("options", [String]())
        if opts.isEmpty { opts = c.lenient("choices", [String]()) }
        if opts.isEmpty, let text = try? c.decode(String.self, forKey: .options) {
            opts = Question.splitOptionText(text)
        }
        if opts.isEmpty, let map = try? c.decode([String: String].self, forKey: .options) {
            opts = map.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map { $0.value }
        }
        options = opts

        answer = c.lenientAnswer("answer")
        score = c.lenientNumber("score", 5)
        let exp = c.lenient("explanation", "")
        explanation = exp.isEmpty ? c.lenient("analysis", "") : exp
        tags = c.lenient("tags", [String]())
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

    /// 规范允许选项写成 `"A.甲;B.乙"`：拆成纯内容数组，顺手去掉字母前缀。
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

struct Paper: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var subject: String
    var duration: Int
    var summary: String
    var createdAt: String
    /// 最近一次内容修改时间：云同步按它决定要不要覆盖本机旧版本。
    var updatedAt: String
    var questions: [Question]
    /// 导入时被跳过的题（题型无法识别等）的题干摘要：仅供导入报告，不参与编解码。
    var skippedQuestions: [String] = []
    /// 解码失败题目的原始 JSON（F-003）：持久化保留在恢复区，导出/备份不丢原题内容。
    var quarantinedQuestions: [String] = []

    /// 试卷 ID 会拼进 WebDAV 云端路径（papers/<id>.json）：只允许 ASCII 字母数字与 -_，
    /// 拒绝 / \ . % 等一切路径特殊内容，杜绝 ../ 路径穿越。空串也视为非法。
    static func isValidID(_ s: String) -> Bool {
        guard !s.isEmpty, s.count <= 64 else { return false }
        return s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    init(id: String = UUID().uuidString,
         title: String = "未命名试卷",
         subject: String = "",
         duration: Int = 30,
         summary: String = "",
         createdAt: String = Clock.iso(),
         updatedAt: String = "",
         questions: [Question] = []) {
        self.id = id
        self.title = title
        self.subject = subject
        self.duration = duration
        self.summary = summary
        self.createdAt = createdAt
        self.updatedAt = updatedAt.isEmpty ? createdAt : updatedAt
        self.questions = questions
    }

    enum CodingKeys: String, CodingKey {
        case id, title, duration, questions, createdAt, updatedAt
        case subject
        case subjectCN = "科目"
        case summary = "description"
        case quarantinedQuestions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = c.lenient("id", "")
        // 导入的 id 不可信：非法（含路径特殊字符）一律重新生成，绝不带进云端路径。
        id = Paper.isValidID(rawId) ? rawId : UUID().uuidString
        let t = c.lenient("title", "")
        title = t.isEmpty ? "未命名试卷" : t
        duration = max(1, c.lenientInt("duration", 30))
        let s = c.lenient("summary", "")
        summary = s.isEmpty ? c.lenient("description", "") : s
        createdAt = c.lenient("createdAt", Clock.iso())
        updatedAt = c.lenient("updatedAt", createdAt)
        // 逐题容错：单题解码失败（如题型无法识别）只跳过该题并记录，不拖垮整卷。
        let lossy = c.lenient("questions", [LossyQuestion]())
        questions = lossy.compactMap { $0.q }
        skippedQuestions = lossy.filter { $0.q == nil }.map { $0.desc }
        // 合并上次已隔离的原始题目与本次新跳过题目的原始 JSON，保存时随试卷一起写回（F-003）
        var quarantined = c.lenient("quarantinedQuestions", [String]())
        quarantined.append(contentsOf: lossy.filter { $0.q == nil }.compactMap { $0.raw })
        quarantinedQuestions = quarantined
        var subj = c.lenient("subject", "")
        if subj.isEmpty { subj = c.lenient("科目", "") }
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
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(questions, forKey: .questions)
        if !quarantinedQuestions.isEmpty { try c.encode(quarantinedQuestions, forKey: .quarantinedQuestions) }
    }

    /// 满分：题目没写分值的按 5 分计（与判分口径一致）。
    var totalScore: Double {
        questions.reduce(0) { $0 + ($1.score > 0 ? $1.score : 5) }
    }

    /// 题目内容版本哈希（F-004）：题目顺序、ID、题型、题干、选项、答案、分值、解析任一变化都会改变。
    /// 作答进度用它判断存档是否仍对应当前题目内容，避免同 ID 改题后把旧答案套到新题上。
    var contentHash: String {
        let parts = questions.map { q -> String in
            [q.id, q.type.rawValue, q.question, q.options.joined(separator: "\u{1F}"),
             q.answer, String(q.score), q.explanation].joined(separator: "\u{1E}")
        }
        return HashUtil.sha256Hex(parts.joined(separator: "\u{1D}"))
    }
}

/// 导入逐题容错包装：单题解码失败时记一条题干摘要，并保留原始 JSON 供恢复（F-003）。
private struct LossyQuestion: Decodable {
    let q: Question?
    let desc: String
    let raw: String?

    init(from decoder: Decoder) throws {
        // 先把这一题当作任意 JSON 取出，再用独立解码器尝试按 Question 严格解码；
        // 失败时不吞掉内容，把原始 JSON 序列化后随 quarantinedQuestions 一起保留。
        let any = try AnyJSONValue(from: decoder)
        let data = try? JSONSerialization.data(withJSONObject: any.value, options: [.sortedKeys, .fragmentsAllowed])
        if let data, let decoded = try? JSONDecoder().decode(Question.self, from: data) {
            q = decoded
            desc = ""
            raw = nil
            return
        }
        q = nil
        let stem = (any.value as? [String: Any])?["question"] as? String ?? ""
        desc = stem.isEmpty ? "（题干无法读取）" : String(stem.prefix(30))
        raw = data.flatMap { String(data: $0, encoding: .utf8) }
    }
}

/// 任意 JSON 值：用于隔离无法按当前模型解码的题目原始内容。
private struct AnyJSONValue: Decodable {
    let value: Any

    init(from decoder: Decoder) throws {
        if let c = try? decoder.singleValueContainer() {
            if c.decodeNil() { value = NSNull(); return }
            if let b = try? c.decode(Bool.self) { value = b; return }
            if let i = try? c.decode(Int.self) { value = i; return }
            if let d = try? c.decode(Double.self) { value = d; return }
            if let s = try? c.decode(String.self) { value = s; return }
            if let arr = try? c.decode([AnyJSONValue].self) { value = arr.map { $0.value }; return }
            if let dict = try? c.decode([String: AnyJSONValue].self) {
                value = dict.mapValues { $0.value }
                return
            }
        }
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "无法解析的 JSON 值"))
    }
}

// MARK: - 错题

struct WrongItem: Codable, Identifiable, Hashable, Sendable {
    var id: String
    /// 去重键：paperId|题号|题干前 60 字。
    var key: String
    var paperId: String
    var paperTitle: String
    var question: Question
    var userAnswer: String
    var got: Double
    var full: Double
    var wrongCount: Int
    var firstAt: String
    /// 最后一次答错时间：只表示「最近一次做错」，不参与冲突比较。
    var lastAt: String
    /// 整条错题最后修改时间：答错合并、标记掌握、改科目、改照片都更新它，云同步按它决定谁更新。
    var updatedAt: String
    var mastered: Bool
    /// auto = 交卷自动收集；manual = 手动加入。
    var source: String
    var subject: String
    /// 拍照作答的照片文件名：照片本身只存本机 photos 目录，不进备份、不进云同步。
    var photos: [String]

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
         updatedAt: String = Clock.iso(),
         mastered: Bool = false,
         source: String = "auto",
         subject: String = "",
         photos: [String] = []) {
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
        self.updatedAt = updatedAt
        self.mastered = mastered
        self.source = source
        self.subject = subject
        self.photos = photos
    }

    enum CodingKeys: String, CodingKey {
        case id, key, paperId, paperTitle, question, userAnswer, got, full
        case wrongCount, firstAt, lastAt, updatedAt, mastered, source, subject, photos
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let q = c.lenient("question", Question())
        question = q
        let rawId = c.lenient("id", "")
        id = rawId.isEmpty ? UUID().uuidString : rawId
        let k = c.lenient("key", "")
        key = k.isEmpty ? (id + "|" + q.question) : k
        paperId = c.lenient("paperId", "")
        paperTitle = c.lenient("paperTitle", "")
        userAnswer = c.lenientAnswer("userAnswer")
        got = c.lenientNumber("got", 0)
        full = c.lenientNumber("full", q.score)
        wrongCount = max(1, c.lenientInt("wrongCount", 1))
        firstAt = c.lenient("firstAt", Clock.iso())
        let la = c.lenient("lastAt", Clock.iso())
        lastAt = la
        // 旧数据 / 网页版没有 updatedAt：退回 lastAt，保证老错题也能参与按更新时间合并。
        let ua = c.lenient("updatedAt", "")
        updatedAt = ua.isEmpty ? la : ua
        mastered = c.lenient("mastered", false)
        source = c.lenient("source", "auto")
        subject = c.lenient("subject", "")
        photos = c.lenient("photos", [String]())
    }
}

// MARK: - 作答记录

/// 一道题的作答结果。options / answer / explanation 是交卷时的快照：
/// 选项乱序的卷子回看时也能正确对照，AI 讲解不会指错选项。
struct RecordItem: Codable, Identifiable, Sendable {
    var id: String
    var question: String
    var type: QType
    var userAnswer: String
    var answerDisplay: String
    var got: Double
    var full: Double
    /// nil = 待人工批阅。
    var correct: Bool?
    var note: String
    var options: [String] = []
    var answer: String = ""
    var explanation: String = ""
    /// 拍照作答的照片文件名：照片本身只存本机 photos 目录，不进备份、不进云同步。
    var photos: [String] = []
    /// 编程题测试运行输入快照：复盘时能还原当时喂给程序的标准输入。
    var runInputs: [String: String] = [:]
}

extension RecordItem {
    enum CodingKeys: String, CodingKey {
        case id, question, type, userAnswer, answerDisplay, got, full, correct, note
        case options, answer, explanation, photos, runInputs
    }

    /// 老记录没有快照字段：全部按缺省值容错，不影响老备份读取。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient("id", UUID().uuidString)
        question = c.lenient("question", "")
        type = QType.parse(c.lenient("type", "")) ?? .single
        userAnswer = c.lenientAnswer("userAnswer")
        answerDisplay = c.lenient("answerDisplay", "")
        got = c.lenientNumber("got", 0)
        full = c.lenientNumber("full", 0)
        let noBool: Bool? = nil
        correct = c.lenient("correct", noBool)
        note = c.lenient("note", "")
        options = c.lenient("options", [String]())
        answer = c.lenient("answer", "")
        explanation = c.lenient("explanation", "")
        photos = c.lenient("photos", [String]())
        runInputs = c.lenient("runInputs", [String: String]())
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
        try c.encode(photos, forKey: .photos)
        if !runInputs.isEmpty { try c.encode(runInputs, forKey: .runInputs) }
    }
}

struct ExamRecord: Codable, Identifiable, Sendable {
    var id: String
    var paperId: String
    var paperTitle: String
    /// practice / exam
    var mode: String
    var startAt: String
    var endAt: String
    var usedSec: Int
    var fullScore: Double
    var gotScore: Double
    /// 自动判分部分的满分 / 得分（pending 之外的题）。
    var autoFull: Double
    var autoGot: Double
    /// 待人工批阅的题数。
    var pending: Int
    var correctCount: Int
    var wrongCount: Int
    var items: [RecordItem]
    var subject: String
    /// 本次练习来源（整套试卷 / 错题重练 / 收藏 / 专题 / 条件组卷 / 复习 / 随机）；旧记录为 nil。
    var source: PracticeSource?
    /// iPad 手写草稿 / 答题画布快照（PKDrawing 数据）：交卷时一并进入正式记录（132）。
    var handwritingDraft: Data? = nil
    var handwritingAnswer: Data? = nil

    init(id: String, paperId: String, paperTitle: String, mode: String,
         startAt: String, endAt: String, usedSec: Int,
         fullScore: Double, gotScore: Double, autoFull: Double, autoGot: Double,
         pending: Int, correctCount: Int, wrongCount: Int, items: [RecordItem],
         subject: String = "", source: PracticeSource? = nil,
         handwritingDraft: Data? = nil, handwritingAnswer: Data? = nil) {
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
        self.source = source
        self.handwritingDraft = handwritingDraft
        self.handwritingAnswer = handwritingAnswer
    }

    enum CodingKeys: String, CodingKey {
        case id, paperId, paperTitle, mode, startAt, endAt, usedSec
        case fullScore, gotScore, autoFull, autoGot, pending
        case correctCount, wrongCount, items, subject, source
        case handwritingDraft, handwritingAnswer
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient("id", UUID().uuidString)
        paperId = c.lenient("paperId", "")
        paperTitle = c.lenient("paperTitle", "")
        mode = c.lenient("mode", "practice")
        startAt = c.lenient("startAt", "")
        endAt = c.lenient("endAt", "")
        usedSec = c.lenientInt("usedSec", 0)
        fullScore = c.lenientNumber("fullScore", 0)
        gotScore = c.lenientNumber("gotScore", 0)
        autoFull = c.lenientNumber("autoFull", 0)
        autoGot = c.lenientNumber("autoGot", 0)
        pending = c.lenientInt("pending", 0)
        correctCount = c.lenientInt("correctCount", 0)
        wrongCount = c.lenientInt("wrongCount", 0)
        items = c.lenient("items", [RecordItem]())
        subject = c.lenient("subject", "")
        source = try? c.decode(PracticeSource.self, forKey: .source)
        handwritingDraft = (try? c.decodeIfPresent(Data.self, forKey: .handwritingDraft)) ?? nil
        handwritingAnswer = (try? c.decodeIfPresent(Data.self, forKey: .handwritingAnswer)) ?? nil
    }

    var accuracy: Double {
        guard !items.isEmpty else { return 0 }
        return Double(correctCount) / Double(items.count)
    }
}

// MARK: - 作答进度（保存后继续作答）

struct Attempt: Codable, Identifiable, Sendable {
    /// paperId|mode
    var id: String
    var paperId: String
    var paperTitle: String
    /// practice / exam
    var mode: String
    var index: Int
    var answers: [String: String]
    var flagged: Set<String>
    var revealed: Set<String>
    var elapsed: Int
    var total: Int
    var startAt: Date
    /// AI 复核覆盖的判分结果（题号 → 结果）。
    var aiOverrides: [String: GradeResult]
    /// 题目顺序：乱序卷按保存时的顺序恢复。
    var order: [String]
    /// 手写-草稿（PKDrawing 数据）。
    var draft: Data?
    /// 手写-答题（PKDrawing 数据）。
    var answerSheet: Data?
    /// 拍照作答的照片：题目 id → 照片文件名（照片本身只存本机 photos 目录）。
    var photos: [String: [String]]
    /// 编程题「运行输入」：题目 id → 用户填写的标准输入。
    var runInputs: [String: String] = [:]
    /// 保存进度时的题目内容版本哈希（F-004）：题目内容被改过则存档失效，需重新开始。
    var paperRevision: String = ""
    var savedAt: Date

    init(id: String, paperId: String, paperTitle: String, mode: String,
         index: Int = 0, answers: [String: String] = [:], flagged: Set<String> = [],
         revealed: Set<String> = [], elapsed: Int = 0, total: Int = 0,
         startAt: Date = Date(), aiOverrides: [String: GradeResult] = [:],
         order: [String] = [], draft: Data? = nil, answerSheet: Data? = nil,
         photos: [String: [String]] = [:], runInputs: [String: String] = [:],
         paperRevision: String = "", savedAt: Date = Date()) {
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
        self.photos = photos
        self.runInputs = runInputs
        self.paperRevision = paperRevision
        self.savedAt = savedAt
    }
}

extension Attempt {
    enum CodingKeys: String, CodingKey {
        case id, paperId, paperTitle, mode, index, answers, flagged, revealed
        case elapsed, total, startAt, aiOverrides, order, draft, answerSheet, photos, runInputs, paperRevision, savedAt
    }

    /// 逐键宽容解码：老存档没有 photos 键，缺哪个补哪个。
    /// 之前这里走系统合成解码，一条进度缺键就会让整份 attempts 字典解析失败、全部进度一起丢。
    /// 只有连 id 都没有的坏条目才抛错，避免凭空造出一条空进度。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = c.lenient("id", "")
        guard !rawId.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "进度缺少 id")
        }
        id = rawId
        paperId = c.lenient("paperId", "")
        paperTitle = c.lenient("paperTitle", "")
        mode = c.lenient("mode", "practice")
        index = c.lenientInt("index", 0)
        answers = c.lenient("answers", [String: String]())
        flagged = c.lenient("flagged", Set<String>())
        revealed = c.lenient("revealed", Set<String>())
        elapsed = c.lenientInt("elapsed", 0)
        total = c.lenientInt("total", 0)
        startAt = c.lenient("startAt", Date())
        aiOverrides = c.lenient("aiOverrides", [String: GradeResult]())
        order = c.lenient("order", [String]())
        draft = (try? c.decodeIfPresent(Data.self, forKey: .draft)) ?? nil
        answerSheet = (try? c.decodeIfPresent(Data.self, forKey: .answerSheet)) ?? nil
        photos = c.lenient("photos", [String: [String]]())
        runInputs = c.lenient("runInputs", [String: String]())
        paperRevision = c.lenient("paperRevision", "")
        savedAt = c.lenient("savedAt", Date())
    }
}

// MARK: - AI 会话（题目讲解 + 自由会话共用一套存储）

struct AIChatMessage: Codable, Equatable, Hashable, Sendable {
    /// user / assistant / system
    var role: String
    var content: String
    /// 失败/中断标记：重进会话时能恢复失败现场，模型上下文只取成功消息。
    var failed: Bool = false
    /// 流式中断时已接收的部分回答：保留可读内容，不当作完整回答。
    var partial: Bool = false
    /// 同一轮问答（user + 其 assistant 回复）共用 turnID：重试/删除按它精确定位，不再误删最后一条失败消息。
    var turnId: String? = nil

    init(_ role: String, _ content: String, failed: Bool = false, partial: Bool = false, turnId: String? = nil) {
        self.role = role
        self.content = content
        self.failed = failed
        self.partial = partial
        self.turnId = turnId
    }

    enum CodingKeys: String, CodingKey { case role, content, failed, partial, turnId }

    /// 缺字段的老数据按空串补齐，别让一条坏消息把整份会话弄丢。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = c.lenient("role", "user")
        content = c.lenient("content", "")
        failed = c.lenient("failed", false)
        partial = c.lenient("partial", false)
        let tid: String = c.lenient("turnId", "")
        turnId = tid.isEmpty ? nil : tid
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(role, forKey: .role)
        try c.encode(content, forKey: .content)
        if failed { try c.encode(true, forKey: .failed) }
        if partial { try c.encode(true, forKey: .partial) }
        if let turnId, !turnId.isEmpty { try c.encode(turnId, forKey: .turnId) }
    }
}

struct ChatSession: Codable, Identifiable, Sendable {
    /// 题目会话 = aiChatKey(题目)；自由会话 = free|UUID
    var id: String
    /// question / free
    var kind: String
    /// 题干前缀或会话标题。
    var title: String
    /// 题目会话的题目快照（题目被删后仍能继续聊）。
    var question: Question?
    var turns: [AIChatMessage]
    var createdAt: String
    var updatedAt: String
    /// 会话归档：不删除，只是从默认列表收起。
    var archived: Bool = false

    init(id: String, kind: String = "question", title: String = "", question: Question? = nil,
         turns: [AIChatMessage] = [], createdAt: String = Clock.iso(), updatedAt: String = Clock.iso(),
         archived: Bool = false) {
        self.id = id
        self.kind = kind
        self.title = title
        self.question = question
        self.turns = turns
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.archived = archived
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, question, turns, createdAt, updatedAt, archived
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient("id", UUID().uuidString)
        kind = c.lenient("kind", "question")
        title = c.lenient("title", "")
        question = (try? c.decodeIfPresent(Question.self, forKey: .question)) ?? nil
        turns = c.lenient("turns", [AIChatMessage]())
        createdAt = c.lenient("createdAt", Clock.iso())
        updatedAt = c.lenient("updatedAt", createdAt)
        archived = c.lenient("archived", false)
    }
}

// MARK: - 时间

enum Clock {
    /// ISO8601（带时区）：写进 data.json 的时间戳。
    static func iso() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: Date())
    }

    /// 带毫秒的 UTC ISO8601：复习事件等需要区分同秒顺序的数据用。
    static func isoMillis(_ date: Date = Date()) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f.string(from: date)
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
