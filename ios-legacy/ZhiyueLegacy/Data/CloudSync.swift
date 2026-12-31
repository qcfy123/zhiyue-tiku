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
                        lines.append("排查：服务器地址带不带 /dav 尾；坚果云要用「应用密码」；公网地址仅支持 https；局域网 IP / .local 可用 http")
                    }
                    self.finishSync(lines.joined(separator: "\n"), completion)
                }
            case .failure(let error):
                lines.append("✗ " + error.localizedDescription)
                lines.append("排查：服务器地址带不带 /dav 尾；坚果云要用「应用密码」；公网地址仅支持 https；局域网 IP / .local 可用 http")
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

    /// 下载并合并（F-025 / F-026 / F-027 / F-028）：
    /// 先把全部远端文件读入内存并校验，全部成功后再一次性合并提交；中途任一步失败本地数据保持原样。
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
                self.finishSync("下载失败（本地数据未修改）：" + error.localizedDescription, completion)
            case .success(let idxText):
                var list: [CloudPaperIndexItem] = []
                if let idxText = idxText {
                    guard let d = idxText.data(using: .utf8),
                          let parsed = try? JSONDecoder().decode([CloudPaperIndexItem].self, from: d) else {
                        self.finishSync("下载失败（本地数据未修改）：papers/index.json 解析失败", completion)
                        return
                    }
                    list = parsed
                }
                self.fetchRemotePapers(list, 0, client, [], { pRes in
                    switch pRes {
                    case .failure(let error):
                        self.finishSync("下载失败（本地数据未修改）：" + error.localizedDescription, completion)
                    case .success(let fetchedPapers):
                        self.fetchRemoteWrong(client, { wRes in
                            switch wRes {
                            case .failure(let error):
                                self.finishSync("下载失败（本地数据未修改）：" + error.localizedDescription, completion)
                            case .success(let fetchedWrong):
                                self.fetchRemoteRecords(client, { rRes in
                                    switch rRes {
                                    case .failure(let error):
                                        self.finishSync("下载失败（本地数据未修改）：" + error.localizedDescription, completion)
                                    case .success(let fetchedRecords):
                                        let msg = self.commitDownloaded(fetchedPapers: fetchedPapers,
                                                                        fetchedWrong: fetchedWrong,
                                                                        fetchedRecords: fetchedRecords)
                                        self.finishSync(msg, completion)
                                    }
                                })
                            }
                        })
                    }
                })
            }
        }
    }

    private func remoteDecodeError(_ path: String, _ detail: String) -> NSError {
        NSError(domain: "CloudSync", code: 1, userInfo: [NSLocalizedDescriptionKey: path + " " + detail])
    }

    /// 逐份读取远端试卷到临时数组；网络失败或 JSON 损坏立即失败（本地尚未修改）。
    private func fetchRemotePapers(_ list: [CloudPaperIndexItem], _ index: Int, _ client: WebDAVClient,
                                   _ acc: [Paper], _ completion: @escaping (Result<[Paper], Error>) -> Void) {
        guard index < list.count else {
            completion(.success(acc))
            return
        }
        let it = list[index]
        guard !it.id.isEmpty else {
            fetchRemotePapers(list, index + 1, client, acc, completion)
            return
        }
        client.get("papers/" + it.id + ".json") { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let pt):
                guard let pt = pt else {
                    self.fetchRemotePapers(list, index + 1, client, acc, completion)
                    return
                }
                guard let d = pt.data(using: .utf8), let p = try? JSONDecoder().decode(Paper.self, from: d) else {
                    completion(.failure(self.remoteDecodeError("papers/" + it.id + ".json", "解析失败")))
                    return
                }
                self.fetchRemotePapers(list, index + 1, client, acc + [p], completion)
            }
        }
    }

    private func fetchRemoteWrong(_ client: WebDAVClient,
                                  _ completion: @escaping (Result<[WrongItem], Error>) -> Void) {
        client.get("wrong/wrong-book.json") { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let wt):
                guard let wt = wt else {
                    completion(.success([]))
                    return
                }
                guard let wd = wt.data(using: .utf8),
                      let book = try? JSONDecoder().decode(CloudWrongBookIn.self, from: wd) else {
                    completion(.failure(self.remoteDecodeError("wrong/wrong-book.json", "解析失败")))
                    return
                }
                completion(.success(book.items))
            }
        }
    }

    private func fetchRemoteRecords(_ client: WebDAVClient,
                                    _ completion: @escaping (Result<[ExamRecord], Error>) -> Void) {
        client.get("records/records.json") { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let rt):
                guard let rt = rt else {
                    completion(.success([]))
                    return
                }
                guard let rd = rt.data(using: .utf8),
                      let list = try? JSONDecoder().decode([ExamRecord].self, from: rd) else {
                    completion(.failure(self.remoteDecodeError("records/records.json", "解析失败")))
                    return
                }
                completion(.success(list))
            }
        }
    }

    /// 全部远端数据就绪后一次性合并提交：同 ID 试卷按内容更新（F-026）、错题全字段合并（F-027）、
    /// 记录只追加不截断（F-028）；与下载期间的新本地修改也能共存（以当前本地数据为基准合并）。
    private func commitDownloaded(fetchedPapers: [Paper], fetchedWrong: [WrongItem], fetchedRecords: [ExamRecord]) -> String {
        var updatedP = 0, addedP = 0, updatedW = 0, addedW = 0, addedR = 0
        for rp in fetchedPapers {
            if let i = papers.firstIndex(where: { $0.id == rp.id }) {
                let merged = AppStore.mergeLegacyPaper(papers[i], rp)
                if merged != papers[i] { papers[i] = merged; updatedP += 1 }
            } else {
                papers.insert(rp, at: 0)
                addedP += 1
            }
        }
        for rw in fetchedWrong {
            if let i = wrong.firstIndex(where: { $0.key == rw.key || $0.id == rw.id }) {
                let merged = AppStore.mergeLegacyWrong(wrong[i], rw)
                if merged != wrong[i] { wrong[i] = merged; updatedW += 1 }
            } else {
                wrong.insert(rw, at: 0)
                addedW += 1
            }
        }
        for rr in fetchedRecords where !records.contains(where: { $0.id == rr.id }) {
            records.append(rr)
            addedR += 1
        }
        if addedR > 0 {
            records.sort { (Clock.date($0.endAt) ?? .distantPast) > (Clock.date($1.endAt) ?? .distantPast) }
        }
        if addedP + updatedP + addedW + updatedW + addedR > 0 { save() }
        return "合并完成：新增 " + String(addedP) + " 套试卷（更新 " + String(updatedP) + " 套）/ 新增 "
            + String(addedW) + " 条错题（更新 " + String(updatedW) + " 条）/ 新增 " + String(addedR) + " 条记录"
    }

    /// 同 ID 试卷合并：远端改过的题干/选项/答案/分值与元信息覆盖本地，本地独有题目保留。
    private static func mergeLegacyPaper(_ local: Paper, _ remote: Paper) -> Paper {
        var out = local
        if !remote.title.isEmpty { out.title = remote.title }
        if !remote.subject.isEmpty { out.subject = remote.subject }
        if remote.duration > 0 { out.duration = remote.duration }
        if !remote.summary.isEmpty { out.summary = remote.summary }
        for rq in remote.questions {
            if let i = out.questions.firstIndex(where: { $0.id == rq.id }) {
                if out.questions[i] != rq { out.questions[i] = rq }
            } else {
                out.questions.append(rq)
            }
        }
        return out
    }

    /// 错题完整合并（F-027）：错误次数取大、首次时间取早；最近作答以较新的 lastAt 为准
    /// （含 mastered true/false 双向变化与 userAnswer/got/full），缺失字段从另一边补齐。
    private static func mergeLegacyWrong(_ a: WrongItem, _ b: WrongItem) -> WrongItem {
        var m = a
        m.wrongCount = max(a.wrongCount, b.wrongCount)
        let fa = Clock.date(a.firstAt) ?? .distantFuture
        let fb = Clock.date(b.firstAt) ?? .distantFuture
        if fb < fa { m.firstAt = b.firstAt }
        let la = Clock.date(a.lastAt) ?? .distantPast
        let lb = Clock.date(b.lastAt) ?? .distantPast
        if lb >= la {
            m.mastered = b.mastered
            m.userAnswer = b.userAnswer
            m.got = b.got
            m.full = b.full
            m.lastAt = b.lastAt
        }
        if m.paperTitle.isEmpty { m.paperTitle = b.paperTitle.isEmpty ? a.paperTitle : b.paperTitle }
        if m.subject.isEmpty { m.subject = a.subject.isEmpty ? b.subject : a.subject }
        if m.userAnswer.isEmpty { m.userAnswer = b.userAnswer }
        if m.got == 0 { m.got = b.got }
        if m.full == 0 { m.full = b.full }
        return m
    }
}
