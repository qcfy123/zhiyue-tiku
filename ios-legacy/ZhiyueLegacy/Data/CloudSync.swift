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
/// 三个入口都把「给人看的报告」回主线程，busy 在主线程上开合。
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
        var fmt: JSONEncoder.OutputFormatting = [.prettyPrinted, .sortedKeys]
        // withoutEscapingSlashes 是 iOS 13+ 才有的
        if #available(iOS 13.0, *) { fmt.insert(.withoutEscapingSlashes) }
        e.outputFormatting = fmt
        guard let d = try? e.encode(v), let s = String(data: d, encoding: .utf8) else { return "" }
        return s
    }

    /// 收尾：busy 归位，报告回主线程。
    private func finishSync(_ text: String, _ completion: @escaping (String) -> Void) {
        let done = {
            self.busy = false
            completion(text)
        }
        if Thread.isMainThread {
            done()
        } else {
            DispatchQueue.main.async(execute: done)
        }
    }

    /// 连通性自检：建目录 + 探测 meta.json，逐行报告。
    func syncTest(_ completion: @escaping (String) -> Void) {
        busy = true
        var lines: [String] = []
        let cfg = settings.sync
        lines.append("① 后端：" + (cfg.provider == "webdav" ? "WebDAV" : "本机目录"))
        if cfg.provider != "webdav" {
            lines.append("本机目录：" + DataFile.directory.path)
            lines.append("数据文件：data.json（可在「文件」App → 我的 iPhone → 智阅题库 → tiku 里取）")
            finishSync(lines.joined(separator: "\n"), completion)
            return
        }
        if cfg.davBase.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.append("✗ 服务器地址为空，先填 WebDAV 地址")
            finishSync(lines.joined(separator: "\n"), completion)
            return
        }
        let client = dav
        client.ensureDirs { result in
            switch result {
            case .success:
                lines.append("✓ 目录已就绪：" + cfg.davRoot + "/")
                client.probe { probeResult in
                    switch probeResult {
                    case .success(let probe):
                        lines.append("✓ " + probe)
                        lines.append("✓ 上传会写入 meta.json / papers/*.json / wrong/wrong-book.json / records/records.json")
                    case .failure(let error):
                        lines.append("✗ " + error.localizedDescription)
                        lines.append("排查：服务器地址带不带 /dav 尾；坚果云要用「应用密码」；http 明文需 App 允许（已允许）")
                    }
                    self.finishSync(lines.joined(separator: "\n"), completion)
                }
            case .failure(let error):
                lines.append("✗ " + error.localizedDescription)
                lines.append("排查：服务器地址带不带 /dav 尾；坚果云要用「应用密码」；http 明文需 App 允许（已允许）")
                self.finishSync(lines.joined(separator: "\n"), completion)
            }
        }
    }

    func syncUpload(_ completion: @escaping (String) -> Void) {
        busy = true
        guard settings.sync.provider == "webdav" else {
            finishSync("当前是「本机目录」后端，无需上传", completion)
            return
        }
        let client = dav
        client.ensureDirs { result in
            switch result {
            case .failure(let error):
                self.finishSync("上传失败：" + error.localizedDescription, completion)
            case .success:
                let tree = self.cloudTree()
                self.upload(tree, 0, client, failure: { error in
                    self.finishSync("上传失败：" + error.localizedDescription, completion)
                }, done: {
                    self.settings.sync.lastUpload = Clock.iso()
                    self.save()
                    self.finishSync("已上传 " + String(tree.count) + " 个文件：" + String(self.papers.count)
                                    + " 套试卷 / " + String(self.wrong.count) + " 条错题 / "
                                    + String(self.records.count) + " 条记录", completion)
                })
            }
        }
    }

    /// 逐个文件上传：顺序不能乱，index.json / meta.json 与明细要同批写完。
    private func upload(_ tree: [(String, String)], _ index: Int, _ client: WebDAVClient,
                        failure: @escaping (Error) -> Void, done: @escaping () -> Void) {
        guard index < tree.count else {
            done()
            return
        }
        client.put(tree[index].0, tree[index].1) { result in
            switch result {
            case .success:
                self.upload(tree, index + 1, client, failure: failure, done: done)
            case .failure(let error):
                failure(error)
            }
        }
    }

    /// 下载并合并：试卷按 id 去重追加，错题按 key 合并（掌握状态与错误次数取更「重」的一边），记录按 id 去重。
    func syncDownload(_ completion: @escaping (String) -> Void) {
        busy = true
        guard settings.sync.provider == "webdav" else {
            finishSync("当前是「本机目录」后端，无需下载", completion)
            return
        }
        let client = dav
        client.get("papers/index.json") { result in
            switch result {
            case .failure(let error):
                self.finishSync("下载失败：" + error.localizedDescription, completion)
            case .success(let idxText):
                var list: [CloudPaperIndexItem] = []
                if let idxText = idxText, let d = idxText.data(using: .utf8),
                   let parsed = try? JSONDecoder().decode([CloudPaperIndexItem].self, from: d) {
                    list = parsed
                }
                self.downloadPapers(list, 0, client, 0,
                                    failure: { error in
                                        self.finishSync("下载失败：" + error.localizedDescription, completion)
                                    },
                                    done: { addedP in
                                        self.downloadWrongBook(client, addedP, completion)
                                    })
            }
        }
    }

    /// 按 index 逐份拉试卷：本地已有（id 相同）跳过；拉不到或解析不出的跳过；传输失败整体中止。
    private func downloadPapers(_ list: [CloudPaperIndexItem], _ index: Int, _ client: WebDAVClient,
                                _ added: Int, failure: @escaping (Error) -> Void,
                                done: @escaping (Int) -> Void) {
        guard index < list.count else {
            done(added)
            return
        }
        let it = list[index]
        if papers.contains(where: { $0.id == it.id }) {
            downloadPapers(list, index + 1, client, added, failure: failure, done: done)
            return
        }
        client.get("papers/" + it.id + ".json") { result in
            switch result {
            case .failure(let error):
                failure(error)
            case .success(let pt):
                if let pt = pt, let pd = pt.data(using: .utf8),
                   let p = try? JSONDecoder().decode(Paper.self, from: pd) {
                    self.papers.insert(p, at: 0)
                    self.downloadPapers(list, index + 1, client, added + 1, failure: failure, done: done)
                } else {
                    self.downloadPapers(list, index + 1, client, added, failure: failure, done: done)
                }
            }
        }
    }

    /// 错题本合并 + 记录合并（下载顺序与网页版一致：papers → wrong → records）。
    private func downloadWrongBook(_ client: WebDAVClient, _ addedP: Int,
                                   _ completion: @escaping (String) -> Void) {
        var addedW = 0
        var addedR = 0
        client.get("wrong/wrong-book.json") { result in
            switch result {
            case .failure(let error):
                self.finishSync("下载失败：" + error.localizedDescription, completion)
            case .success(let wt):
                if let wt = wt, let wd = wt.data(using: .utf8),
                   let book = try? JSONDecoder().decode(CloudWrongBookIn.self, from: wd) {
                    for w in book.items {
                        if let i = self.wrong.firstIndex(where: { $0.key == w.key }) {
                            if w.mastered && !self.wrong[i].mastered { self.wrong[i].mastered = true }
                            if w.wrongCount > self.wrong[i].wrongCount { self.wrong[i].wrongCount = w.wrongCount }
                        } else {
                            self.wrong.insert(w, at: 0)
                            addedW += 1
                        }
                    }
                }
                client.get("records/records.json") { recResult in
                    switch recResult {
                    case .failure(let error):
                        self.finishSync("下载失败：" + error.localizedDescription, completion)
                    case .success(let rt):
                        if let rt = rt, let rd = rt.data(using: .utf8),
                           let list = try? JSONDecoder().decode([ExamRecord].self, from: rd) {
                            for r in list where !self.records.contains(where: { $0.id == r.id }) {
                                self.records.append(r)
                                addedR += 1
                            }
                            self.records.sort { (Clock.date($0.endAt) ?? .distantPast) > (Clock.date($1.endAt) ?? .distantPast) }
                            if self.records.count > 60 { self.records.removeLast(self.records.count - 60) }
                        }
                        self.save()
                        self.finishSync("合并完成：新增 " + String(addedP) + " 套试卷 / " + String(addedW)
                                        + " 条错题 / " + String(addedR) + " 条记录", completion)
                    }
                }
            }
        }
    }
}
