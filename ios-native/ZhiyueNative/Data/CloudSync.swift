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
            lines.append("✓ 上传会写入 meta.json / papers/*.json / wrong/wrong-book.json / records/records.json / chats/chats.json / attempts/attempts.json")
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
            settings.sync.lastUpload = Clock.iso()
            save()
            return "已上传 " + String(tree.count) + " 个文件：" + String(papers.count) + " 套试卷 / "
                + String(wrong.count) + " 条错题 / " + String(records.count) + " 条记录 / "
                + String(chats.count) + " 个会话 / " + String(attempts.count) + " 份进度"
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
            if let idxText = try await client.get("papers/index.json"),
               let d = idxText.data(using: .utf8),
               let list = try? JSONDecoder().decode([CloudPaperIndexItem].self, from: d) {
                // 远端 index 同样不可信：非法 ID 一律跳过，绝不拼进请求路径。
                for it in list where Paper.isValidID(it.id) {
                    guard let pt = try await client.get("papers/" + it.id + ".json"),
                          let pd = pt.data(using: .utf8),
                          let p = try? JSONDecoder().decode(Paper.self, from: pd),
                          p.id == it.id else { continue }
                    if let i = papers.firstIndex(where: { $0.id == p.id }) {
                        let local = Clock.date(papers[i].updatedAt) ?? .distantPast
                        let remote = Clock.date(p.updatedAt) ?? .distantPast
                        if remote > local {
                            papers[i] = p
                            updatedP += 1
                        }
                    } else {
                        papers.insert(p, at: 0)
                        addedP += 1
                    }
                }
            }
            if let wt = try await client.get("wrong/wrong-book.json"),
               let wd = wt.data(using: .utf8),
               let book = try? JSONDecoder().decode(CloudWrongBookIn.self, from: wd) {
                for w in book.items {
                    if let i = wrong.firstIndex(where: { $0.key == w.key }) {
                        wrong[i] = Self.mergeWrong(wrong[i], w)
                    } else {
                        wrong.insert(w, at: 0)
                        addedW += 1
                    }
                }
            }
            var addedR = 0
            if let rt = try await client.get("records/records.json"),
               let rd = rt.data(using: .utf8),
               let list = try? JSONDecoder().decode([ExamRecord].self, from: rd) {
                for r in list where !records.contains(where: { $0.id == r.id }) {
                    records.append(r)
                    addedR += 1
                }
                records.sort { (Clock.date($0.endAt) ?? .distantPast) > (Clock.date($1.endAt) ?? .distantPast) }
                if records.count > 60 { records.removeLast(records.count - 60) }
            }
            var addedC = 0
            if let ct = try await client.get("chats/chats.json"),
               let cd = ct.data(using: .utf8),
               let dict = try? JSONDecoder().decode([String: ChatSession].self, from: cd) {
                for (k, v) in dict {
                    if let old = chats[k] {
                        if (Clock.date(v.updatedAt) ?? .distantPast) > (Clock.date(old.updatedAt) ?? .distantPast) {
                            chats[k] = v
                        }
                    } else {
                        chats[k] = v
                        addedC += 1
                    }
                }
            }
            var addedA = 0
            if let at = try await client.get("attempts/attempts.json"),
               let ad = at.data(using: .utf8),
               let dict = try? JSONDecoder().decode([String: Attempt].self, from: ad) {
                // 只恢复本机还有对应试卷的进度，避免落下一堆孤儿进度。
                for (k, v) in dict where papers.contains(where: { $0.id == v.paperId }) {
                    if let old = attempts[k] {
                        if v.savedAt > old.savedAt { attempts[k] = v }
                    } else {
                        attempts[k] = v
                        addedA += 1
                    }
                }
            }
            save()
            return "合并完成：新增 " + String(addedP) + " 套试卷、更新 " + String(updatedP) + " 套 / "
                + String(addedW) + " 条错题 / " + String(addedR) + " 条记录 / "
                + String(addedC) + " 个会话 / " + String(addedA) + " 份进度"
        } catch {
            return "下载失败：" + error.localizedDescription
        }
    }

    /// 错题完整合并：错误次数取大、首次时间取早，其余字段跟 lastAt 更晚的一边；照片文件名取并集。
    private static func mergeWrong(_ a: WrongItem, _ b: WrongItem) -> WrongItem {
        let aNew = (Clock.date(a.lastAt) ?? .distantPast) >= (Clock.date(b.lastAt) ?? .distantPast)
        var m = aNew ? a : b
        m.wrongCount = max(a.wrongCount, b.wrongCount)
        let fa = Clock.date(a.firstAt) ?? .distantFuture
        let fb = Clock.date(b.firstAt) ?? .distantFuture
        m.firstAt = fa <= fb ? a.firstAt : b.firstAt
        if m.subject.isEmpty { m.subject = aNew ? b.subject : a.subject }
        if m.paperTitle.isEmpty { m.paperTitle = aNew ? b.paperTitle : a.paperTitle }
        m.photos = Array(Set(a.photos + b.photos)).sorted()
        return m
    }
}
