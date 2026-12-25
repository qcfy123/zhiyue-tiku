import Foundation

/// 文本 → 导入草稿的统一启发式解析（PDF / DOCX 共用）。
enum QuestionTextParser {

    static func splitList(_ raw: String) -> [String] {
        for seps in [Set<Character>(";；"), Set<Character>("|｜"), Set<Character>("\n,")] {
            if raw.contains(where: { seps.contains($0) }) {
                return raw.split(whereSeparator: { seps.contains($0) })
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
        }
        let one = raw.trimmingCharacters(in: .whitespaces)
        return one.isEmpty ? [] : [one]
    }

    private static func isQuestionStart(_ line: String) -> (Bool, String) {
        let patterns = [
            "^\\s*第\\s*[0-9一二三四五六七八九十]+\\s*[题、.．:：]\\s*(.*)$",
            "^\\s*[0-9]{1,4}\\s*[.、．)）]\\s*(.*)$",
            "^\\s*[（(]\\s*[0-9]{1,4}\\s*[）)]\\s*(.*)$",
            "^\\s*[一二三四五六七八九十]+\\s*[、.．]\\s*(.*)$",
            "^\\s*【题目】\\s*(.*)$"
        ]
        for p in patterns {
            if let re = try? NSRegularExpression(pattern: p), let m = re.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)),
               m.numberOfRanges >= 2 {
                let rest = (line as NSString).substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                return (true, rest)
            }
        }
        return (false, "")
    }

    private static func optionLine(_ line: String) -> (letter: String, text: String)? {
        let p = "^\\s*[（(]?\\s*([A-Za-z])\\s*[\\)）]?\\s*[\\.、．:：]\\s*(.+)$"
        guard let re = try? NSRegularExpression(pattern: p),
              let m = re.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)),
              m.numberOfRanges >= 3 else { return nil }
        let ns = line as NSString
        let letter = ns.substring(with: m.range(at: 1)).uppercased()
        let text = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
        return (letter, text)
    }

    private static func labelValue(_ line: String, labels: [String]) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        for l in labels {
            for sep in [":", "："] {
                if trimmed.hasPrefix(l + sep) {
                    return String(trimmed.dropFirst(l.count + sep.count)).trimmingCharacters(in: .whitespaces)
                }
            }
            if trimmed.hasPrefix("【" + l + "】") || trimmed.hasPrefix("[" + l + "]") {
                let drop = trimmed.hasPrefix("【") ? l.count + 2 : l.count + 2
                return String(trimmed.dropFirst(drop)).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    static func parse(_ rawText: String, sourceFileId: String = "", sourcePage: Int? = nil,
                      sourceParagraphBase: Int? = nil) -> [ImportQuestionDraft] {
        let text = rawText.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = text.components(separatedBy: "\n")
        var drafts: [ImportQuestionDraft] = []
        var cur: ImportQuestionDraft? = nil
        var mode = "stem"   // stem / option / answer / explanation / tags
        var paragraphIndex = 0
        var currentStartParagraph = 0

        func flush() {
            guard var d = cur else { return }
            d.question = d.question.trimmingCharacters(in: .whitespacesAndNewlines)
            d.explanation = d.explanation.trimmingCharacters(in: .whitespacesAndNewlines)
            d.answer = d.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !d.question.isEmpty || !d.options.isEmpty {
                if d.answer.isEmpty {
                    d.confidence = min(d.confidence, 0.5)
                    if !d.warnings.contains("未识别到答案，请手动填写") { d.warnings.append("未识别到答案，请手动填写") }
                }
                drafts.append(d)
            }
            cur = nil
        }

        for lineRaw in lines {
            paragraphIndex += 1
            let line = lineRaw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            // 内容行保留行首缩进（代码题 / 程序输出缩进不能丢，A61），只去掉行尾空白。
            let contentLine = lineRaw.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            // 页眉页脚常见噪声
            if line.count <= 12, (line.contains("第 ") || line.contains("第")), line.contains("页") && line.contains("/") { continue }
            let (isQ, stemRest) = isQuestionStart(line)
            if isQ {
                flush()
                var d = ImportQuestionDraft(sourceFileId: sourceFileId, sourcePage: sourcePage,
                                            sourceParagraph: sourceParagraphBase.map { $0 + paragraphIndex } ?? paragraphIndex,
                                            type: "single", question: stemRest)
                if stemRest.isEmpty { d.warnings.append("题干为空，请补充") }
                cur = d
                currentStartParagraph = paragraphIndex
                mode = "stem"
                continue
            }
            if let (_, ans) = optionLabelOnly(line) {
                if cur == nil {
                    cur = ImportQuestionDraft(sourceFileId: sourceFileId, sourcePage: sourcePage,
                                              sourceParagraph: sourceParagraphBase.map { $0 + paragraphIndex } ?? paragraphIndex,
                                              type: "single", question: "")
                }
                _ = ans
                mode = "option"
                // optionLine 会在下一分支处理；这里仅切换模式
            }
            if let opt = optionLine(line) {
                if cur == nil {
                    cur = ImportQuestionDraft(sourceFileId: sourceFileId, sourcePage: sourcePage,
                                              sourceParagraph: sourceParagraphBase.map { $0 + paragraphIndex } ?? paragraphIndex,
                                              type: "single", question: "")
                }
                // 按原始选项字母定位（A=0, B=1…），不再限制 A-H，也保留原文顺序（A24 / A64）。
                if let scalar = opt.letter.uppercased().unicodeScalars.first {
                    let idx = Int(scalar.value) - 65
                    if idx >= 0, idx < 26 {
                        var arr = cur?.options ?? []
                        while arr.count <= idx { arr.append("") }
                        if arr[idx].isEmpty { arr[idx] = opt.text } else { arr[idx] += "\n" + opt.text }
                        cur?.options = arr
                    }
                }
                mode = "option"
                if (cur?.options.filter { !$0.isEmpty }.count ?? 0) == 1 { cur?.type = "single" }
                continue
            }
            if let v = labelValue(line, labels: ["参考答案", "正确答案", "答案"]) {
                if cur == nil {
                    cur = ImportQuestionDraft(sourceFileId: sourceFileId, sourcePage: sourcePage,
                                              sourceParagraph: sourceParagraphBase.map { $0 + paragraphIndex } ?? paragraphIndex,
                                              type: "single", question: "")
                }
                cur?.answer = v
                mode = "answer"
                continue
            }
            if let v = labelValue(line, labels: ["答案解析", "解析", "分析", "详解"]) {
                if cur == nil {
                    cur = ImportQuestionDraft(sourceFileId: sourceFileId, sourcePage: sourcePage,
                                              sourceParagraph: sourceParagraphBase.map { $0 + paragraphIndex } ?? paragraphIndex,
                                              type: "single", question: "")
                }
                cur?.explanation = v
                mode = "explanation"
                continue
            }
            if let v = labelValue(line, labels: ["知识点", "考点", "标签"]) {
                let tags = splitList(v).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if cur == nil {
                    cur = ImportQuestionDraft(sourceFileId: sourceFileId, sourcePage: sourcePage,
                                              sourceParagraph: sourceParagraphBase.map { $0 + paragraphIndex } ?? paragraphIndex,
                                              type: "single", question: "")
                }
                if var d = cur {
                    for t in tags where !d.tags.contains(t) { d.tags.append(t) }
                    cur = d
                }
                mode = "tags"
                continue
            }
            guard cur != nil else { continue }
            switch mode {
            case "stem":
                if var d = cur {
                    d.question += (d.question.isEmpty ? "" : "\n") + contentLine
                    cur = d
                }
            case "option":
                if var d = cur, let last = d.options.lastIndex(where: { !$0.isEmpty }), !contentLine.isEmpty {
                    d.options[last] += (d.options[last].isEmpty ? "" : " ") + contentLine.trimmingCharacters(in: .whitespaces)
                    cur = d
                }
            case "answer":
                if var d = cur {
                    d.answer += " " + contentLine.trimmingCharacters(in: .whitespaces)
                    cur = d
                }
            case "explanation":
                if var d = cur {
                    d.explanation += (d.explanation.isEmpty ? "" : "\n") + contentLine
                    cur = d
                }
            case "tags":
                if var d = cur {
                    let tags = splitList(line)
                    for t in tags where !d.tags.contains(t) { d.tags.append(t) }
                    cur = d
                }
            default:
                if var d = cur {
                    d.question += "\n" + contentLine
                    cur = d
                }
            }
        }
        flush()
        // 题型推断与答案规范化
        for i in drafts.indices {
            var d = drafts[i]
            // 去掉按字母定位时尾部可能留下的空占位（如只识别到 A、C）。
            while let last = d.options.last, last.trimmingCharacters(in: .whitespaces).isEmpty { d.options.removeLast() }
            if d.options.isEmpty {
                // 无选项：判断/填空/简答。单字母 A/B 不再误判成判断题（A62）；
                // 填空题只在题干含空位标记时推断，短简答不再被吞成填空（A63）。
                let a = d.answer.trimmingCharacters(in: .whitespaces)
                let lower = a.lowercased()
                let hasBlank = d.question.contains("___") || d.question.contains("____")
                    || d.question.contains("（ ）") || d.question.contains("( )")
                    || d.question.contains("（  ）") || d.question.contains("(  )")
                if ["对", "错", "正确", "错误", "true", "false", "t", "f", "√", "×"].contains(lower) && d.type == "single" {
                    d.type = "judge"
                } else if hasBlank && !a.isEmpty {
                    d.type = "fill"
                } else if d.type == "single" && !a.isEmpty {
                    d.type = "short_answer"
                }
            } else {
                let optsNorm = d.options.map { DedupCheck.normalizeText(DedupCheck.stripOptionPrefix($0)) }
                let isJudgeOpts = optsNorm.count == 2 && ((optsNorm[0] == "正确" || optsNorm[0] == "对") && (optsNorm[1] == "错误" || optsNorm[1] == "错"))
                    || ((optsNorm[1] == "正确" || optsNorm[1] == "对") && (optsNorm[0] == "错误" || optsNorm[0] == "错"))
                if isJudgeOpts {
                    d.type = "judge"
                    d.options = []
                } else {
                    let letters = DedupCheck.normalizedAnswerLetters(d.answer)
                    d.type = letters.count > 1 ? "multi" : "single"
                }
            }
            d.answer = canonicalAnswer(type: d.type, raw: d.answer, options: d.options)
            if d.options.isEmpty && d.type == "single" && d.question.count > 0 {
                d.type = "short_answer"
                if !d.warnings.contains("未识别到选项，已按简答题处理") { d.warnings.append("未识别到选项，已按简答题处理") }
            }
            if d.answer.isEmpty && d.type == "judge" {
                d.confidence = min(d.confidence, 0.5)
            }
            drafts[i] = d
        }
        return drafts
    }

    private static func optionLabelOnly(_ line: String) -> (String, String)? {
        let p = "^\\s*[（(]?\\s*([A-Za-z])\\s*[\\)）]?\\s*[\\.、．:：]\\s*$"
        guard let re = try? NSRegularExpression(pattern: p),
              let m = re.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)),
              m.numberOfRanges >= 2 else { return nil }
        let ns = line as NSString
        return (ns.substring(with: m.range(at: 1)).uppercased(), "")
    }

    /// 标准答案归一：单选/多选转选项字母；判断转 true/false；其余去首尾空白。
    static func canonicalAnswer(type: String, raw: String, options: [String]) -> String {
        let a = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if type == "single" || type == "multi" {
            if options.isEmpty { return a }
            var letters = DedupCheck.normalizedAnswerLetters(a)
            // 答案写成选项文本时反查
            if letters.isEmpty {
                let na = DedupCheck.normalizeText(a)
                for (i, o) in options.enumerated() where i < Grader.letters.count {
                    if DedupCheck.normalizeText(DedupCheck.stripOptionPrefix(o)) == na { letters.append(Grader.letters[i]) }
                }
            }
            guard !letters.isEmpty else { return a }
            if type == "single" { return String(letters.prefix(1)) }
            return String(Set(letters).sorted())
        }
        if type == "judge" {
            let low = DedupCheck.halfWidth(a).lowercased().trimmingCharacters(in: .whitespaces)
            switch low {
            case "对", "正确", "true", "t", "√", "a", "1", "yes": return "true"
            case "错", "错误", "false", "f", "×", "x", "b", "0", "no": return "false"
            default: return a
            }
        }
        return a
    }

    /// 草稿 → 正式 Question。
    static func makeQuestion(from draft: ImportQuestionDraft) -> (Question?, [String]) {
        var warnings = draft.warnings
        let stem = draft.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty else { return (nil, warnings + ["缺少题干，已跳过"]) }
        let typeRaw = draft.type.lowercased()
        let type: QType
        var opts = draft.options.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if typeRaw == "judge" { opts = [] }
        // 只保留选择题选项，避免非选择题残留旧选项（182）。
        let parsedType = QType.parse(typeRaw)
        if let pt = parsedType, pt != .single, pt != .multi { opts = [] }
        if let parsed = QType.parse(typeRaw) { type = parsed }
        else {
            let letters = DedupCheck.normalizedAnswerLetters(draft.answer)
            type = opts.isEmpty ? .shortAnswer : (letters.count > 1 ? .multi : .single)
            warnings.append("未能确定题型，已推断为" + type.label)
        }
        let ansRaw = draft.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = canonicalAnswer(type: type.rawValue, raw: ansRaw, options: opts)
        if answer.isEmpty {
            warnings.append("缺少答案，导入后需补全")
        }
        let safeScore = (draft.score.isFinite && draft.score > 0 && draft.score <= 100_000) ? draft.score : 5
        var q = Question(type: type, question: stem, options: opts, answer: answer,
                         score: safeScore,
                         explanation: draft.explanation, tags: draft.tags.filter { !$0.isEmpty })
        q.id = "q-" + UUID().uuidString
        return (q, warnings)
    }
}
