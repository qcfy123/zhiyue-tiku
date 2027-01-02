import Foundation

/// 一次迁移的报告（写入 app_meta 与 migration-report.json，供诊断与验收）。
struct MigrationReport: Codable, Sendable {
    var state: String
    var startedAt: String
    var finishedAt: String?
    var sourceFile: String
    var sourceBytes: Int
    var backupFile: String?
    var digestBefore: [String: String]
    var digestAfter: [String: String]?
    var counts: [String: Int]
    var error: String?
}

/// 启动加载结果：由后台线程产出，主线程消费。
struct BootResult: Sendable {
    var backend: PayloadBackend
    var payload: DataPayload?
    var brokenNote: String?
    var locked: Bool = false
    var migration: MigrationReport?
    var usedDatabase: Bool = true
}

/// 迁移与验收用的数据摘要：数量 + 稳定主键集合 + 关键字段摘要。
enum PayloadDigest {
    static func counts(_ p: DataPayload) -> [String: Int] {
        [
            "papers": p.papers.count,
            "questions": p.papers.reduce(0) { $0 + $1.questions.count },
            "wrong": p.wrong.count,
            "records": p.records.count,
            "recordItems": p.records.reduce(0) { $0 + $1.items.count },
            "attempts": p.attempts.count,
            "chats": p.chats.count,
            "chatMessages": p.chats.values.reduce(0) { $0 + $1.turns.count },
            "userQuestionStates": p.study.userQuestionStates.count,
            "collections": p.study.collections.count,
            "collectionItems": p.study.collectionItems.count,
            "reviewStates": p.study.reviewStates.count,
            "reviewEvents": p.study.reviewEvents.count,
            "dailyRecords": p.study.dailyRecords.count,
            "knowledgePoints": p.knowledge.points.count,
            "knowledgeLinks": p.knowledge.links.count,
            "aiAnalyses": p.aiAnalyses.count,
            "examPlans": p.examPlans.plans.count,
            "assets": p.assets.items.count
        ]
    }

    private static func hash(_ parts: [String]) -> String {
        HashUtil.sha256Hex(parts.sorted().joined(separator: "\n"))
    }

    /// 忽略 assetBlobs 与数组顺序之外的全部语义字段：主键集合 + 关键内容摘要。
    static func digest(_ p: DataPayload) -> [String: String] {
        var out: [String: String] = [:]
        out["papers"] = hash(p.papers.map { $0.id + "|" + $0.contentHash + "|" + String($0.questions.count) })
        out["wrong"] = hash(p.wrong.map { $0.id + "|" + $0.key + "|" + $0.lastAt + "|" + ($0.mastered ? "1" : "0") })
        out["records"] = hash(p.records.map { $0.id + "|" + $0.endAt + "|" + String($0.items.count) + "|" + String(format: "%.2f", $0.gotScore) })
        out["attempts"] = hash(p.attempts.map { "\($0.key)|\($0.value.paperId)|\($0.value.mode)|\($0.value.answers.count)|\(Int($0.value.savedAt.timeIntervalSince1970))" })
        out["chats"] = hash(p.chats.map { "\($0.key)|\($0.value.turns.count)|\($0.value.updatedAt)" })
        out["userQuestionStates"] = hash(p.study.userQuestionStates.map { "\($0.key)|\($0.value.isFavorite ? 1 : 0)|\($0.value.difficulty)|\($0.value.updatedAt)" })
        out["collections"] = hash(p.study.collections.map { $0.id + "|" + $0.name + "|" + ($0.deletedAt ?? "") })
        out["collectionItems"] = hash(p.study.collectionItems.map { "\($0.key)|\($0.value.collectionId)|\($0.value.questionRef)|\($0.value.deletedAt ?? "")" })
        out["reviewStates"] = hash(p.study.reviewStates.map { "\($0.key)|\($0.value.nextReviewAt)|\($0.value.stage)" })
        out["reviewEvents"] = hash(p.study.reviewEvents.map { $0.id + "|" + $0.questionRef + "|" + $0.reviewedAt })
        out["dailyRecords"] = hash(p.study.dailyRecords.map { "\($0.key)|\($0.value.practiceCount)|\($0.value.reviewedCount)" })
        out["knowledgePoints"] = hash(p.knowledge.points.map { $0.id + "|" + $0.name + "|" + ($0.deletedAt ?? "") })
        out["knowledgeLinks"] = hash(p.knowledge.links.map { "\($0.key)|\($0.value.knowledgePointIds.joined(separator: ","))" })
        out["aiAnalyses"] = hash(p.aiAnalyses.map { $0.id + "|" + $0.questionRef + "|" + $0.updatedAt })
        out["examPlans"] = hash(p.examPlans.plans.map { $0.id + "|" + $0.name + "|" + $0.status })
        out["assets"] = hash(p.assets.items.map { $0.assetId + "|" + $0.path + "|" + $0.sha256 })
        if let d = try? PayloadJSON.encode(p.settings) { out["settings"] = HashUtil.sha256Hex(d) }
        if let d = try? PayloadJSON.encode(p.notifications) { out["notifications"] = HashUtil.sha256Hex(d) }
        if let d = try? PayloadJSON.encode(p.questionMerges) { out["questionMerges"] = HashUtil.sha256Hex(d) }
        if let d = try? PayloadJSON.encode(p.importTemplates) { out["importTemplates"] = HashUtil.sha256Hex(d) }
        out["studyPlan"] = hash([p.study.dailyPlan.updatedAt, String(p.study.dailyPlan.dailyQuestionTarget), p.study.dailyPlan.examDate])
        out["recentSearches"] = hash(p.study.recentSearches)
        return out
    }
}

/// 启动器：打开数据库 → 迁移 JSON（如需）→ 返回可用后端。
///
/// 状态机：not_started → in_progress → completed / failed。
/// - 失败时保留原 data.json 与错误报告，后续可用旧 JSON 后端继续运行（数据不丢）。
/// - 失败过的迁移下次启动会重新尝试（先清空半成品表，再整库写入并校验）。
enum StoreLauncher {
    static let dbFileName = "zhiyue.sqlite"
    private static let stateKey = "bootstrap_state"
    private static let reportKey = "migration_report"
    private static let digestKey = "migration_digest"

    static func boot(directory: URL = DataFile.directory) -> BootResult {
        let fm = FileManager.default
        let jsonURL = directory.appendingPathComponent("data.json")
        let dbURL = directory.appendingPathComponent(dbFileName)
        let hasJSON = fm.fileExists(atPath: jsonURL.path)

        var database: AppDatabase?
        var dbNote: String?
        do {
            if fm.fileExists(atPath: dbURL.path) {
                let db = try AppDatabase(path: dbURL.path)
                try db.migrate()
                guard try db.integrityCheck() else { throw PersistenceError.corrupted("PRAGMA integrity_check 未通过") }
                database = db
            } else {
                let db = try AppDatabase(path: dbURL.path)
                try db.migrate()
                database = db
            }
        } catch {
            // 数据库损坏：改名留档后重建，避免半成品或坏库阻塞启动。
            dbNote = "本地数据库不可用（" + error.localizedDescription + "），已另存损坏文件并重建。"
            archiveBrokenDatabase(dbURL, fm)
            do {
                let db = try AppDatabase(path: dbURL.path)
                try db.migrate()
                database = db
            } catch {
                dbNote = "本地数据库无法创建：" + error.localizedDescription
            }
        }
        guard let db = database else {
            return legacyFallback(jsonURL: jsonURL, hasJSON: hasJSON, note: dbNote)
        }

        do {
            let state = (try db.metaString(stateKey)) ?? "not_started"
            if state == "completed" {
                let payload = try GRDBPayloadBackend.loadPayload(from: db)
                return BootResult(backend: GRDBPayloadBackend(db: db), payload: payload,
                                  brokenNote: dbNote, usedDatabase: true)
            }
            if hasJSON {
                return try migrateJSON(db: db, jsonURL: jsonURL, directory: directory, note: dbNote)
            }
            // 全新安装：空库直接标记完成，示例题库由 AppStore 播种。
            try db.setMetaString(stateKey, "completed")
            return BootResult(backend: GRDBPayloadBackend(db: db), payload: DataPayload(),
                              brokenNote: dbNote, usedDatabase: true)
        } catch {
            // 兜底：SQLite 侧任何意外都退回旧 JSON 后端，绝不把空库当有效数据。
            if hasJSON {
                let note = "本地数据库初始化失败（" + error.localizedDescription + "），已回退到 data.json。"
                return legacyFallback(jsonURL: jsonURL, hasJSON: true, note: [dbNote, note].compactMap { $0 }.joined(separator: " "))
            }
            return BootResult(backend: GRDBPayloadBackend(db: db), payload: DataPayload(),
                              brokenNote: [dbNote, "本地数据库初始化失败：" + error.localizedDescription].compactMap { $0 }.joined(separator: " "),
                              locked: true, usedDatabase: true)
        }
    }

    // MARK: - 旧数据迁移

    private static func migrateJSON(db: AppDatabase, jsonURL: URL, directory: URL, note: String?) throws -> BootResult {
        let fm = FileManager.default
        var report = MigrationReport(state: "in_progress", startedAt: Clock.iso(), finishedAt: nil,
                                     sourceFile: jsonURL.lastPathComponent, sourceBytes: 0, backupFile: nil,
                                     digestBefore: [:], digestAfter: nil, counts: [:], error: nil)
        let raw: Data
        do {
            raw = try Data(contentsOf: jsonURL)
        } catch {
            // 读不到原文件：不动它，走回退让用户数据仍可读。
            throw PersistenceError.migrationFailed("读取 data.json 失败：" + error.localizedDescription)
        }
        report.sourceBytes = raw.count
        let payload: DataPayload
        do {
            payload = try JSONDecoder().decode(DataPayload.self, from: raw)
        } catch {
            // 原文件损坏：与旧版一致，改名留档后以空库启动并提示。
            let stamp = Clock.string().replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: " ", with: "_")
            let broken = directory.appendingPathComponent("data.broken-" + stamp + ".json")
            var brokenNote: String
            var locked = false
            do {
                try fm.moveItem(at: jsonURL, to: broken)
                brokenNote = "data.json 解析失败，原文件已另存为 " + broken.lastPathComponent
            } catch {
                brokenNote = "data.json 解析失败，且无法另存（" + error.localizedDescription + "），已暂停写入以免覆盖"
                locked = true
            }
            try? db.setMetaString(stateKey, "completed")
            return BootResult(backend: GRDBPayloadBackend(db: db), payload: DataPayload(),
                              brokenNote: [note, brokenNote].compactMap { $0 }.joined(separator: " "),
                              locked: locked, usedDatabase: true)
        }

        let before = PayloadDigest.digest(payload)
        report.digestBefore = before
        report.counts = PayloadDigest.counts(payload)

        // 迁移前自动备份：保留原 data.json 只读回滚材料（之后不再写入它）。
        let backupURL = directory.appendingPathComponent("data.json.pre-sqlite.bak")
        if !fm.fileExists(atPath: backupURL.path) {
            do { try raw.write(to: backupURL, options: .atomic) } catch {
                report.state = "failed"
                report.error = "迁移前备份失败：" + error.localizedDescription
                try? db.setMetaString(reportKey, String(data: (try? PayloadJSON.encode(report)) ?? Data(), encoding: .utf8))
                throw PersistenceError.migrationFailed(report.error ?? "备份失败")
            }
        }
        report.backupFile = backupURL.lastPathComponent

        do {
            var inProgress = report
            inProgress.state = "in_progress"
            try db.setMetaString(stateKey, "in_progress")
            try db.setMetaString(reportKey, String(data: try PayloadJSON.encode(inProgress), encoding: .utf8))

            let backend = GRDBPayloadBackend(db: db)
            try backend.replaceAll(payload)

            // 校验：重读后逐项摘要与数量必须一致，完整性检查通过才允许切换。
            let reloaded = try GRDBPayloadBackend.loadPayload(from: db)
            let after = PayloadDigest.digest(reloaded)
            guard after == before, PayloadDigest.counts(reloaded) == report.counts else {
                throw PersistenceError.migrationFailed("迁移后数据摘要不一致")
            }
            guard try db.integrityCheck() else {
                throw PersistenceError.migrationFailed("迁移后数据库完整性检查失败")
            }
            report.state = "completed"
            report.finishedAt = Clock.iso()
            report.digestAfter = after
            try db.setMetaString(stateKey, "completed")
            try db.setMetaString(reportKey, String(data: try PayloadJSON.encode(report), encoding: .utf8))
            try db.setMetaString(digestKey, String(data: try PayloadJSON.encode(after), encoding: .utf8))
            if let d = try? PayloadJSON.encode(report) {
                try? d.write(to: directory.appendingPathComponent("migration-report.json"), options: .atomic)
            }
            return BootResult(backend: backend, payload: reloaded, brokenNote: note,
                              migration: report, usedDatabase: true)
        } catch {
            // 失败：记录报告、清空半成品表、原 data.json 原封不动，交给旧 JSON 后端兜底。
            report.state = "failed"
            report.finishedAt = Clock.iso()
            report.error = error.localizedDescription
            try? db.setMetaString(stateKey, "failed")
            if let d = try? PayloadJSON.encode(report) {
                try? db.setMetaString(reportKey, String(data: d, encoding: .utf8))
                try? d.write(to: directory.appendingPathComponent("migration-report.json"), options: .atomic)
            }
            try? db.write { d in try GRDBPayloadBackend.deleteAllRows(d) }
            throw PersistenceError.migrationFailed(error.localizedDescription)
        }
    }

    private static func archiveBrokenDatabase(_ dbURL: URL, _ fm: FileManager) {
        let stamp = Clock.string().replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: " ", with: "_")
        for suffix in ["", "-wal", "-shm"] {
            let src = URL(fileURLWithPath: dbURL.path + suffix)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = URL(fileURLWithPath: dbURL.path + ".broken-" + stamp + suffix)
            try? fm.moveItem(at: src, to: dst)
        }
    }

    private static func legacyFallback(jsonURL: URL, hasJSON: Bool, note: String?) -> BootResult {
        var payload: DataPayload?
        var broken: String?
        var locked = false
        if hasJSON {
            do {
                payload = try JSONDecoder().decode(DataPayload.self, from: try Data(contentsOf: jsonURL))
            } catch {
                let dir = jsonURL.deletingLastPathComponent()
                let stamp = Clock.string().replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: " ", with: "_")
                let dst = dir.appendingPathComponent("data.broken-" + stamp + ".json")
                if (try? FileManager.default.moveItem(at: jsonURL, to: dst)) != nil {
                    broken = "data.json 解析失败，原文件已另存为 " + dst.lastPathComponent
                } else {
                    broken = "data.json 解析失败，且无法另存，已暂停写入以免覆盖"
                    locked = true
                }
            }
        }
        return BootResult(backend: LegacyJSONBackend(url: jsonURL), payload: payload,
                          brokenNote: [note, broken].compactMap { $0 }.joined(separator: " "),
                          locked: locked, usedDatabase: false)
    }

    /// 读取上次迁移报告（诊断页使用）。
    static func lastReport(directory: URL = DataFile.directory) -> MigrationReport? {
        let url = directory.appendingPathComponent("migration-report.json")
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(MigrationReport.self, from: d)
    }
}
