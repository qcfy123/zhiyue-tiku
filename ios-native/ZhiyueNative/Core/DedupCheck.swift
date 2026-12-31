import Foundation

/// 题目去重与数据检查：两端共用同一套归一化、相似度与检查规则。
enum DedupCheck {

    static let allowedTags: Set<String> = [
        "br", "b", "strong", "i", "em", "u", "s", "sub", "sup", "small", "span", "p", "div",
        "img", "code", "pre", "hr", "ul", "ol", "li", "table", "thead", "tbody", "tr", "td", "th",
        "math", "mi", "mn", "mo", "msup", "msub", "mfrac", "msqrt", "mrow", "annotation", "semantics", "mtext"
    ]

    static let punctuationSet: Set<Character> = Set(".,;:!?，。；：！？、（）()【】[]《》<>{}「」『』“”‘’\"'".map { $0 })
    static let answerSeparators: Set<Character> = Set("|,，、/;；".map { $0 })

    // MARK: - 归一化

    static func halfWidth(_ s: String) -> String {
        var out = ""
        for u in s.unicodeScalars {
            if u.value >= 0xFF01 && u.value <= 0xFF5E, let c = Unicode.Scalar(u.value - 0xFEE0) {
                out.unicodeScalars.append(c)
            } else if u.value == 0x3000 {
                out.append(" ")
            } else {
                out.unicodeScalars.append(u)
            }
        }
        return out
    }

    private static func stripLeadingNumber(_ s: String) -> String {
        let chars = Array(s)
        var i = 0
        if i < chars.count, chars[i] == "第" { i += 1 }
        let start = i
        while i < chars.count, (chars[i].isNumber || "一二三四五六七八九十".contains(chars[i])) { i += 1 }
        if i > start, i < chars.count, ".、．)）题".contains(chars[i]) {
            i += 1
            while i < chars.count, chars[i] == " " { i += 1 }
            return String(chars[i...])
        }
        return s
    }

    static func normalizeText(_ raw: String, stripNumber: Bool = false) -> String {
        var s = halfWidth(raw).lowercased()
        if stripNumber { s = stripLeadingNumber(s) }
        var out = ""
        for ch in s where !ch.isWhitespace && !punctuationSet.contains(ch) {
            out.append(ch)
        }
        return out
    }

    static func normalizeStem(_ raw: String) -> String {
        normalizeText(raw, stripNumber: true)
    }

    static func stripOptionPrefix(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(s)
        if chars.count >= 3, "（(".contains(chars[0]), ")）".contains(chars[2]),
           chars[1].isASCII, chars[1].isLetter || chars[1].isNumber {
            s = String(chars[3...]).trimmingCharacters(in: .whitespaces)
        } else if chars.count >= 2, chars[0].isASCII, chars[0].isLetter || chars[0].isNumber,
                  ".、．:：)）".contains(chars[1]) {
            s = String(chars[2...]).trimmingCharacters(in: .whitespaces)
        }
        return s
    }

    static func normalizeOptions(_ options: [String]) -> String {
        options.map { normalizeText(stripOptionPrefix($0)) }.joined(separator: "|")
    }

    static func normalizeAnswer(_ answer: String, type: QType) -> String {
        let s = halfWidth(answer).lowercased()
        var out: [Character] = []
        for ch in s where !ch.isWhitespace && !answerSeparators.contains(ch) { out.append(ch) }
        if type == .multi { out.sort() }
        return String(out)
    }

    static func bigrams(_ s: String) -> Set<String> {
        let chars = Array(s)
        guard chars.count >= 2 else { return s.isEmpty ? [] : [s] }
        var set = Set<String>()
        for i in 0..<(chars.count - 1) {
            set.insert(String(chars[i..<(i + 2)]))
        }
        return set
    }

    static func dice(_ a: Set<String>, _ b: Set<String>) -> Double {
        if a.isEmpty && b.isEmpty { return 1.0 }
        if a.isEmpty || b.isEmpty { return 0.0 }
        let inter = a.intersection(b).count
        return Double(2 * inter) / Double(a.count + b.count)
    }

    // MARK: - 题目去重

    private struct Entry {
        let ref: String
        let paperId: String
        let paperTitle: String
        let question: Question
        let stem: String
        let stemBigrams: Set<String>
        let optionsNorm: String
        let optionsBigrams: Set<String>
        let answerNorm: String
        let type: String
        let exactKey: String
    }

    static func findDuplicates(papers: [Paper]) -> [DedupGroup] {
        var entries: [Entry] = []
        for p in papers {
            for q in p.questions {
                let stem = normalizeStem(q.question)
                let opts = normalizeOptions(q.options)
                let ans = normalizeAnswer(q.answer, type: q.type)
                let type = q.type.rawValue
                let exactKey = stem + "\u{1}" + type + "\u{1}" + opts + "\u{1}" + ans
                entries.append(Entry(ref: QuestionRef.make(p.id, q.id), paperId: p.id, paperTitle: p.title,
                                     question: q, stem: stem, stemBigrams: bigrams(stem),
                                     optionsNorm: opts, optionsBigrams: bigrams(opts),
                                     answerNorm: ans, type: type, exactKey: exactKey))
            }
        }
        guard entries.count >= 2 else { return [] }

        // 完全重复并查集
        var parent = Array(0..<entries.count)
        func find(_ x: Int) -> Int {
            var x = x
            while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }
            return x
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[max(ra, rb)] = min(ra, rb) }
        }
        var exactBuckets: [String: [Int]] = [:]
        for (i, e) in entries.enumerated() { exactBuckets[e.exactKey, default: []].append(i) }
        for (_, list) in exactBuckets where list.count > 1 {
            for i in 1..<list.count { union(list[0], list[i]) }
        }
        var exactRoots: [Int: [Int]] = [:]
        for i in 0..<entries.count {
            let e = entries[i]
            if e.stem.isEmpty && e.optionsNorm.isEmpty && e.answerNorm.isEmpty { continue }
            let r = find(i)
            exactRoots[r, default: []].append(i)
        }
        var groups: [(level: String, similarity: Double, reason: [String], items: [DedupItem])] = []
        var inExactGroup = Set<Int>()
        for (_, list) in exactRoots where list.count > 1 {
            let items = list.map { item($0, entries) }.sorted { $0.ref < $1.ref }
            groups.append(("exact", 1.0,
                           ["question_text_identical", "options_identical", "answer_identical", "type_identical"],
                           items))
            for i in list { inExactGroup.insert(i) }
        }

        // 每个题目所属的完全重复组代表（非完全重复题代表为自身）
        var groupRoot = [Int](repeating: 0, count: entries.count)
        for i in 0..<entries.count { groupRoot[i] = find(i) }

        // 相似候选：bigram 倒排 + 稀有词优先 + 每题目候选上限。
        // F-055：不再直接丢弃高频 bigram（超过 200 题的常见组合），改为按 posting 频率从稀有到常见检索，
        // 保证相似题（共享稀有 bigram）一定进入候选；候选达到上限即止，避免 O(n²) 失控。
        var postings: [String: [Int]] = [:]
        for (i, e) in entries.enumerated() {
            for bg in e.stemBigrams { postings[bg, default: []].append(i) }
        }
        let maxCandidatesPerEntry = 512
        var pairSet = Set<String>()
        var pairs: [(Int, Int)] = []
        for i in 0..<entries.count {
            var cand = Set<Int>()
            let ordered = entries[i].stemBigrams.sorted { a, b in
                let ca = postings[a]?.count ?? 0, cb = postings[b]?.count ?? 0
                return ca != cb ? ca < cb : a < b
            }
            search: for bg in ordered {
                guard let list = postings[bg], !list.isEmpty else { continue }
                for j in list where j != i && groupRoot[j] != groupRoot[i] {
                    cand.insert(j)
                    if cand.count >= maxCandidatesPerEntry { break search }
                }
            }
            for j in cand.sorted() {
                let a = min(i, j), b = max(i, j)
                let key = String(a) + "|" + String(b)
                if pairSet.insert(key).inserted { pairs.append((a, b)) }
            }
        }
        pairs.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        var seenGroupPairs = Set<String>()
        for (i, j) in pairs {
            let a = entries[i], b = entries[j]
            if a.exactKey == b.exactKey { continue }
            let ga = groupRoot[i], gb = groupRoot[j]
            if ga == gb { continue }
            let gkey = ga < gb ? String(ga) + "|" + String(gb) : String(gb) + "|" + String(ga)
            if !seenGroupPairs.insert(gkey).inserted { continue }
            // 两道空题不提示重复
            if a.stem.isEmpty && b.stem.isEmpty { continue }
            let stemDice = dice(a.stemBigrams, b.stemBigrams)
            let optDice = dice(a.optionsBigrams, b.optionsBigrams)
            let answerEq = a.answerNorm == b.answerNorm
            let typeEq = a.type == b.type
            var level = ""
            var sim = stemDice
            var reason: [String] = []
            if stemDice >= 0.85 && optDice >= 0.75 && answerEq && typeEq {
                level = "high"
                sim = (stemDice * 0.6 + optDice * 0.4)
                reason = ["question_text_similar", "options_similar", "answer_identical", "type_identical"]
            } else if stemDice >= 0.72 {
                level = "related"
                sim = stemDice
                reason.append("question_text_similar")
                if optDice >= 0.75 { reason.append("options_similar") }
                if answerEq { reason.append("answer_identical") }
                if typeEq { reason.append("type_identical") }
            } else {
                continue
            }
            let items = [item(i, entries), item(j, entries)].sorted { $0.ref < $1.ref }
            groups.append((level, (sim * 1_000_000).rounded() / 1_000_000, reason, items))
        }
        let rank: [String: Int] = ["exact": 0, "high": 1, "related": 2]
        groups.sort { a, b in
            let ra = rank[a.level] ?? 9, rb = rank[b.level] ?? 9
            if ra != rb { return ra < rb }
            if a.similarity != b.similarity { return a.similarity > b.similarity }
            return (a.items.first?.ref ?? "") < (b.items.first?.ref ?? "")
        }
        return groups.enumerated().map { idx, g in
            DedupGroup(id: "dup-" + String(format: "%03d", idx + 1), items: g.items,
                       similarity: g.similarity, level: g.level, reason: g.reason, status: "pending")
        }
    }

    private static func item(_ index: Int, _ entries: [Entry]) -> DedupItem {
        let e = entries[index]
        return DedupItem(ref: e.ref, paperId: e.paperId, paperTitle: e.paperTitle,
                         questionPreview: String(e.question.question.prefix(60)), question: e.question)
    }

    // MARK: - 数据检查

    static func assetRefs(in text: String) -> [String] {
        var out: [String] = []
        var rest = text
        while let r = rest.range(of: "asset://") {
            rest = String(rest[r.upperBound...])
            var id = ""
            for ch in rest {
                if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" { id.append(ch) } else { break }
            }
            if !id.isEmpty && !out.contains(id) { out.append(id) }
        }
        return out
    }

    static func unknownMarkupTags(in text: String) -> [String] {
        var out: [String] = []
        var rest = text
        while let r = rest.range(of: "<") {
            rest = String(rest[r.upperBound...])
            if rest.hasPrefix("/") { rest.removeFirst() }
            var tag = ""
            for ch in rest {
                if ch.isLetter || ch.isNumber || ch == "-" { tag.append(ch) } else { break }
            }
            let low = tag.lowercased()
            if !low.isEmpty && !allowedTags.contains(low) && !out.contains(low) { out.append(low) }
        }
        return out
    }

    static func isInvalidTag(_ tag: String) -> Bool {
        let t = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.count > 30 { return true }
        return t.contains("<") || t.contains(">") || t.contains("\n") || t.contains("\r")
    }

    static func normalizedAnswerLetters(_ answer: String) -> [Character] {
        var out: [Character] = []
        for ch in halfWidth(answer).uppercased() where ch.isASCII && ch.isLetter {
            if !out.contains(ch) { out.append(ch) }
        }
        return out
    }

    static func check(papers: [Paper], wrong: [WrongItem], records: [ExamRecord], study: StudyData,
                      knowledge: KnowledgeData, merges: [String: QuestionMerge], assets: AssetIndex,
                      missingAssetFiles: Set<String>) -> DataCheckReport {
        var issues: [DataIssue] = []
        var seq = 0
        func add(_ code: String, _ severity: String, _ message: String, paper: Paper? = nil,
                 ref: String = "", qid: String = "", fixable: Bool = false, assetId: String = "") {
            seq += 1
            issues.append(DataIssue(id: code + "#" + String(seq), code: code, severity: severity,
                                    message: message, paperId: paper?.id ?? "", paperTitle: paper?.title ?? "",
                                    questionRef: ref, questionId: qid, autoFixable: fixable, assetId: assetId))
        }
        // 试卷 ID 重复
        var paperCount: [String: Int] = [:]
        for p in papers { paperCount[p.id, default: 0] += 1 }
        for p in papers where (paperCount[p.id] ?? 0) > 1 {
            add("duplicate_paper_id", "error", "试卷 ID 重复：" + p.id, paper: p)
        }
        var existingRefs = Set<String>()
        for p in papers { for q in p.questions { existingRefs.insert(QuestionRef.make(p.id, q.id)) } }
        let assetIds = Set(assets.items.map { $0.assetId })
        var referencedAssets = Set<String>()

        for p in papers {
            var qidCount: [String: Int] = [:]
            for q in p.questions { qidCount[q.id, default: 0] += 1 }
            var qidSeen = Set<String>()
            for q in p.questions {
                let ref = QuestionRef.make(p.id, q.id)
                let dupQid = (qidCount[q.id] ?? 0) > 1
                if dupQid && qidSeen.contains(q.id) {
                    add("duplicate_question_id", "error", "同试卷题号重复：" + q.id, paper: p, ref: ref, qid: q.id)
                }
                qidSeen.insert(q.id)
                if q.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    add("missing_question", "error", "题目缺少题干（题号 " + q.id + "）", paper: p, ref: ref, qid: q.id)
                }
                let ans = q.answer.trimmingCharacters(in: .whitespacesAndNewlines)
                if ans.isEmpty {
                    add("missing_answer", "error", "题目缺少答案（题号 " + q.id + "）", paper: p, ref: ref, qid: q.id)
                } else if q.type == .single || q.type == .multi {
                    let letters = normalizedAnswerLetters(ans)
                    let n = q.options.count
                    if letters.isEmpty {
                        add("answer_type_mismatch", "error", "选择题答案不是有效选项字母", paper: p, ref: ref, qid: q.id, fixable: true)
                    } else {
                        let bad = letters.contains { Int($0.asciiValue ?? 65) - 65 >= n }
                        if bad {
                            let code = q.type == .single ? "single_answer_out_of_range" : "multi_answer_out_of_range"
                            add(code, "error", "答案超出选项范围（共 " + String(n) + " 个选项）", paper: p, ref: ref, qid: q.id, fixable: true)
                        }
                        if q.type == .single && letters.count > 1 {
                            add("answer_type_mismatch", "error", "单选题答案包含多个字母", paper: p, ref: ref, qid: q.id, fixable: true)
                        }
                    }
                } else if q.type == .judge {
                    let valid: Set<String> = ["true", "false", "a", "b", "t", "f", "1", "0", "对", "错", "正确", "错误", "√", "×"]
                    if !valid.contains(halfWidth(ans).lowercased()) {
                        add("answer_type_mismatch", "error", "判断题答案格式无法识别：" + ans, paper: p, ref: ref, qid: q.id)
                    }
                }
                if q.score <= 0 {
                    add("score_invalid", "warning", "分值 ≤ 0，应为正数", paper: p, ref: ref, qid: q.id, fixable: true)
                }
                for tag in q.tags where isInvalidTag(tag) {
                    add("invalid_tag", "warning", "标签格式异常：" + tag, paper: p, ref: ref, qid: q.id, fixable: true)
                }
                let text = q.question + "\n" + q.explanation
                for aid in assetRefs(in: text) {
                    referencedAssets.insert(aid)
                    if !assetIds.contains(aid) || missingAssetFiles.contains(aid) {
                        add("missing_asset", "error", "题目引用的图片资源缺失：" + aid, paper: p, ref: ref, qid: q.id, assetId: aid)
                    }
                }
                let badTags = unknownMarkupTags(in: text)
                if !badTags.isEmpty {
                    add("unknown_markup", "warning", "包含无法识别的标记：<" + badTags.joined(separator: "> <") + ">", paper: p, ref: ref, qid: q.id)
                }
            }
        }
        for w in wrong {
            let text = w.question.question + "\n" + w.question.explanation
            for aid in assetRefs(in: text) {
                referencedAssets.insert(aid)
                if !assetIds.contains(aid) || missingAssetFiles.contains(aid) {
                    add("missing_asset", "error", "错题引用的图片资源缺失：" + aid, ref: QuestionRef.make(w.paperId, w.question.id), assetId: aid)
                }
            }
        }
        for r in records {
            for it in r.items {
                for aid in assetRefs(in: it.question + "\n" + it.explanation) {
                    referencedAssets.insert(aid)
                    if !assetIds.contains(aid) || missingAssetFiles.contains(aid) {
                        add("missing_asset", "error", "答题记录引用的图片资源缺失：" + aid, ref: QuestionRef.make(r.paperId, it.id), assetId: aid)
                    }
                }
            }
        }
        for a in assets.items {
            if missingAssetFiles.contains(a.assetId) {
                add("missing_asset", "error", "资源文件磁盘缺失：" + a.assetId + "（" + a.path + "）", assetId: a.assetId)
            }
            if !referencedAssets.contains(a.assetId) {
                add("orphan_asset", "warning", "资源未被任何题目或错题引用：" + a.assetId, fixable: true, assetId: a.assetId)
            }
        }
        // 学习数据悬空引用
        for ref in study.userQuestionStates.keys where !existingRefs.contains(RefMerge.resolve(ref, merges)) {
            add("dangling_study_ref", "warning", "收藏/笔记/难度引用了不存在的题目：" + ref, ref: ref, fixable: true)
        }
        for item in study.collectionItems.values where item.deletedAt == nil {
            if !existingRefs.contains(RefMerge.resolve(item.questionRef, merges)) {
                add("dangling_study_ref", "warning", "专题成员引用了不存在的题目：" + item.questionRef, ref: item.questionRef, fixable: true)
            }
        }
        for ref in study.reviewStates.keys where !existingRefs.contains(RefMerge.resolve(ref, merges)) {
            add("dangling_review_ref", "warning", "复习状态引用了不存在的题目：" + ref, ref: ref, fixable: true)
        }
        var eventRefs = Set<String>()
        for e in study.reviewEvents {
            if !existingRefs.contains(RefMerge.resolve(e.questionRef, merges)) { eventRefs.insert(e.questionRef) }
        }
        for ref in eventRefs.sorted() {
            add("dangling_review_ref", "warning", "复习事件引用了不存在的题目：" + ref, ref: ref, fixable: true)
        }
        for (ref, link) in knowledge.links where !link.knowledgePointIds.isEmpty {
            if !existingRefs.contains(RefMerge.resolve(ref, merges)) {
                add("dangling_study_ref", "warning", "知识点关联引用了不存在的题目：" + ref, ref: ref, fixable: true)
            }
        }
        let sevRank: [String: Int] = ["error": 0, "warning": 1, "info": 2]
        issues.sort {
            let a = sevRank[$0.severity] ?? 9, b = sevRank[$1.severity] ?? 9
            if a != b { return a < b }
            if $0.code != $1.code { return $0.code < $1.code }
            return $0.id < $1.id
        }
        return DataCheckReport(issues: issues)
    }
}
