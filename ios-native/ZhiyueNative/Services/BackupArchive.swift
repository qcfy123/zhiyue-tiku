import Foundation

enum BackupError: LocalizedError {
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let s): return "备份校验失败：" + s
        }
    }
}

/// 备份容器纯逻辑（不依赖 AppStore/UIKit），便于单元测试与跨端校验。
enum BackupArchive {

    static let requiredDataFiles = ["data/papers.json", "data/wrong.json", "data/study.json",
                                    "data/records.json", "data/settings.json"]

    static func json<T: Encodable>(_ value: T) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(value)
    }

    static func makeZip(payload: DataPayload, assets: [(meta: AssetMeta, data: Data)],
                        appVersion: String, platform: String, now: Date = Date()) throws -> Data {
        var manifests: [BackupManifestAsset] = []
        var assetEntries: [(name: String, data: Data)] = []
        for pair in assets.sorted(by: { $0.meta.path < $1.meta.path }) {
            let m = pair.meta
            let sha = HashUtil.sha256Hex(pair.data)
            manifests.append(BackupManifestAsset(assetId: m.assetId, path: m.path,
                                                 mimeType: m.mimeType, size: pair.data.count, sha256: sha))
            assetEntries.append((m.path, pair.data))
        }
        let merges = payload.questionMerges.values.sorted { $0.oldQuestionRef < $1.oldQuestionRef }
        let dataEntries: [(name: String, data: Data)] = [
            ("data/papers.json", try json(payload.papers)),
            ("data/wrong.json", try json(payload.wrong)),
            ("data/study.json", try json(payload.study)),
            ("data/records.json", try json(payload.records)),
            ("data/settings.json", try json(payload.settings)),
            ("data/chats.json", try json(payload.chats)),
            ("data/attempts.json", try json(payload.attempts)),
            ("data/ai-analyses.json", try json(payload.aiAnalyses)),
            ("data/assets.json", try json(payload.assets)),
            ("data/knowledge.json", try json(payload.knowledge)),
            ("data/exam-plans.json", try json(payload.examPlans)),
            ("data/notifications.json", try json(payload.notifications)),
            ("data/question-merges.json", try json(merges)),
            ("data/import-templates.json", try json(payload.importTemplates))
        ]
        var manifest = BackupManifest()
        manifest.createdAt = Clock.iso(now)
        manifest.appVersion = appVersion
        manifest.platform = platform
        manifest.assets = manifests
        manifest.data.version = payload.version
        manifest.data.questionSchemaVersion = payload.questionSchemaVersion
        manifest.data.counts = BackupManifestCounts(
            papers: payload.papers.count, wrong: payload.wrong.count, records: payload.records.count,
            aiAnalyses: payload.aiAnalyses.count, examPlans: payload.examPlans.plans.count,
            knowledgePoints: payload.knowledge.points.count, assets: manifests.count)
        manifest.files = ["manifest.json"] + dataEntries.map { $0.name } + assetEntries.map { $0.name }
        let manifestData = try json(manifest)
        var checksums = BackupChecksums()
        checksums.files["manifest.json"] = HashUtil.sha256Hex(manifestData)
        for e in dataEntries { checksums.files[e.name] = HashUtil.sha256Hex(e.data) }
        for e in assetEntries { checksums.files[e.name] = HashUtil.sha256Hex(e.data) }
        let checksumData = try json(checksums)
        var entries: [(name: String, data: Data)] = [("manifest.json", manifestData), ("checksums.json", checksumData)]
        entries.append(contentsOf: dataEntries)
        entries.append(contentsOf: assetEntries)
        // 写出前按 ZIP 读取端同一套安全上限预检（F-017）：避免导出成功但恢复时被自己的 reader 拒绝
        guard entries.count <= ZipArchive.maxEntries else {
            throw BackupError.invalid("备份条目数超过上限（" + String(entries.count) + " / " + String(ZipArchive.maxEntries) + "）")
        }
        var totalBytes = 0
        for e in entries {
            guard e.data.count <= ZipArchive.maxEntryBytes else {
                throw BackupError.invalid("单个文件超过 64 MiB 上限：" + e.name)
            }
            totalBytes += e.data.count
            guard totalBytes <= ZipArchive.maxTotalBytes else {
                throw BackupError.invalid("备份总体积超过 512 MiB 上限")
            }
        }
        return ZipArchive.write(entries)
    }

    static func parseAndValidate(_ zipData: Data) throws -> (payload: DataPayload, manifest: BackupManifest, files: [String: Data]) {
        let list = try ZipArchive.read(zipData)
        var map: [String: Data] = [:]
        for e in list { map[e.name] = e.data }
        guard let manifestData = map["manifest.json"] else { throw BackupError.invalid("缺少 manifest.json") }
        guard let checksumData = map["checksums.json"] else { throw BackupError.invalid("缺少 checksums.json") }
        let decoder = JSONDecoder()
        guard let manifest = try? decoder.decode(BackupManifest.self, from: manifestData) else {
            throw BackupError.invalid("manifest.json 无法解析")
        }
        guard manifest.app == "zhiyue-tiku" else { throw BackupError.invalid("不是智阅题库备份") }
        guard manifest.backupSchemaVersion >= 1 && manifest.backupSchemaVersion <= 1 else {
            throw BackupError.invalid("备份版本不受支持：" + String(manifest.backupSchemaVersion))
        }
        guard let checksums = try? decoder.decode(BackupChecksums.self, from: checksumData),
              checksums.algorithm == "sha256" else {
            throw BackupError.invalid("checksums.json 无法解析")
        }
        // 校验每个声明文件的 SHA-256
        guard checksums.files["manifest.json"] == HashUtil.sha256Hex(manifestData) else {
            throw BackupError.invalid("manifest.json 校验值不一致")
        }
        for (path, hash) in checksums.files.sorted(by: { $0.key < $1.key }) {
            if path == "checksums.json" { continue }
            guard let d = map[path] else { throw BackupError.invalid("缺少文件：" + path) }
            guard HashUtil.sha256Hex(d) == hash else { throw BackupError.invalid("文件校验失败：" + path) }
        }
        for f in requiredDataFiles {
            guard let d = map[f] else { throw BackupError.invalid("缺少必要数据文件：" + f) }
            guard (try? JSONSerialization.jsonObject(with: d)) != nil else {
                throw BackupError.invalid("JSON 格式错误：" + f)
            }
        }
        // manifest 资源清单必须齐全且哈希一致
        for a in manifest.assets {
            guard ZipArchive.isSafePath(a.path) else { throw BackupError.invalid("非法资源路径：" + a.path) }
            guard let d = map[a.path] else { throw BackupError.invalid("缺少资源文件：" + a.path) }
            guard HashUtil.sha256Hex(d) == a.sha256 else { throw BackupError.invalid("资源校验失败：" + a.path) }
        }
        var payload = DataPayload()
        func decodeFile<T: Decodable>(_ name: String, _ type: T.Type, required: Bool) throws -> T? {
            guard let d = map["data/" + name] else {
                if required { throw BackupError.invalid("缺少 data/" + name) }
                return nil
            }
            do { return try decoder.decode(T.self, from: d) } catch {
                throw BackupError.invalid("data/" + name + " 解析失败")
            }
        }
        payload.papers = try decodeFile("papers.json", [Paper].self, required: true) ?? []
        payload.wrong = try decodeFile("wrong.json", [WrongItem].self, required: true) ?? []
        payload.study = try decodeFile("study.json", StudyData.self, required: true) ?? StudyData()
        payload.records = try decodeFile("records.json", [ExamRecord].self, required: true) ?? []
        payload.settings = try decodeFile("settings.json", Settings.self, required: true) ?? Settings()
        payload.chats = try decodeFile("chats.json", [String: ChatSession].self, required: false) ?? [:]
        payload.attempts = try decodeFile("attempts.json", [String: Attempt].self, required: false) ?? [:]
        payload.aiAnalyses = try decodeFile("ai-analyses.json", [WrongAnswerAnalysis].self, required: false) ?? []
        payload.assets = try decodeFile("assets.json", AssetIndex.self, required: false) ?? AssetIndex()
        payload.knowledge = try decodeFile("knowledge.json", KnowledgeData.self, required: false) ?? KnowledgeData()
        payload.examPlans = try decodeFile("exam-plans.json", ExamPlanData.self, required: false) ?? ExamPlanData()
        payload.notifications = try decodeFile("notifications.json", NotificationPrefs.self, required: false) ?? NotificationPrefs.defaults()
        let merges = try decodeFile("question-merges.json", [QuestionMerge].self, required: false) ?? []
        var mergeMap: [String: QuestionMerge] = [:]
        for m in merges where !m.oldQuestionRef.isEmpty { mergeMap[m.oldQuestionRef] = m }
        payload.questionMerges = mergeMap
        payload.importTemplates = try decodeFile("import-templates.json", [String: [String: String]].self, required: false) ?? [:]
        // 校验数据中引用的资源都在备份里
        for meta in payload.assets.items where !meta.path.isEmpty {
            guard let d = map[meta.path] else { throw BackupError.invalid("数据引用的资源缺失：" + meta.path) }
            if !meta.sha256.isEmpty && HashUtil.sha256Hex(d) != meta.sha256 {
                throw BackupError.invalid("数据资源校验失败：" + meta.path)
            }
        }
        return (payload, manifest, map)
    }
}
