import Foundation

/// AI 复核结论：判定 / 得分 / 一句理由。
struct AIVerdict: Sendable {
    var correct: Bool
    var score: Double
    var reason: String
}

/// AI 复核：把填空、大题交给模型再判一次。
///
/// 规则与网页版一致：
/// 1. 只处理 fill / shortAnswer / programming，未作答不送；
/// 2. rescue 模式只复核本地判错的题，always 模式全部复核；
/// 3. 模型只回「判定 / 得分 / 理由」三行，解析失败就当这次没复核。
enum AIGrade {
    static let systemPrompt = """
    你是严谨的阅卷老师，负责复核一道题的学生作答。
    只输出三行，不要任何多余文字：
    判定：正确 或 错误
    得分：一个数字（0 到满分之间，可以带小数）
    理由：不超过 40 字，说明给分或扣分的关键依据
    """

    /// 这道题要不要送 AI。
    static func eligible(_ q: Question, _ r: GradeResult, settings: Settings) -> Bool {
        switch q.type {
        case .fill:
            if !settings.grading.aiFill { return false }
        case .shortAnswer, .programming:
            if !settings.grading.aiShort { return false }
        default:
            return false
        }
        if r.note == "未作答" { return false }
        if settings.grading.aiReviewMode != "always" && r.correct == true { return false }
        return true
    }

    static func messages(_ q: Question, userAnswer: String, local: GradeResult) -> [AIChatMessage] {
        var lines: [String] = []
        lines.append("【题型】" + q.type.short)
        lines.append("【题干】" + Markup.plain(q.question))
        if !q.options.isEmpty {
            let opts = q.options.enumerated().map { pair -> String in
                let letter = Grader.letters[min(pair.offset, Grader.letters.count - 1)]
                return String(letter) + ". " + Markup.plain(pair.element)
            }
            lines.append("【选项】" + opts.joined(separator: " / "))
        }
        lines.append("【参考答案】" + Markup.plain(local.answerDisplay))
        if !q.explanation.isEmpty { lines.append("【解析】" + Markup.plain(q.explanation)) }
        let ua = Markup.plain(userAnswer).replacingOccurrences(of: "||", with: " / ")
        lines.append("【学生作答】" + (ua.isEmpty ? "（未作答）" : ua))
        lines.append("【满分】" + String(format: "%.1f", local.full))
        lines.append("【本地判分】" + String(format: "%.1f", local.got)
                     + " 分，" + (local.correct == true ? "判对" : "判错"))
        lines.append("请复核这道题该给多少分。")
        return [AIChatMessage("system", systemPrompt), AIChatMessage("user", lines.joined(separator: "\n"))]
    }

    /// 解析三行结论；判定与得分互相兜底，解析不出来返回 nil。
    static func parse(_ text: String, full: Double) -> AIVerdict? {
        var correct: Bool?
        var score: Double?
        var reason = ""
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let flat = line.replacingOccurrences(of: " ", with: "")
            if flat.hasPrefix("判定") || flat.hasPrefix("结论") || flat.hasPrefix("判断") {
                // 先判否定：「不正确」「不对」「错误」都含「正确 / 对」字样，必须先判否定。
                if flat.contains("不正确") || flat.contains("不对") || flat.contains("错误")
                    || flat.contains("错") || flat.contains("否") || flat.contains("false") {
                    correct = false
                } else if flat.contains("正确") || flat.contains("对") || flat.contains("是")
                            || flat.contains("true") {
                    correct = true
                }
            } else if flat.hasPrefix("得分") || flat.hasPrefix("分数") || flat.hasPrefix("给分") {
                score = firstNumber(stripLabel(line))
            } else if flat.hasPrefix("理由") || flat.hasPrefix("原因") || flat.hasPrefix("说明") {
                reason = stripLabel(line)
            } else if reason.isEmpty {
                reason = line
            }
        }
        if let s = score, correct == nil { correct = s >= full * 0.6 }
        if let c = correct, score == nil { score = c ? full : 0 }
        guard let c = correct, var s = score else { return nil }
        if c && s < full * 0.6 { s = full * 0.6 }
        if !c && s >= full * 0.6 { s = full * 0.5 }
        s = min(full, max(0, (s * 2).rounded() / 2))
        return AIVerdict(correct: c, score: s, reason: reason.isEmpty ? "AI 复核" : String(reason.prefix(80)))
    }

    /// 分数解析：支持负数、小数、科学计数法（如 -2.5、1e2、+3），并校验有限值。
    private static func firstNumber(_ s: String) -> Double? {
        guard let re = try? NSRegularExpression(pattern: "[-+]?(?:\\d+(?:\\.\\d*)?|\\.\\d+)(?:[eE][-+]?\\d+)?") else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let raw = ns.substring(with: m.range)
        guard let v = Double(raw), v.isFinite else { return nil }
        return v
    }

    private static func stripLabel(_ line: String) -> String {
        for sep in ["：", ":"] {
            if let r = line.range(of: sep) {
                return String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return line
    }

    /// 把 AI 结论落回 GradeResult：correct / got 互相兜底，note 写上 AI 标记。
    static func apply(_ r: GradeResult, _ v: AIVerdict) -> GradeResult {
        var out = r
        out.correct = v.correct
        out.got = v.score
        out.ratio = r.full > 0 ? v.score / r.full : 0
        out.partial = v.score > 0 && v.score < r.full
        out.needManual = false
        out.note = "🤖 AI 复核：" + v.reason
        return out
    }

    /// 复核一道题并透出失败原因：UI 用 toast 告诉用户为什么没生效，不再静默。
    @MainActor
    static func reviewVerbose(_ q: Question, userAnswer: String, local: GradeResult,
                              settings: Settings) async -> (result: GradeResult?, error: String?) {
        let key = SecretStore.aiKey
        if key.isEmpty { return (nil, "AI 复核未生效：还没有保存 API Key（设置 → AI 辅导）") }
        let model = settings.ai.model.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.isEmpty { return (nil, "AI 复核未生效：还没有填模型名（设置 → AI 辅导）") }
        let client = AIClient(cfg: settings.ai, key: key)
        do {
            let text = try await client.chatOnce(messages(q, userAnswer: userAnswer, local: local))
            guard let v = parse(text, full: local.full) else {
                return (nil, "AI 返回无法解析为「判定/得分/理由」，保留本地判分")
            }
            return (apply(local, v), nil)
        } catch {
            return (nil, "AI 复核失败：" + error.localizedDescription)
        }
    }

    /// 复核一道题；失败返回 nil，调用方保留本地判分。
    @MainActor
    static func review(_ q: Question, userAnswer: String, local: GradeResult,
                       settings: Settings) async -> GradeResult? {
        let out = await reviewVerbose(q, userAnswer: userAnswer, local: local, settings: settings)
        return out.result
    }
}
