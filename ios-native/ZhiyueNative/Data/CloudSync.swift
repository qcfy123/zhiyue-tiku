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

/// WebDAV 同步：上传整棵树、下载合并、连通性自检。
extension AppStore {

    var dav: WebDAVClient { WebDAVClient(settings.sync, password: SecretStore.webdavPassword) }

    /// 云端要写的全部文件（相对路径 → JSON 文本）。
    func cloudTree() -> [(String, String)] {
        var out: [(String, String)] = []
        var meta = CloudMeta()
        meta.papers = papers.count
        meta.wrong = wrong.count
        meta.records = records.count
        meta.chats = chats.count
        meta.attempts = attempts.count
        out.append(("meta.json", prettyJSON(meta)))
        // ID 会拼进云端路径：非法 ID 的试卷不上云（addPapers 已重生成，这里是兜底）。
        let safePapers = papers.filter { Paper.isValidID($0.id) }
        for p in safePapers {
            out.append(("papers/" + p.id + ".json", prettyJSON(p)))
        }
        let idx = safePapers.map {
            CloudPaperIndexItem(id: $0.id, title: $0.title, questions: $0.questions.count, updatedAt: $0.updatedAt)
        }
        out.append(("papers/index.json", prettyJSON(idx)))
        out.append(("wrong/wrong-book.json", prettyJSON(CloudWrongBookOut(updatedAt: Clock.iso(), items: wrong))))
        var byType: [String: [WrongItem]] = [:]
        for w in wrong {
            byType[w.question.type.rawValue, default: []].append(w)
        }
        for (t, items) in byType.sorted(by: { $0.key < $1.key }) {
            out.append(("wrong/by-type/" + t + ".json", prettyJSON(CloudWrongByType(type: t, items: items))))
        }
        out.append(("records/records.json", prettyJSON(records)))
        out.append(("chats/chats.json", prettyJSON(chats)))
        out.append(("attempts/attempts.json", prettyJSON(attempts)))
        // 学习数据独立放 study/：旧客户端保存题库时不会重写这些文件，避免把收藏 / 笔记 / 复习冲掉。
        let states = study.userQuestionStates.values.sorted { $0.id < $1.id }
        out.append(("study/user-question-states.json", prettyJSON(states)))
        out.append(("study/collections.json", prettyJSON(study.collections)))
        out.append(("study/collection-items.json",
                    prettyJSON(study.collectionItems.values.sorted { $0.id < $1.id })))
        out.append(("study/review-states.json",
                    prettyJSON(study.reviewStates.values.sorted { $0.questionRef < $1.questionRef })))
        out.append(("study/review-events.json", prettyJSON(study.reviewEvents)))
        out.append(("study/daily-plan.json", prettyJSON(study.dailyPlan)))
        out.append(("study/daily-records.json",
                    prettyJSON(study.dailyRecords.values.sorted { $0.date < $1.date })))
        // 1.6.0 学习扩展数据
        out.append(("study/question-merges.json",
                    prettyJSON(questionMerges.values.sorted { $0.oldQuestionRef < $1.oldQuestionRef })))
        out.append(("study/knowledge-points.json", prettyJSON(knowledge.points)))
        out.append(("study/question-knowledge.json",
                    prettyJSON(knowledge.links.values.sorted { $0.questionRef < $1.questionRef })))
        out.append(("study/ai-analyses.json", prettyJSON(aiAnalyses)))
        out.append(("study/exam-plans.json", prettyJSON(examPlans)))
        out.append(("study/notifications.json", prettyJSON(notifications)))
        out.append(("assets/index.json", prettyJSON(assets)))
        return out
    }

    private func prettyJSON<T: Encodable>(_ v: T) -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let d = try? e.encode(v), let s = String(data: d, encoding: .utf8) else { return "" }
        return s
    }

    /// 连通性自检：建目录 + 探测 meta.json，逐行报告。
    func syncTest() async -> String {
        busy = true
        defer { busy = false }
        var lines: [String] = []
        let cfg = settings.sync
        lines.append("① 后端：" + (cfg.provider == "webdav" ? "WebDAV" : "本机目录"))
        if cfg.provider != "webdav" {
            lines.append("本机目录：" + DataFile.directory.path)
            lines.append("数据文件：data.json（可在「文件」App → 我的 iPhone → 智阅题库 → tiku 里取）")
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
        busy = true
        defer { busy = false }
        guard settings.sync.provider == "webdav" else { return "当前是「本机目录」后端，无需上传" }
        do {
            let client = dav
            try await client.ensureDirs()
            let tree = cloudTree()
            for (path, text) in tree {
                try await client.put(path, text)
            }
            var uploadedAssets = 0
            for meta in assets.items.sorted(by: { $0.path < $1.path }) where AssetStore.isValidRelativePath(meta.path) {
                guard let d = AssetStore.read(relativePath: meta.path) else { continue }
                try await client.putData(meta.path, d, contentType: meta.mimeType)
                uploadedAssets += 1
            }
            settings.sync.lastUpload = Clock.iso()
            save()
            return "已上传 " + String(tree.count) + " 个文件：" + String(papers.count) + " 套试卷 / "
                + String(wrong.count) + " 条错题 / " + String(records.count) + " 条记录 / "
                + String(chats.count) + " 个会话 / " + String(attempts.count) + " 份进度 / "
                + String(study.userQuestionStates.count) + " 条学习状态 / "
                + String(study.activeCollections.count) + " 个专题 / "
                + String(study.reviewStates.count) + " 条复习状态 / "
                + String(uploadedAssets) + " 个资源"
        } catch {
            return "上传失败：" + error.localizedDescription
        }
    }

    /// 下载并合并：试卷按 id 去重、云端 updatedAt 更晚才覆盖本机旧版；错题按 key 完整合并；
    /// 记录按 id 去重；AI 会话按 updatedAt、作答进度按 savedAt 取更新的一边。
    /// 局限：删除不传播（没有墓碑记录），本机多出的数据不会被云端删掉。
    func syncDownload() async -> String {
        busy = true
        defer { busy = false }
        guard settings.sync.provider == "webdav" else { return "当前是「本机目录」后端，无需下载" }
        do {
            let client = dav
            var addedP = 0
            var updatedP = 0
            var addedW = 0
            var updatedW = 0
            var addedR = 0
            var addedC = 0
            var addedA = 0

            // 试卷：先在本地副本上合并，最后只赋值一次（版本号只跳一次，界面只刷新一次）。
            var workingPapers = papers
            var paperIndex: [String: Int] = [:]
            for (i, p) in workingPapers.enumerated() where paperIndex[p.id] == nil { paperIndex[p.id] = i }
            var freshPapers: [Paper] = []
            var freshPaperIndex: [String: Int] = [:]
            if let idxText = try await client.get("papers/index.json"),
               let d = idxText.data(using: .utf8),
               let list = try? JSONDecoder().decode([CloudPaperIndexItem].self, from: d) {
                // 远端 index 同样不可信：非法 ID 一律跳过，绝不拼进请求路径。
                for it in list where Paper.isValidID(it.id) {
                    guard let pt = try await client.get("papers/" + it.id + ".json"),
                          let pd = pt.data(using: .utf8),
                          let p = try? JSONDecoder().decode(Paper.self, from: pd),
                          p.id == it.id else { continue }
                    if let i = paperIndex[p.id] {
                        let local = Clock.date(workingPapers[i].updatedAt) ?? .distantPast
                        let remote = Clock.date(p.updatedAt) ?? .distantPast
                        if remote > local {
                            workingPapers[i] = p
                            updatedP += 1
                        }
                    } else if let j = freshPaperIndex[p.id] {
                        let local = Clock.date(freshPapers[j].updatedAt) ?? .distantPast
                        let remote = Clock.date(p.updatedAt) ?? .distantPast
                        if remote > local {
                            freshPapers[j] = p
                            updatedP += 1
                        }
                    } else {
                        freshPaperIndex[p.id] = freshPapers.count
                        freshPapers.append(p)
                        addedP += 1
                    }
                }
            }
            if !freshPapers.isEmpty {
                workingPapers.insert(contentsOf: freshPapers.reversed(), at: 0)
            }
            if addedP > 0 || updatedP > 0 { papers = workingPapers }

            // 错题：按 key 合并，全部在副本上做完一次性写回。
            var workingWrong = wrong
            var wrongIndex: [String: Int] = [:]
            for (i, w) in workingWrong.enumerated() where wrongIndex[w.key] == nil { wrongIndex[w.key] = i }
            var freshWrong: [WrongItem] = []
            var freshWrongIndex: [String: Int] = [:]
            if let wt = try await client.get("wrong/wrong-book.json"),
               let wd = wt.data(using: .utf8),
               let book = try? JSONDecoder().decode(CloudWrongBookIn.self, from: wd) {
                for w in book.items {
                    if let i = wrongIndex[w.key] {
                        let merged = Self.mergeWrong(workingWrong[i], w)
                        if merged != workingWrong[i] {
                            workingWrong[i] = merged
                            updatedW += 1
                        }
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
            if !freshWrong.isEmpty {
                workingWrong.insert(contentsOf: freshWrong.reversed(), at: 0)
            }
            if addedW > 0 || updatedW > 0 { wrong = workingWrong }

            // 记录：按 id 去重，一次追加、一次排序。
            if let rt = try await client.get("records/records.json"),
               let rd = rt.data(using: .utf8),
               let list = try? JSONDecoder().decode([ExamRecord].self, from: rd) {
                var seen = Set(records.map(\.id))
                var fresh: [ExamRecord] = []
                for r in list {
                    guard !seen.contains(r.id) else { continue }
                    seen.insert(r.id)
                    fresh.append(r)
                    addedR += 1
                }
                if !fresh.isEmpty {
                    var merged = records
                    merged.append(contentsOf: fresh)
                    merged.sort { (Clock.date($0.endAt) ?? .distantPast) > (Clock.date($1.endAt) ?? .distantPast) }
                    if merged.count > 60 { merged.removeLast(merged.count - 60) }
                    records = merged
                }
            }

            // AI 会话：按 updatedAt 取新，副本合并一次写回。
            if let ct = try await client.get("chats/chats.json"),
               let cd = ct.data(using: .utf8),
               let dict = try? JSONDecoder().decode([String: ChatSession].self, from: cd) {
                var working = chats
                var changed = false
                for (k, v) in dict {
                    if let old = working[k] {
                        if (Clock.date(v.updatedAt) ?? .distantPast) > (Clock.date(old.updatedAt) ?? .distantPast) {
                            working[k] = v
                            changed = true
                        }
                    } else {
                        working[k] = v
                        addedC += 1
                        changed = true
                    }
                }
                if changed { chats = working }
            }

            // 作答进度：只恢复本机还有对应试卷的进度，按 savedAt 取新。
            if let at = try await client.get("attempts/attempts.json"),
               let ad = at.data(using: .utf8),
               let dict = try? JSONDecoder().decode([String: Attempt].self, from: ad) {
                let paperIds = Set(papers.map(\.id))
                var working = attempts
                var changed = false
                for (k, v) in dict where paperIds.contains(v.paperId) {
                    if let old = working[k] {
                        if v.savedAt > old.savedAt {
                            working[k] = v
                            changed = true
                        }
                    } else {
                        working[k] = v
                        addedA += 1
                        changed = true
                    }
                }
                if changed { attempts = working }
            }

            // 学习数据：按各自的合并策略在副本上合并，最后一次性写回并只触发一次版本更新。
            var mergedStudy = study
            var studyChanged = false
            var studyTouched = 0
            if let t = try await client.get("study/user-question-states.json"),
               let d = t.data(using: .utf8),
               let list = try? JSONDecoder().decode([UserQuestionState].self, from: d) {
                let r = StudyMerge.mergeStates(mergedStudy.userQuestionStates, list)
                if r.changed {
                    mergedStudy.userQuestionStates = r.states
                    studyChanged = true
                    studyTouched += 1
                }
            }
            if let t = try await client.get("study/collections.json"),
               let d = t.data(using: .utf8),
               let list = try? JSONDecoder().decode([StudyCollection].self, from: d) {
                let r = StudyMerge.mergeCollections(mergedStudy.collections, list)
                if r.changed {
                    mergedStudy.collections = r.list
                    studyChanged = true
                    studyTouched += 1
                }
            }
            if let t = try await client.get("study/collection-items.json"),
               let d = t.data(using: .utf8),
               let list = try? JSONDecoder().decode([CollectionItem].self, from: d) {
                let r = StudyMerge.mergeItems(mergedStudy.collectionItems, list)
                if r.changed {
                    mergedStudy.collectionItems = r.items
                    studyChanged = true
                    studyTouched += 1
                }
            }
            var remoteReviewStates: [String: ReviewState] = [:]
            if let t = try await client.get("study/review-states.json"),
               let d = t.data(using: .utf8),
               let list = try? JSONDecoder().decode([ReviewState].self, from: d) {
                for s in list where !s.questionRef.isEmpty { remoteReviewStates[s.questionRef] = s }
            }
            var remoteEvents: [ReviewEvent] = []
            if let t = try await client.get("study/review-events.json"),
               let d = t.data(using: .utf8),
               let list = try? JSONDecoder().decode([ReviewEvent].self, from: d) {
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
            if let t = try await client.get("study/daily-plan.json"),
               let d = t.data(using: .utf8),
               let remotePlan = try? JSONDecoder().decode(DailyPlanConfig.self, from: d) {
                let mergedPlan = StudyMerge.mergePlan(mergedStudy.dailyPlan, remotePlan)
                if mergedPlan != mergedStudy.dailyPlan {
                    mergedStudy.dailyPlan = mergedPlan
                    studyChanged = true
                    studyTouched += 1
                }
            }
            if let t = try await client.get("study/daily-records.json"),
               let d = t.data(using: .utf8),
               let list = try? JSONDecoder().decode([DailyStudyRecord].self, from: d) {
                let r = StudyMerge.mergeDailyRecords(mergedStudy.dailyRecords, list)
                if r.changed {
                    mergedStudy.dailyRecords = r.records
                    studyChanged = true
                    studyTouched += 1
                }
            }
            // 1.6.0 扩展数据：合并映射、知识点、AI 分析、备考计划、通知配置与资源索引
            var mergedMerges = questionMerges
            var mergedKnowledge = knowledge
            var mergedAnalyses = aiAnalyses
            var mergedExamPlans = examPlans
            var mergedNotifications = notifications
            var mergedAssets = assets
            var v16Changed = false
            if let t = try await client.get("study/question-merges.json"),
               let d = t.data(using: .utf8),
               let list = try? JSONDecoder().decode([QuestionMerge].self, from: d) {
                let r = V16Merge.mergeMerges(mergedMerges, list)
                if r.changed { mergedMerges = r.map; v16Changed = true }
            }
            if let t = try await client.get("study/knowledge-points.json"),
               let d = t.data(using: .utf8),
               let list = try? JSONDecoder().decode([KnowledgePoint].self, from: d) {
                var remote = KnowledgeData()
                remote.points = list
                let r = V16Merge.mergeKnowledge(mergedKnowledge, remote)
                if r.changed { mergedKnowledge = r.data; v16Changed = true }
            }
            if let t = try await client.get("study/question-knowledge.json"),
               let d = t.data(using: .utf8),
               let list = try? JSONDecoder().decode([QuestionKnowledgeLink].self, from: d) {
                var remote = KnowledgeData()
                var links: [String: QuestionKnowledgeLink] = [:]
                for l in list where !l.questionRef.isEmpty { links[l.questionRef] = l }
                remote.links = links
                let r = V16Merge.mergeKnowledge(mergedKnowledge, remote)
                if r.changed { mergedKnowledge = r.data; v16Changed = true }
            }
            if let t = try await client.get("study/ai-analyses.json"),
               let d = t.data(using: .utf8),
               let list = try? JSONDecoder().decode([WrongAnswerAnalysis].self, from: d) {
                let r = V16Merge.mergeAnalyses(mergedAnalyses, list)
                if r.changed { mergedAnalyses = r.items; v16Changed = true }
            }
            if let t = try await client.get("study/exam-plans.json"),
               let d = t.data(using: .utf8),
               let remote = try? JSONDecoder().decode(ExamPlanData.self, from: d) {
                let r = V16Merge.mergeExamPlans(mergedExamPlans, remote)
                if r.changed { mergedExamPlans = r.data; v16Changed = true }
            }
            if let t = try await client.get("study/notifications.json"),
               let d = t.data(using: .utf8),
               let remote = try? JSONDecoder().decode(NotificationPrefs.self, from: d) {
                let r = V16Merge.mergeNotifications(mergedNotifications, remote)
                if r.changed { mergedNotifications = r.prefs; v16Changed = true }
            }
            if let t = try await client.get("assets/index.json"),
               let d = t.data(using: .utf8),
               let remote = try? JSONDecoder().decode(AssetIndex.self, from: d) {
                let r = V16Merge.mergeAssets(mergedAssets, remote)
                if r.changed { mergedAssets = r.index; v16Changed = true }
                // 补齐本机缺失的资源文件
                for meta in mergedAssets.items where AssetStore.isValidRelativePath(meta.path) {
                    if AssetStore.exists(relativePath: meta.path) { continue }
                    if let bytes = try? await client.getData(meta.path), !bytes.isEmpty {
                        if AssetStore.write(data: bytes, relativePath: meta.path) {
                            if !meta.originalName.isEmpty, let u = PhotoStore.url(meta.originalName) {
                                try? bytes.write(to: u, options: .atomic)
                            }
                        }
                    }
                }
            }
            if v16Changed {
                questionMerges = mergedMerges
                knowledge = mergedKnowledge
                aiAnalyses = mergedAnalyses
                examPlans = mergedExamPlans
                notifications = mergedNotifications
                assets = mergedAssets
                AssetStore.setIndex(assets.items)
                refreshExamPlanStatuses()
            }
            if studyChanged || v16Changed {
                if studyChanged {
                    study = mergedStudy
                    ensureDefaultCollections()
                }
                touchStudy()
            }
            save()
            return "合并完成：新增 " + String(addedP) + " 套试卷、更新 " + String(updatedP) + " 套 / "
                + String(addedW) + " 条错题" + (updatedW > 0 ? "（更新 " + String(updatedW) + " 条）" : "") + " / "
                + String(addedR) + " 条记录 / "
                + String(addedC) + " 个会话 / " + String(addedA) + " 份进度"
                + (studyChanged ? " / 学习数据已合并（" + String(studyTouched) + " 类）" : "")
                + (v16Changed ? " / 扩展学习数据已合并" : "")
        } catch {
            return "下载失败：" + error.localizedDescription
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
}
