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
        out.append(("meta.json", prettyJSON(meta)))
        for p in papers {
            out.append(("papers/" + p.id + ".json", prettyJSON(p)))
        }
        let idx = papers.map {
            CloudPaperIndexItem(id: $0.id, title: $0.title, questions: $0.questions.count, updatedAt: $0.createdAt)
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
            lines.append("✓ 上传会写入 meta.json / papers/*.json / wrong/wrong-book.json / records/records.json")
        } catch {
            lines.append("✗ " + error.localizedDescription)
            lines.append("排查：服务器地址带不带 /dav 尾；坚果云要用「应用密码」；http 明文需 App 允许（已允许）")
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
                + String(wrong.count) + " 条错题 / " + String(records.count) + " 条记录"
        } catch {
            return "上传失败：" + error.localizedDescription
        }
    }

    /// 下载并合并：试卷按 id 去重追加，错题按 key 合并（掌握状态与错误次数取更「重」的一边），记录按 id 去重。
    func syncDownload() async -> String {
        busy = true
        defer { busy = false }
        guard settings.sync.provider == "webdav" else { return "当前是「本机目录」后端，无需下载" }
        do {
            let client = dav
            var addedP = 0
            var addedW = 0
            if let idxText = try await client.get("papers/index.json"),
               let d = idxText.data(using: .utf8),
               let list = try? JSONDecoder().decode([CloudPaperIndexItem].self, from: d) {
                for it in list {
                    if papers.contains(where: { $0.id == it.id }) { continue }
                    guard let pt = try await client.get("papers/" + it.id + ".json"),
                          let pd = pt.data(using: .utf8),
                          let p = try? JSONDecoder().decode(Paper.self, from: pd) else { continue }
                    papers.insert(p, at: 0)
                    addedP += 1
                }
            }
            if let wt = try await client.get("wrong/wrong-book.json"),
               let wd = wt.data(using: .utf8),
               let book = try? JSONDecoder().decode(CloudWrongBookIn.self, from: wd) {
                for w in book.items {
                    if let i = wrong.firstIndex(where: { $0.key == w.key }) {
                        if w.mastered && !wrong[i].mastered { wrong[i].mastered = true }
                        if w.wrongCount > wrong[i].wrongCount { wrong[i].wrongCount = w.wrongCount }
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
            save()
            return "合并完成：新增 " + String(addedP) + " 套试卷 / " + String(addedW) + " 条错题 / "
                + String(addedR) + " 条记录"
        } catch {
            return "下载失败：" + error.localizedDescription
        }
    }
}
