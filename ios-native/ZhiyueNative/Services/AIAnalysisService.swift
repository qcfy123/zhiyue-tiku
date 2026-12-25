import Foundation

enum AIAnalysisError: LocalizedError {
    case invalidResponse
    case empty

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "AI 返回的分析不是有效 JSON，请重试"
        case .empty: return "AI 没有返回分析内容"
        }
    }
}

/// AI 错题分析：复用现有 AIClient，要求结构化 JSON，客户端校验字段与枚举。
enum AIAnalysisService {

    static let promptVersion = 1
    static let allowedActions: [String] = ["review", "practice_similar", "add_collection", "re_learn"]

    static func questionHash(_ q: Question) -> String { ReportEngine.questionHash(q) }

    static func cacheKey(questionRef: String, questionHash: String, userAnswer: String,
                         model: String = "", promptVersion: Int = AIAnalysisService.promptVersion) -> String {
        questionRef + "|" + questionHash + "|" + userAnswer + "|" + model + "|" + String(promptVersion)
    }

    static func systemPrompt() -> String {
        return "你是一位严谨的错题分析老师。只输出一个 JSON 对象，不要输出解释文字或 Markdown 代码块。"
            + "JSON 字段：{\"errorType\":\"concept_misunderstanding|knowledge_gap|careless|calculation_error|memory_error|question_misread|reasoning_error|unknown\","
            + "\"knowledgePoint\":\"考察知识点\",\"reason\":\"错因分析\",\"correctExplanation\":\"正确思路\","
            + "\"memoryTip\":\"记忆技巧\",\"suggestedActions\":[\"review|practice_similar|add_collection|re_learn\"]}。"
            + "不要修改或质疑标准答案，只分析用户为什么做错；每个字段用简洁中文，reason 不超过 300 字。"
    }

    static func userPrompt(question: Question, userAnswer: String, correctAnswer: String,
                           historySummary: String = "", knowledgeNames: [String] = []) -> String {
        var lines: [String] = []
        lines.append("【题型】" + question.type.label)
        lines.append("【题干】" + Markup.plain(question.question, imageHint: false))
        if !question.options.isEmpty {
            var opts: [String] = []
            for (i, o) in question.options.enumerated() where i < Grader.letters.count {
                opts.append(String(Grader.letters[i]) + ". " + Markup.plain(o, imageHint: false))
            }
            lines.append("【选项】" + opts.joined(separator: " / "))
        }
        lines.append("【标准答案】" + correctAnswer)
        lines.append("【题目解析】" + Markup.plain(question.explanation, imageHint: false))
        lines.append("【用户作答】" + userAnswer)
        if !historySummary.isEmpty { lines.append("【历史作答摘要】" + historySummary) }
        if !knowledgeNames.isEmpty { lines.append("【已知知识点】" + knowledgeNames.joined(separator: "、")) }
        return lines.joined(separator: "\n")
    }

    static func actionLabel(_ action: String) -> String {
        switch action {
        case "review": return "加入间隔复习"
        case "practice_similar": return "专项练习巩固"
        case "add_collection": return "加入专题夹"
        case "re_learn": return "重新学习知识点"
        default: return action
        }
    }

    /// 从自由文本中提取第一个「括号配对且能解析」的 JSON 对象：
    /// 不再简单取第一个 { 到最后一个 }（回答里带代码示例时会拼出无效 JSON）。
    static func extractJSONObject(_ raw: String) -> [String: Any]? {
        let chars = Array(raw)
        var startIdx: Int? = nil
        var depth = 0
        var inString = false
        var escaped = false
        for i in 0..<chars.count {
            let ch = chars[i]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
                continue
            }
            if ch == "\"" { inString = true; continue }
            if startIdx == nil {
                if ch == "{" { startIdx = i; depth = 1 }
            } else {
                if ch == "{" { depth += 1 }
                else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        let s = String(chars[startIdx!...i])
                        if let d = s.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                            return obj
                        }
                        startIdx = nil
                    }
                }
            }
        }
        return nil
    }

    /// 从模型自由文本中提取第一个完整 JSON 对象并校验。
    static func parseResponse(_ raw: String) -> AnalysisBody? {
        guard let obj = extractJSONObject(raw) else { return nil }
        // 兼容模型把字段包在 analysis 里
        let body = (obj["analysis"] as? [String: Any]) ?? obj
        let rawType = (body["errorType"] as? String) ?? (body["error_type"] as? String) ?? "unknown"
        func text(_ v: Any?) -> String { (v as? String) ?? "" }
        let kp = text(body["knowledgePoint"] ?? body["knowledge_point"])
        let reason = text(body["reason"])
        let expl = text(body["correctExplanation"] ?? body["correct_explanation"])
        let tip = text(body["memoryTip"] ?? body["memory_tip"])
        if reason.isEmpty && expl.isEmpty && tip.isEmpty { return nil }
        var actions: [String] = []
        if let arr = (body["suggestedActions"] as? [Any]) ?? (body["suggested_actions"] as? [Any]) {
            for a in arr {
                let s = String(describing: a).trimmingCharacters(in: .whitespacesAndNewlines)
                if allowedActions.contains(s) && !actions.contains(s) { actions.append(s) }
            }
        }
        let clean: (String, Int) -> String = { s, maxLen in
            let t = s == "nil" ? "" : s
            return t.count > maxLen ? String(t.prefix(maxLen)) : t
        }
        return AnalysisBody(errorType: AnalysisErrorType.normalize(rawType),
                            knowledgePoint: clean(kp, 80),
                            reason: clean(reason, 1200),
                            correctExplanation: clean(expl, 1500),
                            memoryTip: clean(tip, 400),
                            suggestedActions: actions)
    }

    /// 调用现有 AI 配置做单题分析；返回未入库的结果，调用方校验/保存。
    @MainActor
    static func analyze(question: Question, questionRef: String, attemptId: String = "",
                        userAnswer: String, correctAnswer: String,
                        historySummary: String = "", knowledgeNames: [String] = [],
                        cfg: AICfg, key: String) async throws -> WrongAnswerAnalysis {
        let client = AIClient(cfg: cfg, key: key)
        let messages = [
            AIChatMessage("system", systemPrompt()),
            AIChatMessage("user", userPrompt(question: question, userAnswer: userAnswer,
                                             correctAnswer: correctAnswer,
                                             historySummary: historySummary,
                                             knowledgeNames: knowledgeNames))
        ]
        let reply = try await client.chatOnce(messages)
        guard !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AIAnalysisError.empty }
        guard var body = parseResponse(reply) else { throw AIAnalysisError.invalidResponse }
        if body.errorType.isEmpty { body.errorType = "unknown" }
        return WrongAnswerAnalysis(questionRef: questionRef, attemptId: attemptId,
                                   userAnswer: userAnswer, correctAnswer: correctAnswer,
                                   analysis: body, model: client.model, promptVersion: promptVersion,
                                   questionHash: questionHash(question), questionSnapshot: question)
    }
}
