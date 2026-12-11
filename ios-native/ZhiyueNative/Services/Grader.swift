import Foundation

/// 一道题的判分结果。correct 为 nil 表示待人工批阅。
struct GradeResult: Codable, Sendable {
    var full: Double = 0
    var got: Double = 0
    var correct: Bool? = false
    /// 命中率（got / full）：关键词题按它给分，AI 复核也用它算比例。
    var ratio: Double = 0
    var needManual = false
    var partial = false
    var userDisplay = ""
    var answerDisplay = ""
    var note = ""
    var matched: [String] = []
    var missing: [String] = []
}

/// 本地判分器。
///
/// 规则与网页版保持一致：选项字母归一（字母 / 选项文本 / 带前缀的文本都能认）、
/// 填空多空多备选、简答与编程按关键词命中率给分。
struct Grader {
    var g: GradingCfg

    /// 选项字母表：A、B、C…
    static let letters: [Character] = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")

    init(_ cfg: GradingCfg = GradingCfg()) {
        g = cfg
    }

    /// 分数按 0.5 取整。
    func round05(_ v: Double) -> Double {
        (v * 2).rounded() / 2
    }

    // MARK: - 文本归一

    /// 全角转半角（含全角空格）。
    func fullWidthToHalf(_ s: String) -> String {
        var out = ""
        for u in s.unicodeScalars {
            if u.value >= 0xFF01 && u.value <= 0xFF5E, let scalar = Unicode.Scalar(u.value - 0xFEE0) {
                out.unicodeScalars.append(scalar)
            } else if u.value == 0x3000 {
                out.append(" ")
            } else {
                out.unicodeScalars.append(u)
            }
        }
        return out
    }

    /// 填空答案归一：全角、中文标点、空格、大小写都可配置。
    func normFillText(_ raw: String) -> String {
        var t = raw
        if g.fillFullWidth { t = fullWidthToHalf(t) }
        let map: [Character: Character] = [
            "，": ",", "。": ".", "；": ";", "：": ":", "！": "!", "？": "?",
            "（": "(", "）": ")", "《": "<", "》": ">", "【": "[", "】": "]",
            "“": "\"", "”": "\"", "‘": "'", "’": "'", "、": ","
        ]
        t = String(t.map { map[$0] ?? $0 })
        if g.fillIgnoreSpace {
            t = String(t.filter { !$0.isWhitespace })
        } else {
            t = t.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        if g.fillIgnoreCase { t = t.lowercased() }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 宽松归一：只留字母数字与汉字，用来比对选项文本。
    func normFillLite(_ raw: String) -> String {
        let drop = Set<Character>(" \u{3000}。，、；：！？“”‘’（）().".map { $0 })
        return String(raw.lowercased().filter { !drop.contains($0) })
    }

    /// 去掉选项前缀："A. 甲" / "(A)" → "甲"。
    func stripOptPrefix(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count >= 3, t.hasPrefix("("), t.hasSuffix(")") {
            let inner = String(t.dropFirst().dropLast())
            if inner.count <= 2 { t = inner }
        }
        let punc: Set<Character> = [".", "、", "．", ")", "）", ":", "：", "】"]
        let chars = Array(t)
        if chars.count >= 2, chars[0].isLetter, chars[0].isASCII, punc.contains(chars[1]) {
            t = String(chars.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        return t
    }

    // MARK: - 关键词

    /// 把参考答案拆成关键词：pipe 只认竖线，sentence 只认分号换行，auto 先竖线分号顿号再逗号。
    func splitKeywords(_ raw: String) -> [String] {
        func parts(_ seps: Set<Character>) -> [String] {
            raw.split(whereSeparator: { seps.contains($0) })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        if g.keywordSplit == "pipe" { return parts(["|", "｜"]) }
        if g.keywordSplit == "sentence" { return parts([";", "；", "\n"]) }
        var p = parts(["|", "｜", ";", "；", "、", "\n"])
        if p.count <= 1 { p = parts([",", "，"]) }
        if p.isEmpty {
            let whole = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return whole.isEmpty ? [] : [whole]
        }
        return p
    }

    // MARK: - 选项字母

    /// 把「ABD」「A,B,D」「甲;乙」这类写法统一成排序后的字母串。
    func letters(raw: String, options: [String]) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "" }
        let pureLetters = !s.isEmpty && s.allSatisfy { $0.isLetter && $0.isASCII }
        let seps = Set<Character>(" ,，、;；|/\n".map { $0 })
        let letterLike = !s.isEmpty && s.allSatisfy { c in
            (c.isLetter && c.isASCII) || seps.contains(c)
        }

        if pureLetters || letterLike {
            let picked = Array(Set(s.uppercased().filter { $0.isLetter && $0.isASCII })).sorted()
            if options.isEmpty { return String(picked) }
            if pureLetters {
                // 整串正好是某个选项的文本：按内容反查字母。
                if let idx = options.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).lowercased() == s.lowercased() }),
                   idx < Grader.letters.count {
                    return String(Grader.letters[idx])
                }
            }
            let valid = picked.allSatisfy { c in
                guard let idx = Grader.letters.firstIndex(of: c) else { return false }
                return idx < options.count
            }
            return (!picked.isEmpty && valid) ? String(picked) : ""
        }

        if options.isEmpty { return "" }
        let chunks = s.split(whereSeparator: { ",，、;；|\n".contains($0) })
            .map { stripOptPrefix(String($0)) }
        var out: [Character] = []
        for p in chunks {
            var idx = options.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == p })
            if idx == nil {
                let np = normFillLite(p)
                idx = options.firstIndex(where: { normFillLite($0) == np })
            }
            if idx == nil {
                // 仍然认不出：按包含关系取最长的那个选项。
                let np = normFillLite(p)
                var best: Int? = nil
                var bestLen = 0
                if !np.isEmpty {
                    for (oi, o) in options.enumerated() {
                        let no = normFillLite(o)
                        if no.isEmpty { continue }
                        if no.contains(np) || np.contains(no) {
                            let len = min(no.count, np.count)
                            if len > bestLen { bestLen = len; best = oi }
                        }
                    }
                }
                idx = best
            }
            if let i = idx, i < Grader.letters.count { out.append(Grader.letters[i]) }
        }
        return String(Array(Set(out)).sorted())
    }

    // MARK: - 判断题

    /// 判断题归一：true/false、对/错、√/×、A/B 都认；认不出返回 nil。
    func normJudge(_ raw: String, _ acceptAB: Bool) -> Bool? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        let chars = Array(s)
        if chars.count >= 2, "AaBb".contains(chars[0]), ".、．:：)）".contains(chars[1]) {
            s = String(chars.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        while let last = s.last, "。.!！ ".contains(last) { s.removeLast() }
        if s.isEmpty { return nil }
        let t = s.lowercased()
        let yes = ["true", "t", "1", "yes", "y", "对", "正确", "√", "是", "right", "ok", "对的", "是正确"]
        let no = ["false", "f", "0", "no", "n", "错", "错误", "×", "✗", "✘", "否", "不正确", "不对", "x"]
        if yes.contains(t) || yes.contains(s) { return true }
        if no.contains(t) || no.contains(s) { return false }
        if acceptAB, s == "A" || s == "a" { return true }
        if acceptAB, s == "B" || s == "b" { return false }
        return nil
    }

    // MARK: - 展示答案

    /// 给人看的参考答案：判断题写「正确 / 错误」，填空题把多空多备选展开。
    func displayAnswer(_ q: Question) -> String {
        if q.type == .judge {
            guard let b = normJudge(q.answer, true) else { return q.answer }
            return b ? "正确" : "错误"
        }
        if q.type == .fill {
            return q.answer.components(separatedBy: "||")
                .map { $0.components(separatedBy: "|").joined(separator: " 或 ") }
                .joined(separator: " ／ ")
        }
        return q.answer
    }

    // MARK: - 主判分

    func grade(_ q: Question, _ rawAnswer: String) -> GradeResult {
        var r = GradeResult()
        r.full = q.score > 0 ? q.score : 5
        r.answerDisplay = displayAnswer(q)

        let answered: Bool
        if q.type == .fill {
            answered = rawAnswer.components(separatedBy: "||").contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        } else {
            answered = !rawAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        if !answered {
            r.userDisplay = "（未作答）"
            r.note = "未作答"
            if q.type == .shortAnswer && g.shortMode == "manual" {
                r.needManual = true
                r.correct = nil
            }
            return r
        }

        switch q.type {
        case .single:
            let ua = letters(raw: rawAnswer, options: q.options)
            let ca = letters(raw: q.answer, options: q.options)
            r.userDisplay = ua.isEmpty ? rawAnswer : ua
            r.answerDisplay = ca.isEmpty ? q.answer : ca
            r.correct = !ua.isEmpty && ua == ca
            if r.correct == true { r.got = r.full; r.ratio = 1 }

        case .multi:
            let ua = letters(raw: rawAnswer, options: q.options)
            let ca = letters(raw: q.answer, options: q.options)
            let uChars = Array(ua)
            let cChars = Array(ca)
            r.userDisplay = ua.isEmpty ? rawAnswer : ua
            r.answerDisplay = ca.isEmpty ? q.answer : ca
            let allRight = uChars.allSatisfy { cChars.contains($0) }
            if !uChars.isEmpty && uChars.count == cChars.count && allRight {
                r.correct = true
                r.got = r.full
                r.ratio = 1
            } else if g.multiPartialScore && !uChars.isEmpty && allRight {
                r.correct = false
                r.partial = true
                r.ratio = 0.5
                r.got = round05(r.full / 2)
                r.note = "漏选，得一半分（可在设置中关闭）"
            } else {
                r.correct = false
                r.got = 0
                r.ratio = 0
                r.missing = cChars.filter { !uChars.contains($0) }.map { String($0) }
                let hasWrong = uChars.contains { !cChars.contains($0) }
                r.note = hasWrong ? "含错选" : "漏选"
            }

        case .judge:
            let ua = normJudge(rawAnswer, g.judgeAcceptAB)
            let ca = normJudge(q.answer, g.judgeAcceptAB)
            r.userDisplay = ua == nil ? rawAnswer : (ua! ? "正确" : "错误")
            r.answerDisplay = ca == nil ? q.answer : (ca! ? "正确" : "错误")
            r.correct = (ua != nil && ca != nil && ua == ca)
            if r.correct == true { r.got = r.full; r.ratio = 1 }

        case .fill:
            let blanks = q.answer.components(separatedBy: "||")
            let uArr = rawAnswer.components(separatedBy: "||")
            r.userDisplay = uArr.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ／ ")
            if r.userDisplay.isEmpty { r.userDisplay = "（未作答）" }
            r.answerDisplay = blanks
                .map { $0.components(separatedBy: "|").joined(separator: " 或 ") }
                .joined(separator: " ／ ")
            var hit = 0
            for (i, b) in blanks.enumerated() {
                let alts = b.components(separatedBy: "|").map { normFillText($0) }.filter { !$0.isEmpty }
                let u = normFillText(i < uArr.count ? uArr[i] : "")
                var ok = !u.isEmpty && alts.contains(u)
                if !ok && g.fillLoose && !u.isEmpty {
                    ok = alts.contains { a in a.count >= 2 && (u.contains(a) || a.contains(u)) }
                }
                if ok { hit += 1 }
            }
            r.ratio = blanks.isEmpty ? 0 : Double(hit) / Double(blanks.count)
            r.correct = hit == blanks.count
            if r.correct == true {
                r.got = r.full
            } else {
                r.got = g.fillPartialScore ? round05(r.full * r.ratio) : 0
            }
            if r.correct != true && hit > 0 {
                r.note = "答对 " + String(hit) + "/" + String(blanks.count) + " 空"
            }

        case .shortAnswer, .programming:
            let text = rawAnswer
            r.userDisplay = text
            r.answerDisplay = q.answer
            let kws = splitKeywords(q.answer)
            let low = text.lowercased()
            let matched = kws.filter { !$0.isEmpty && low.contains($0.lowercased()) }
            r.matched = matched
            r.missing = kws.filter { !matched.contains($0) }
            if g.shortMode == "manual" {
                r.needManual = true
                r.correct = nil
                r.got = 0
                r.ratio = 0
                r.note = q.type == .programming ? "编程题待人工批阅" : "简答题待人工批阅"
                return r
            }
            r.ratio = kws.isEmpty ? 0 : Double(matched.count) / Double(kws.count)
            if g.shortGiveMode == "threshold" {
                r.got = (r.ratio * 100 >= g.shortPassRatio) ? r.full : 0
            } else {
                r.got = round05(r.full * r.ratio)
            }
            r.correct = r.got >= r.full * 0.6
            r.note = kws.isEmpty ? "" : ("命中关键词 " + String(matched.count) + "/" + String(kws.count))
        }
        return r
    }
}
