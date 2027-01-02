import Foundation

// MARK: - 云端文件结构（与网页版共用同一套布局）

/// meta.json：云端概览。
private struct CloudMeta: Codable {
    var app = "zhiyue-tiku"
    var version = 2
    var updatedAt = Clock.iso()
    var papers = 0
    var wrong = 0
    var records = 0
    var chats = 0
    var attempts = 0
}

/// papers/index.json 的目录项：缺字段不能让整份 index 解析失败（网页版 / 旧客户端可能少写字段）。
private struct CloudPaperIndexItem: Codable {
    var id: String
    var title: String
    var questions: Int
    var updatedAt: String

    init(id: String, title: String, questions: Int, updatedAt: String) {
        self.id = id
        self.title = title
        self.questions = questions
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey { case id, title, questions, updatedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenient("id", "")
        title = c.lenient("title", "")
        questions = c.lenientInt("questions", 0)
        updatedAt = c.lenient("updatedAt", "")
    }
}

private struct CloudWrongBookOut: Codable {
    var updatedAt: String
    var items: [WrongItem]
}

private struct CloudWrongBookIn: Codable {
    var updatedAt: String?
    var items: [WrongItem]

    enum CodingKeys: String, CodingKey { case updatedAt, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        updatedAt = c.lenient("updatedAt", "")
        items = c.lenient("items", [WrongItem]())
    }
}

private struct CloudWrongByType: Codable {
    var type: String
    var items: [WrongItem]
}

enum CloudError: LocalizedError {
    case disabled
    case encodeFailed(String)

    var errorDescription: String? {
        switch self {
        case .disabled: return "云同步未启用，请先在设置里打开「启用云同步」"
        case .encodeFailed(let what): return "数据编码失败，已中止上传：" + what
        }
    }
}

/// WebDAV 同步：上传整棵树、下载合并、连通性自检。
extension AppStore {

    var dav: WebDAVClient { WebDAVClient(settings.sync, password: SecretStore.webdavPassword) }

    private func prettyJSON<T: Encodable>(_ v: T, label: String) throws -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            let d = try e.encode(v)
            guard let s = String(data: d, encoding: .utf8) else { throw CloudError.encodeFailed(label) }
            return s
        } catch let err as CloudError {
            throw err
        } catch {
            throw CloudError.encodeFailed(label)
        }
    }

    /// 云端要写的全部文件（相对路径 → JSON 文本）。任一编码失败直接抛错，绝不上传空串覆盖云端（A32）。
    func cloudTree() throws -> [(String, String)] {
        var out: [(String, String)] = []
        var meta = CloudMeta()
        meta.papers = papers.count
        meta.wrong = wrong.count
        meta.records = records.count
        meta.chats = chats.count
        meta.attempts = attempts.count
        let safePapers = papers.filter { Paper.isValidID($0.id) }
        for p in safePapers {
            out.append(("papers/" + p.id + ".json", try prettyJSON(p, label: "paper " + p.id)))
        }
        let idx = safePapers.map {
            CloudPaperIndexItem(id: $0.id, title: $0.title, questions: $0.questions.count, updatedAt: $0.updatedAt)
        }
        out.append(("papers/index.json", try prettyJSON(idx, label: "papers/index.json")))
        out.append(("wrong/wrong-book.json", try prettyJSON(CloudWrongBookOut(updatedAt: Clock.iso(), items: wrong), label: "wrong-book")))
        var byType: [String: [WrongItem]] = [:]
        for w in wrong {
            byType[w.question.type.rawValue, default: []].append(w)
        }
        for (t, items) in byType.sorted(by: { $0.key < $1.key }) {
            out.append(("wrong/by-type/" + t + ".json",
                        try prettyJSON(CloudWrongByType(type: t, items: items), label: "wrong/by-type/" + t)))
        }
        out.append(("records/records.json", try prettyJSON(records, label: "records")))
        out.append(("chats/chats.json", try prettyJSON(chats, label: "chats")))
        out.append(("attempts/attempts.json", try prettyJSON(attempts, label: "attempts")))
        let states = study.userQuestionStates.values.sorted { $0.id < $1.id }
        out.append(("study/user-question-states.json", try prettyJSON(states, label: "user-question-states")))
        out.append(("study/collections.json", try prettyJSON(study.collections, label: "collections")))
        out.append(("study/collection-items.json",
                    try prettyJSON(study.collectionItems.values.sorted { $0.id < $1.id }, label: "collection-items")))
        out.append(("study/review-states.json",
                    try prettyJSON(study.reviewStates.values.sorted { $0.questionRef < $1.questionRef }, label: "review-states")))
        out.append(("study/review-events.json", try prettyJSON(study.reviewEvents, label: "review-events")))
        out.append(("study/daily-plan.json", try prettyJSON(study.dailyPlan, label: "daily-plan")))
        out.append(("study/daily-records.json",
                    try prettyJSON(study.dailyRecords.values.sorted { $0.date < $1.date }, label: "daily-records")))
        out.append(("study/question-merges.json",
                    try prettyJSON(questionMerges.values.sorted { $0.oldQuestionRef < $1.oldQuestionRef }, label: "question-merges")))
        out.append(("study/knowledge-points.json", try prettyJSON(knowledge.points, label: "knowledge-points")))
        out.append(("study/question-knowledge.json",
                    try prettyJSON(knowledge.links.values.sorted { $0.questionRef < $1.questionRef }, label: "question-knowledge")))
        out.append(("study/ai-analyses.json", try prettyJSON(aiAnalyses, label: "ai-analyses")))
        out.append(("study/exam-plans.json", try prettyJSON(examPlans, label: "exam-plans")))
        out.append(("study/notifications.json", try prettyJSON(notifications, label: "notifications")))
        out.append(("assets/index.json", try prettyJSON(assets, label: "assets/index")))
        // meta.json 放在最后写：前面任何文件失败都不会让云端 meta 先指向半成品。
        out.append(("meta.json", try prettyJSON(meta, label: "meta")))
        return out
    }

    /// 连通性自检：建目录 + 探测 meta.json，逐行报告。
    func syncTest() async -> String {
        guard !dataBusy else { return "另一个备份 / 同步任务正在执行，请稍后再试" }
        dataBusy = true
        busy = true
        defer { busy = false; dataBusy = false }
        var lines: [String] = []
        let cfg = settings.sync
        lines.append("① 后端：" + (cfg.provider == "webdav" ? "WebDAV" : "本机目录"))
        if cfg.provider != "webdav" {
            lines.append("本机目录：" + DataFile.directory.path)
            lines.append("数据主库：zhiyue.sqlite（SQLite，可在「文件」App → 我的 iPhone → 智阅题库 → tiku 里取；data.json 仅作导入导出与兼容交换）")
            return lines.joined(separator: "\n")
        }
        if cfg.davBase.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.append("✗ 服务器地址为空，先填 WebDAV 地址")
            return lines.joined(separator: "\n")
        }
        do {
            try await dav.ensureDirs()
            lines.append("✓ 目录已就绪：" + cfg.davRoot + "/")
            let probe = try await dav.probe()
            lines.append("✓ " + probe)
            lines.append("✓ 上传会写入 meta.json / papers/*.json / wrong/wrong-book.json / records/records.json / chats/chats.json / attempts/attempts.json / study/*.json / assets/*")
        } catch {
            lines.append("✗ " + error.localizedDescription)
            lines.append("排查：服务器地址带不带 /dav 尾；坚果云要用「应用密码」；http 明文仅支持局域网地址（IP / .local），公网请用 https")
        }
        return lines.joined(separator: "\n")
    }

    func syncUpload() async -> String {
        guard settings.sync.enabled else { return CloudError.disabled.localizedDescription }
        guard settings.sync.provider == "webdav" else { return "当前是「本机目录」后端，无需上传" }
        guard !dataBusy else { return "另一个备份 / 同步任务正在执行，请稍后再试" }
        dataBusy = true
        busy = true
        defer { busy = false; dataBusy = false }
        do {
            let client = dav
            try await client.ensureDirs()
            // 上传前先校验全部资源（F-018）：缺失/不可读/SHA 不符直接中止，绝不发布指向缺失资源的 meta 与索引
            var assetPayloads: [(meta: AssetMeta, data: Data)] = []
            var assetProblems: [String] = []
            for meta in assets.items.sorted(by: { $0.path < $1.path }) {
                guard AssetStore.isValidRelativePath(meta.path) else {
                    assetProblems.append("非法资源路径：" + meta.assetId)
                    continue
                }
                guard let d = AssetStore.read(relativePath: meta.path), !d.isEmpty else {
                    assetProblems.append("本地资源读取失败：" + meta.assetId)
                    continue
                }
                if !meta.sha256.isEmpty && HashUtil.sha256Hex(d) != meta.sha256 {
                    assetProblems.append("本地资源校验失败：" + meta.assetId)
                    continue
                }
                assetPayloads.append((meta, d))
            }
            if !assetProblems.isEmpty {
                throw CloudError.encodeFailed("资源不完整，未写入 meta 与资源索引：" + assetProblems.prefix(5).joined(separator: "；")
                    + (assetProblems.count > 5 ? " 等共 " + String(assetProblems.count) + " 项" : ""))
            }
            let tree = try cloudTree()
            var uploadedAssets = 0
            for (path, text) in tree {
                // meta.json 最后写入
                if path == "meta.json" { continue }
                try await client.put(path, text)
            }
            for pair in assetPayloads {
                try await client.putData(pair.meta.path, pair.data, contentType: pair.meta.mimeType)
                uploadedAssets += 1
            }
            if let metaIdx = tree.firstIndex(where: { $0.0 == "meta.json" }) {
                try await client.put("meta.json", tree[metaIdx].1)
            }
            settings.sync.lastUpload = Clock.iso()
            save()
            var msg = "已上传 " + String(tree.count) + " 个文件"
            msg += "：" + String(papers.count) + " 套试卷 / " + String(wrong.count) + " 条错题"
            msg += " / " + String(records.count) + " 条记录 / " + String(chats.count) + " 个会话"
            msg += " / " + String(attempts.count) + " 份进度 / " + String(study.userQuestionStates.count) + " 条学习状态"
            msg += " / " + String(study.activeCollections.count) + " 个专题 / " + String(study.reviewStates.count) + " 条复习状态"
            msg += " / " + String(uploadedAssets) + " 个资源"
            return msg
        } catch {
            return "上传失败（meta.json 未更新，重试可补齐）：" + error.localizedDescription
        }
    }

    /// 下载并合并：全部远端内容先读入内存并合并到副本，最后一次性写回；
    /// 中途任一步网络 / 解码失败都不会留下半合并的本地状态（A04）。
    func syncDownload() async -> String {
        guard settings.sync.enabled else { return CloudError.disabled.localizedDescription }
        guard settings.sync.provider == "webdav" else { return "当前是「本机目录」后端，无需下载" }
        guard !dataBusy else { return "另一个备份 / 同步任务正在执行，请稍后再试" }
        dataBusy = true
        busy = true
        defer { busy = false; dataBusy = false }
        do {
            let client = dav
            var warnings: [String] = []
            func readText(_ path: String) async throws -> String? {
                try await client.get(path)
            }
            // 关键数据文件严格解码（F-022）：解析失败/非 UTF-8 直接抛错中止整次合并，绝不留下半合并结果
            func decode<T: Decodable>(_ type: T.Type, _ path: String, _ text: String?) throws -> T? {
                guard let text, !text.isEmpty else { return nil }
                guard let d = text.data(using: .utf8) else {
                    throw NSError(domain: "CloudSync", code: 1, userInfo: [NSLocalizedDescriptionKey: path + " 不是 UTF-8，已中止本次合并"])
                }
                do { return try JSONDecoder().decode(T.self, from: d) }
                catch {
                    throw NSError(domain: "CloudSync", code: 2, userInfo: [NSLocalizedDescriptionKey: path + " 解析失败，已中止本次合并：" + error.localizedDescription])
                }
            }

            var addedP = 0, updatedP = 0, addedW = 0, updatedW = 0, addedR = 0, addedC = 0, addedA = 0

            // 试卷：先在本地副本上合并
            var workingPapers = papers
            var paperIndex: [String: Int] = [:]
            for (i, p) in workingPapers.enumerated() where paperIndex[p.id] == nil { paperIndex[p.id] = i }
            var freshPapers: [Paper] = []
            var freshPaperIndex: [String: Int] = [:]
            let idxText = try await readText("papers/index.json")
            if let list: [CloudPaperIndexItem] = try decode([CloudPaperIndexItem].self, "papers/index.json", idxText) {
                for it in list where Paper.isValidID(it.id) {
                    let pt = try await readText("papers/" + it.id + ".json")
                    guard let p: Paper = try decode(Paper.self, "papers/" + it.id + ".json", pt), p.id == it.id else { continue }
                    if let i = paperIndex[p.id] {
                        let local = Clock.date(workingPapers[i].updatedAt) ?? .distantPast
                        let remote = Clock.date(p.updatedAt) ?? .distantPast
                        if remote > local { workingPapers[i] = p; updatedP += 1 }
                    } else if let j = freshPaperIndex[p.id] {
                        let local = Clock.date(freshPapers[j].updatedAt) ?? .distantPast
                        let remote = Clock.date(p.updatedAt) ?? .distantPast
                        if remote > local { freshPapers[j] = p; updatedP += 1 }
                    } else {
                        freshPaperIndex[p.id] = freshPapers.count
                        freshPapers.append(p)
                        addedP += 1
                    }
                }
            }
            if !freshPapers.isEmpty { workingPapers.insert(contentsOf: freshPapers.reversed(), at: 0) }

            // 错题
            var workingWrong = wrong
            var wrongIndex: [String: Int] = [:]
            for (i, w) in workingWrong.enumerated() where wrongIndex[w.key] == nil { wrongIndex[w.key] = i }
            var freshWrong: [WrongItem] = []
            var freshWrongIndex: [String: Int] = [:]
            let wt = try await readText("wrong/wrong-book.json")
            if let book: CloudWrongBookIn = try decode(CloudWrongBookIn.self, "wrong/wrong-book.json", wt) {
                for w in book.items {
                    if let i = wrongIndex[w.key] {
                        let merged = Self.mergeWrong(workingWrong[i], w)
                        if merged != workingWrong[i] { workingWrong[i] = merged; updatedW += 1 }
                    } else if let j = freshWrongIndex[w.key] {
                        let merged = Self.mergeWrong(freshWrong[j], w)
                        if merged != freshWrong[j] { freshWrong[j] = merged }
                    } else {
                        freshWrongIndex[w.key] = freshWrong.count
                        freshWrong.append(w)
                        addedW += 1
                    }
                }
            }
            if !freshWrong.isEmpty { workingWrong.insert(contentsOf: freshWrong.reversed(), at: 0) }

            // 记录
            var workingRecords = records
            var recordsChanged = false
            let rt = try await readText("records/records.json")
            if let list: [ExamRecord] = try decode([ExamRecord].self, "records/records.json", rt) {
                var seen = Set(workingRecords.map(\.id))
                var fresh: [ExamRecord] = []
                for r in list where !seen.contains(r.id) { seen.insert(r.id); fresh.append(r); addedR += 1 }
                if !fresh.isEmpty {
                    workingRecords.append(contentsOf: fresh)
                    workingRecords.sort { (Clock.date($0.endAt) ?? .distantPast) > (Clock.date($1.endAt) ?? .distantPast) }
                    recordsChanged = true
                }
            }

            // AI 会话
            var workingChats = chats
            var chatsChanged = false
            let ct = try await readText("chats/chats.json")
            if let dict: [String: ChatSession] = try decode([String: ChatSession].self, "chats/chats.json", ct) {
                for (k, v) in dict {
                    if let old = workingChats[k] {
                        // 按消息并集合并（F-023）：两台设备各自追加的消息都保留，不再整份会话按 updatedAt 覆盖
                        let merged = Self.mergeChatSession(old, v)
                        if merged.turns != old.turns || merged.updatedAt != old.updatedAt
                            || merged.title != old.title || merged.archived != old.archived
                            || merged.kind != old.kind || merged.question != old.question {
                            workingChats[k] = merged
                            chatsChanged = true
                        }
                    } else {
                        workingChats[k] = v
                        addedC += 1
                        chatsChanged = true
                    }
                }
            }

            // 作答进度
            var workingAttempts = attempts
            var attemptsChanged = false
            let at = try await readText("attempts/attempts.json")
            if let dict: [String: Attempt] = try decode([String: Attempt].self, "attempts/attempts.json", at) {
                let paperIds = Set(workingPapers.map(\.id))
                for (k, v) in dict where paperIds.contains(v.paperId) {
                    if let old = workingAttempts[k] {
                        if v.savedAt > old.savedAt { workingAttempts[k] = v; attemptsChanged = true }
                    } else {
                        workingAttempts[k] = v
                        addedA += 1
                        attemptsChanged = true
                    }
                }
            }

            // 学习数据
            var mergedStudy = study
            var studyChanged = false
            var studyTouched = 0
            let uqText = try await readText("study/user-question-states.json")
            if let list: [UserQuestionState] = try decode([UserQuestionState].self, "study/user-question-states.json", uqText) {
                let r = StudyMerge.mergeStates(mergedStudy.userQuestionStates, list)
                if r.changed { mergedStudy.userQuestionStates = r.states; studyChanged = true; studyTouched += 1 }
            }
            let colText = try await readText("study/collections.json")
            if let list: [StudyCollection] = try decode([StudyCollection].self, "study/collections.json", colText) {
                let r = StudyMerge.mergeCollections(mergedStudy.collections, list)
                if r.changed { mergedStudy.collections = r.list; studyChanged = true; studyTouched += 1 }
            }
            let itemText = try await readText("study/collection-items.json")
            if let list: [CollectionItem] = try decode([CollectionItem].self, "study/collection-items.json", itemText) {
                let r = StudyMerge.mergeItems(mergedStudy.collectionItems, list)
                if r.changed { mergedStudy.collectionItems = r.items; studyChanged = true; studyTouched += 1 }
            }
            var remoteReviewStates: [String: ReviewState] = [:]
            let rsText = try await readText("study/review-states.json")
            if let list: [ReviewState] = try decode([ReviewState].self, "study/review-states.json", rsText) {
                for s in list where !s.questionRef.isEmpty { remoteReviewStates[s.questionRef] = s }
            }
            var remoteEvents: [ReviewEvent] = []
            let reText = try await readText("study/review-events.json")
            if let list: [ReviewEvent] = try decode([ReviewEvent].self, "study/review-events.json", reText) {
                remoteEvents = list
            }
            if !remoteReviewStates.isEmpty || !remoteEvents.isEmpty {
                let r = StudyMerge.mergeReview(localEvents: mergedStudy.reviewEvents,
                                               remoteEvents: remoteEvents,
                                               localStates: mergedStudy.reviewStates,
                                               remoteStates: remoteReviewStates)
                if r.changed {
                    mergedStudy.reviewEvents = r.events
                    mergedStudy.reviewStates = r.states
                    studyChanged = true
                    studyTouched += 1
                }
            }
            let planText = try await readText("study/daily-plan.json")
            if let remotePlan: DailyPlanConfig = try decode(DailyPlanConfig.self, "study/daily-plan.json", planText) {
                let mergedPlan = StudyMerge.mergePlan(mergedStudy.dailyPlan, remotePlan)
                if mergedPlan != mergedStudy.dailyPlan {
                    mergedStudy.dailyPlan = mergedPlan; studyChanged = true; studyTouched += 1
                }
            }
            let dailyText = try await readText("study/daily-records.json")
            if let list: [DailyStudyRecord] = try decode([DailyStudyRecord].self, "study/daily-records.json", dailyText) {
                let r = StudyMerge.mergeDailyRecords(mergedStudy.dailyRecords, list)
                if r.changed { mergedStudy.dailyRecords = r.records; studyChanged = true; studyTouched += 1 }
            }

            // 1.6 扩展数据
            var mergedMerges = questionMerges
            var mergedKnowledge = knowledge
            var mergedAnalyses = aiAnalyses
            var mergedExamPlans = examPlans
            var mergedNotifications = notifications
            var mergedAssets = assets
            var v16Changed = false
            let qmText = try await readText("study/question-merges.json")
            if let list: [QuestionMerge] = try decode([QuestionMerge].self, "study/question-merges.json", qmText) {
                let r = V16Merge.mergeMerges(mergedMerges, list)
                if r.changed { mergedMerges = r.map; v16Changed = true }
            }
            let kpText = try await readText("study/knowledge-points.json")
            if let list: [KnowledgePoint] = try decode([KnowledgePoint].self, "study/knowledge-points.json", kpText) {
                var remote = KnowledgeData(); remote.points = list
                let r = V16Merge.mergeKnowledge(mergedKnowledge, remote)
                if r.changed { mergedKnowledge = r.data; v16Changed = true }
            }
            let klText = try await readText("study/question-knowledge.json")
            if let list: [QuestionKnowledgeLink] = try decode([QuestionKnowledgeLink].self, "study/question-knowledge.json", klText) {
                var remote = KnowledgeData()
                var links: [String: QuestionKnowledgeLink] = [:]
                for l in list where !l.questionRef.isEmpty { links[l.questionRef] = l }
                remote.links = links
                let r = V16Merge.mergeKnowledge(mergedKnowledge, remote)
                if r.changed { mergedKnowledge = r.data; v16Changed = true }
            }
            let aiText = try await readText("study/ai-analyses.json")
            if let list: [WrongAnswerAnalysis] = try decode([WrongAnswerAnalysis].self, "study/ai-analyses.json", aiText) {
                let r = V16Merge.mergeAnalyses(mergedAnalyses, list)
                if r.changed { mergedAnalyses = r.items; v16Changed = true }
            }
            let epText = try await readText("study/exam-plans.json")
            if let remote: ExamPlanData = try decode(ExamPlanData.self, "study/exam-plans.json", epText) {
                let r = V16Merge.mergeExamPlans(mergedExamPlans, remote)
                if r.changed { mergedExamPlans = r.data; v16Changed = true }
            }
            let nfText = try await readText("study/notifications.json")
            if let remote: NotificationPrefs = try decode(NotificationPrefs.self, "study/notifications.json", nfText) {
                let r = V16Merge.mergeNotifications(mergedNotifications, remote)
                if r.changed { mergedNotifications = r.prefs; v16Changed = true }
            }
            let assetText = try await readText("assets/index.json")
            if let remote: AssetIndex = try decode(AssetIndex.self, "assets/index.json", assetText) {
                let r = V16Merge.mergeAssets(mergedAssets, remote)
                if r.changed { mergedAssets = r.index; v16Changed = true }
                for meta in mergedAssets.items where AssetStore.isValidRelativePath(meta.path) {
                    if AssetStore.exists(relativePath: meta.path) { continue }
                    guard let bytes = try await client.getData(meta.path), !bytes.isEmpty else {
                        // 404 / 空文件不再静默跳过（F-019）：写入资源级警告并出现在同步报告中
                        warnings.append("远端资源缺失（404）或为空，已跳过：" + meta.assetId)
                        continue
                    }
                    // 下载资源校验 SHA-256（A34）；不匹配则不入库。
                    if !meta.sha256.isEmpty && HashUtil.sha256Hex(bytes) != meta.sha256 {
                        warnings.append("远端资源校验失败，已跳过：" + meta.assetId)
                        continue
                    }
                    if AssetStore.write(data: bytes, relativePath: meta.path) {
                        if !meta.originalName.isEmpty, let u = PhotoStore.url(meta.originalName) {
                            try? bytes.write(to: u, options: .atomic)
                        }
                    } else {
                        warnings.append("远端资源写入本地失败：" + meta.assetId)
                    }
                }
            }

            // 全部成功后一次性写回（A04）。下载期间其他窗口仍可能修改本地数据，
            // 提交时以「当前最新本地数据」为基准再合并一次工作结果，避免旧快照覆盖新改动（F-021）。
            let anyChanged = addedP > 0 || updatedP > 0 || addedW > 0 || updatedW > 0
                || recordsChanged || chatsChanged || attemptsChanged || studyChanged || v16Changed
            if anyChanged {
                if addedP > 0 || updatedP > 0 {
                    var final = papers
                    var idxByID: [String: Int] = [:]
                    for (i, p) in final.enumerated() where idxByID[p.id] == nil { idxByID[p.id] = i }
                    var prepend: [Paper] = []
                    for p in workingPapers {
                        if let i = idxByID[p.id] {
                            let cur = Clock.date(final[i].updatedAt) ?? .distantPast
                            let inc = Clock.date(p.updatedAt) ?? .distantPast
                            if inc > cur { final[i] = p }
                        } else {
                            idxByID[p.id] = -1
                            prepend.append(p)
                        }
                    }
                    if !prepend.isEmpty { final.insert(contentsOf: prepend.reversed(), at: 0) }
                    papers = final
                }
                if addedW > 0 || updatedW > 0 {
                    var final = wrong
                    var idxByKey: [String: Int] = [:]
                    for (i, w) in final.enumerated() where idxByKey[w.key] == nil { idxByKey[w.key] = i }
                    var prepend: [WrongItem] = []
                    for w in workingWrong {
                        if let i = idxByKey[w.key] {
                            let m = Self.mergeWrong(final[i], w)
                            if m != final[i] { final[i] = m }
                        } else {
                            idxByKey[w.key] = -1
                            prepend.append(w)
                        }
                    }
                    if !prepend.isEmpty { final.insert(contentsOf: prepend.reversed(), at: 0) }
                    wrong = final
                }
                if recordsChanged {
                    var final = records
                    let seen = Set(final.map(\.id))
                    let extra = workingRecords.filter { !seen.contains($0.id) }
                    if !extra.isEmpty {
                        final.append(contentsOf: extra)
                        final.sort { (Clock.date($0.endAt) ?? .distantPast) > (Clock.date($1.endAt) ?? .distantPast) }
                    }
                    records = final
                }
                if chatsChanged {
                    var final = chats
                    for (k, v) in workingChats {
                        if let old = final[k] {
                            let m = Self.mergeChatSession(old, v)
                            if m.turns != old.turns || m.updatedAt != old.updatedAt
                                || m.title != old.title || m.archived != old.archived
                                || m.kind != old.kind || m.question != old.question { final[k] = m }
                        } else {
                            final[k] = v
                        }
                    }
                    chats = final
                }
                if attemptsChanged {
                    var final = attempts
                    for (k, v) in workingAttempts where final[k] == nil || v.savedAt > final[k]!.savedAt { final[k] = v }
                    attempts = final
                }
                if studyChanged {
                    var st = study
                    st.userQuestionStates = StudyMerge.mergeStates(st.userQuestionStates, Array(mergedStudy.userQuestionStates.values)).states
                    st.collections = StudyMerge.mergeCollections(st.collections, mergedStudy.collections).list
                    st.collectionItems = StudyMerge.mergeItems(st.collectionItems, Array(mergedStudy.collectionItems.values)).items
                    let rr = StudyMerge.mergeReview(localEvents: st.reviewEvents, remoteEvents: mergedStudy.reviewEvents,
                                                    localStates: st.reviewStates, remoteStates: mergedStudy.reviewStates)
                    st.reviewEvents = rr.events
                    st.reviewStates = rr.states
                    st.dailyPlan = StudyMerge.mergePlan(st.dailyPlan, mergedStudy.dailyPlan)
                    st.dailyRecords = StudyMerge.mergeDailyRecords(st.dailyRecords, Array(mergedStudy.dailyRecords.values)).records
                    study = st
                    ensureDefaultCollections()
                    touchStudy()
                }
                if v16Changed {
                    questionMerges = V16Merge.mergeMerges(questionMerges, Array(mergedMerges.values)).map
                    knowledge = V16Merge.mergeKnowledge(knowledge, mergedKnowledge).data
                    aiAnalyses = V16Merge.mergeAnalyses(aiAnalyses, mergedAnalyses).items
                    examPlans = V16Merge.mergeExamPlans(examPlans, mergedExamPlans).data
                    notifications = V16Merge.mergeNotifications(notifications, mergedNotifications).prefs
                    assets = V16Merge.mergeAssets(assets, mergedAssets).index
                    AssetStore.setIndex(assets.items)
                    refreshExamPlanStatuses()
                }
                // 任何类别有变化都递增 dataGeneration，打开中的答题页/搜索能感知外部更新（F-020）
                dataGeneration &+= 1
                invalidateSearchCache()
                save()
            }
            var report = "合并完成：新增 " + String(addedP) + " 套试卷、更新 " + String(updatedP) + " 套"
            report += " / " + String(addedW) + " 条错题"
            if updatedW > 0 { report += "（更新 " + String(updatedW) + " 条）" }
            report += " / " + String(addedR) + " 条记录 / " + String(addedC) + " 个会话 / " + String(addedA) + " 份进度"
            if studyChanged { report += " / 学习数据已合并（" + String(studyTouched) + " 类）" }
            if v16Changed { report += " / 扩展学习数据已合并" }
            if !warnings.isEmpty { report += "\n⚠️ " + warnings.prefix(6).joined(separator: "\n⚠️ ") }
            return report
        } catch {
            return "下载失败（本地数据未修改）：" + error.localizedDescription
        }
    }

    /// 错题完整合并：错误次数取大、首次时间取早，其余字段跟 updatedAt 更晚的一边
    /// （不能拿 lastAt 比：标记掌握 / 改科目不改答错时间，会漏掉同步）；照片文件名取并集。
    private static func mergeWrong(_ a: WrongItem, _ b: WrongItem) -> WrongItem {
        let ua = Clock.date(a.updatedAt) ?? Clock.date(a.lastAt) ?? .distantPast
        let ub = Clock.date(b.updatedAt) ?? Clock.date(b.lastAt) ?? .distantPast
        let aNew = ua >= ub
        var m = aNew ? a : b
        m.wrongCount = max(a.wrongCount, b.wrongCount)
        let fa = Clock.date(a.firstAt) ?? .distantFuture
        let fb = Clock.date(b.firstAt) ?? .distantFuture
        m.firstAt = fa <= fb ? a.firstAt : b.firstAt
        if m.subject.isEmpty { m.subject = aNew ? b.subject : a.subject }
        if m.paperTitle.isEmpty { m.paperTitle = aNew ? b.paperTitle : a.paperTitle }
        m.photos = Array(Set(a.photos + b.photos)).sorted()
        m.updatedAt = aNew ? a.updatedAt : b.updatedAt
        return m
    }

    /// AI 会话按消息并集合并（F-023）：同一会话在两台设备各自追加的消息都保留，不丢任何一边。
    private static func mergeChatSession(_ a: ChatSession, _ b: ChatSession) -> ChatSession {
        let ta = Clock.date(a.updatedAt) ?? .distantPast
        let tb = Clock.date(b.updatedAt) ?? .distantPast
        var out = ta >= tb ? a : b
        var seen = Set<String>()
        var turns: [AIChatMessage] = []
        func key(_ m: AIChatMessage) -> String {
            (m.turnId ?? "") + "\u{1F}" + m.role + "\u{1F}" + String(m.failed) + "\u{1F}" + m.content
        }
        for m in a.turns + b.turns {
            let k = key(m)
            if seen.insert(k).inserted { turns.append(m) }
        }
        out.turns = turns
        // 元数据（标题/归档/题目快照）沿用更新时间较晚的一边；更新时间取两者较晚者，保证后续上传能覆盖旧端
        out.updatedAt = ta >= tb ? a.updatedAt : b.updatedAt
        return out
    }
}
