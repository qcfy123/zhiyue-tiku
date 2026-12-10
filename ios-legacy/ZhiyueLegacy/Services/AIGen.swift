import Foundation

/// AI 出同类题：给一道题，让模型出一道同考点、同题型、难度相当的新题。
/// 约定模型只输出一个 JSON 对象；解析时容错代码块围栏与前后杂讯。
enum AIGen {
    enum GenError: LocalizedError {
        case noKey
        case noModel
        case badJSON(String)

        var errorDescription: String? {
            switch self {
            case .noKey:
                return "还没有保存 API Key（设置 → AI 辅导）"
            case .noModel:
                return "还没有填模型名（设置 → AI 辅导）"
            case .badJSON(let s):
                return "AI 返回内容无法解析成题目：" + s
            }
        }
    }

    static func prompt(_ q: Question) -> [AIChatMessage] {
        let sys = """
        你是出题老师。根据给出的原题，出一道考查同一知识点、同一题型、难度相当的全新题目。
        只输出一个 JSON 对象，不要任何解释，也不要用代码块围栏，字段如下：
        {"type":"single|multi|judge|fill|shortAnswer","question":"题干","options":["选项1","选项2","选项3","选项4"],"answer":"答案","explanation":"解析","score":5}
        规则：
        1. type 必须与原题题型一致；
        2. 选择题 options 给 4 个，answer 用大写字母（多选形如 ABD）；判断题 options 为空数组，answer 用「对」或「错」；
        3. 填空题题干用 ___ 表示空，多个空的答案用 || 分隔，同一空的多个可接受答案用 | 分隔；
        4. 大题 answer 写要点，用 | 分隔；
        5. 全部使用规范中文标点，书名号直接写《》，分数直接写 3/4，禁止输出 HTML 实体或转义码。
        """
        var lines: [String] = []
        lines.append("【原题题型】" + q.type.short)
        lines.append("【原题题干】" + Markup.plain(q.question))
        if !q.options.isEmpty {
            let opts = q.options.enumerated().map { pair -> String in
                let letter = Grader.letters[min(pair.offset, Grader.letters.count - 1)]
                return String(letter) + ". " + Markup.plain(pair.element)
            }
            lines.append("【原题选项】" + opts.joined(separator: " / "))
        }
        lines.append("【原题答案】" + Markup.plain(q.answer))
        if !q.explanation.isEmpty { lines.append("【原题解析】" + Markup.plain(q.explanation)) }
        if !q.tags.isEmpty { lines.append("【知识点】" + q.tags.joined(separator: "、")) }
        lines.append("请出一道同类题。")
        return [AIChatMessage("system", sys), AIChatMessage("user", lines.joined(separator: "\n"))]
    }

    /// 解析模型输出：去掉 ``` 围栏与前后杂讯，再按 JSON 取字段。
    static func parse(_ text: String) throws -> Question {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.contains("```") {
            if let r = s.range(of: "```") {
                s = String(s[r.upperBound...])
                if let r2 = s.range(of: "```", options: .backwards) {
                    s = String(s[s.startIndex..<r2.lowerBound])
                }
            }
            if s.hasPrefix("json") { s = String(s.dropFirst(4)) }
            s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let a = s.firstIndex(of: "{"), let b = s.lastIndex(of: "}"), a < b {
            s = String(s[a...b])
        }
        guard let data = s.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GenError.badJSON(String(text.prefix(120)))
        }
        let typeStr = (obj["type"] as? String) ?? "single"
        let qtype = QType.parse(typeStr)
        let question = (obj["question"] as? String) ?? ""
        guard !question.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw GenError.badJSON("缺少题干 question")
        }
        var options: [String] = []
        if let arr = obj["options"] as? [String] {
            options = arr.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        } else if let arr = obj["options"] as? [[String: Any]] {
            options = arr.compactMap { o in
                let v = (o["text"] ?? o["content"] ?? o["value"] ?? o["label"]) as? String
                return v?.trimmingCharacters(in: .whitespaces)
            }.filter { !$0.isEmpty }
        }
        var answer = ""
        if let a = obj["answer"] as? String {
            answer = a
        } else if let a = obj["answer"] as? [String] {
            answer = a.joined(separator: "")
        } else if let a = obj["answer"] as? [Any] {
            answer = a.compactMap { $0 as? String }.joined(separator: "")
        }
        let explanation = (obj["explanation"] as? String) ?? ""
        var score = 5.0
        if let n = obj["score"] as? Double { score = n }
        else if let n = obj["score"] as? Int { score = Double(n) }
        if score <= 0 { score = 5 }
        let tags = (obj["tags"] as? [String]) ?? []
        return Question(id: "ai-" + UUID().uuidString, type: qtype, question: question,
                        options: options, answer: answer, score: score,
                        explanation: explanation.isEmpty ? "AI 生成的同类题，参考答案以原题考点为准。" : explanation,
                        tags: tags)
    }

    /// 出一道同类题；失败带可读错误，UI 直接透出。回调回主线程。
    static func generate(_ q: Question, settings: Settings,
                         completion: @escaping (Result<Question, Error>) -> Void) {
        let key = SecretStore.aiKey
        if key.isEmpty {
            onMain { completion(.failure(GenError.noKey)) }
            return
        }
        let model = settings.ai.model.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.isEmpty {
            onMain { completion(.failure(GenError.noModel)) }
            return
        }
        let client = AIClient(cfg: settings.ai, key: key)
        client.chatOnce(prompt(q)) { result in
            switch result {
            case .success(let text):
                do {
                    completion(.success(try parse(text)))
                } catch {
                    completion(.failure(error))
                }
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    private static func onMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}
