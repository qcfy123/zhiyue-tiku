import Foundation
import GRDB

/// AppStore 的持久化后端抽象。
///
/// 正常运行时是 SQLite（GRDB）；只有在数据库损坏且旧 JSON 仍可用时，才会退回旧 JSON 后端兜底。
/// JSON / ZIP / WebDAV 继续由 DataPayload 负责导入导出与跨端交换，不再是日常运行的主库。
protocol PayloadBackend: AnyObject, Sendable {
    /// 供界面与诊断展示的存储名称。
    var label: String { get }
    func load() throws -> DataPayload
    func save(_ payload: DataPayload, revisions: [String: Int]) throws
}

enum PersistenceError: LocalizedError {
    case corrupted(String)
    case migrationFailed(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .corrupted(let why): return "本地数据库损坏：" + why
        case .migrationFailed(let why): return "数据迁移失败：" + why
        case .writeFailed(let why): return "数据写入失败：" + why
        }
    }
}

/// 顶层集合的保存提示：只有 revision 没变的集合才允许跳过重建。
enum PayloadRevisionKey {
    static let papers = "papers"
    static let wrong = "wrong"
    static let records = "records"
}

enum PayloadJSON {
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try e.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}

// MARK: - 仅供元数据聚合的辅助结构

private struct PayloadMeta: Codable {
    var version: Int
    var questionSchemaVersion: Int
}

private struct StudyMisc: Codable {
    var studySchemaVersion: Int
    var recentSearches: [String]
}

private struct KnowledgeMeta: Codable {
    var knowledgeSchemaVersion: Int
}

private struct AssetsMeta: Codable {
    var assetSchemaVersion: Int
}

private struct ExamPlanMeta: Codable {
    var examPlanSchemaVersion: Int
    var activePlanId: String
}

// MARK: - SQLite 后端（GRDB）

final class GRDBPayloadBackend: PayloadBackend, @unchecked Sendable {
    private struct RowState: Equatable {
        var ord: Int
        var data: Data
    }

    private struct Snapshot {
        var tables: [String: [String: RowState]] = [:]
        var meta: [String: Data] = [:]
    }

    let db: AppDatabase
    var label: String { "SQLite" }

    private let lock = NSLock()
    private var baseline = Snapshot()
    private var baselineSet = false
    private var baselineRevisions: [String: Int] = [:]

    init(db: AppDatabase) {
        self.db = db
    }

    // MARK: 读

    func load() throws -> DataPayload {
        lock.lock()
        defer { lock.unlock() }
        let payload = try Self.loadPayload(from: db)
        baseline = Self.computeSnapshot(payload, revisions: nil, baseline: Snapshot(), baselineRevisions: [:])
        baselineSet = true
        baselineRevisions = [:]
        return payload
    }

    static func loadPayload(from db: AppDatabase) throws -> DataPayload {
        var p = DataPayload()
        try db.read { database in
            let dec = JSONDecoder()

            func rows(_ sql: String) throws -> [Row] {
                try Row.fetchAll(database, sql: sql)
            }
            func data(_ row: Row?, _ col: String = "payload") -> Data? {
                guard let row else { return nil }
                return Data.fromDatabaseValue(row[col])
            }

            // 试卷与题目（order 保留原数组顺序）
            p.papers = try rows("SELECT payload FROM papers ORDER BY ord ASC, id ASC").compactMap { row in
                data(row).flatMap { try? dec.decode(Paper.self, from: $0) }
            }
            p.wrong = try rows("SELECT payload FROM wrong_items ORDER BY ord ASC, id ASC").compactMap { row in
                data(row).flatMap { try? dec.decode(WrongItem.self, from: $0) }
            }
            p.records = try rows("SELECT payload FROM exam_records ORDER BY ord ASC, id ASC").compactMap { row in
                data(row).flatMap { try? dec.decode(ExamRecord.self, from: $0) }
            }
            var attempts: [String: Attempt] = [:]
            for row in try rows("SELECT id, payload FROM attempts ORDER BY id ASC") {
                guard let id = String.fromDatabaseValue(row["id"]), let d = data(row),
                      let a = try? dec.decode(Attempt.self, from: d) else { continue }
                attempts[id] = a
            }
            p.attempts = attempts

            var chats: [String: ChatSession] = [:]
            for row in try rows("SELECT id, payload FROM chat_sessions ORDER BY id ASC") {
                guard let id = String.fromDatabaseValue(row["id"]), let d = data(row),
                      let s = try? dec.decode(ChatSession.self, from: d) else { continue }
                chats[id] = s
            }
            p.chats = chats

            // 学习数据
            var study = StudyData()
            var uqs: [String: UserQuestionState] = [:]
            for row in try rows("SELECT ref, payload FROM user_question_states ORDER BY ref ASC") {
                guard let ref = String.fromDatabaseValue(row["ref"]), let d = data(row),
                      let st = try? dec.decode(UserQuestionState.self, from: d) else { continue }
                uqs[ref] = st
            }
            study.userQuestionStates = uqs
            study.collections = try rows("SELECT payload FROM collections ORDER BY ord ASC, id ASC").compactMap { row in
                data(row).flatMap { try? dec.decode(StudyCollection.self, from: $0) }
            }
            var items: [String: CollectionItem] = [:]
            for row in try rows("SELECT key, payload FROM collection_items ORDER BY key ASC") {
                guard let k = String.fromDatabaseValue(row["key"]), let d = data(row),
                      let it = try? dec.decode(CollectionItem.self, from: d) else { continue }
                items[k] = it
            }
            study.collectionItems = items
            var reviewStates: [String: ReviewState] = [:]
            for row in try rows("SELECT ref, payload FROM review_states ORDER BY ref ASC") {
                guard let ref = String.fromDatabaseValue(row["ref"]), let d = data(row),
                      let st = try? dec.decode(ReviewState.self, from: d) else { continue }
                reviewStates[ref] = st
            }
            study.reviewStates = reviewStates
            study.reviewEvents = try rows("SELECT payload FROM review_events ORDER BY ord ASC, id ASC").compactMap { row in
                data(row).flatMap { try? dec.decode(ReviewEvent.self, from: $0) }
            }
            var daily: [String: DailyStudyRecord] = [:]
            for row in try rows("SELECT date, payload FROM daily_records ORDER BY date ASC") {
                guard let day = String.fromDatabaseValue(row["date"]), let d = data(row),
                      let rec = try? dec.decode(DailyStudyRecord.self, from: d) else { continue }
                daily[day] = rec
            }
            study.dailyRecords = daily
            if let d = data(try singleMeta(database, "study_plan"), "value"),
               let plan = try? dec.decode(DailyPlanConfig.self, from: d) {
                study.dailyPlan = plan
            }
            if let d = data(try singleMeta(database, "study_misc"), "value"),
               let misc = try? dec.decode(StudyMisc.self, from: d) {
                study.studySchemaVersion = misc.studySchemaVersion
                study.recentSearches = misc.recentSearches
            }
            p.study = study

            // 知识点
            var knowledge = KnowledgeData()
            knowledge.points = try rows("SELECT payload FROM knowledge_points ORDER BY ord ASC, id ASC").compactMap { row in
                data(row).flatMap { try? dec.decode(KnowledgePoint.self, from: $0) }
            }
            var links: [String: QuestionKnowledgeLink] = [:]
            for row in try rows("SELECT key, payload FROM question_knowledge ORDER BY key ASC") {
                guard let k = String.fromDatabaseValue(row["key"]), let d = data(row),
                      let l = try? dec.decode(QuestionKnowledgeLink.self, from: d) else { continue }
                links[k] = l
            }
            knowledge.links = links
            if let d = data(try singleMeta(database, "knowledge_meta"), "value"),
               let meta = try? dec.decode(KnowledgeMeta.self, from: d) {
                knowledge.knowledgeSchemaVersion = meta.knowledgeSchemaVersion
            }
            p.knowledge = knowledge

            p.aiAnalyses = try rows("SELECT payload FROM ai_analyses ORDER BY ord ASC, id ASC").compactMap { row in
                data(row).flatMap { try? dec.decode(WrongAnswerAnalysis.self, from: $0) }
            }

            var plans = ExamPlanData()
            plans.plans = try rows("SELECT payload FROM exam_plans ORDER BY ord ASC, id ASC").compactMap { row in
                data(row).flatMap { try? dec.decode(ExamPlan.self, from: $0) }
            }
            if let d = data(try singleMeta(database, "exam_plan_meta"), "value"),
               let meta = try? dec.decode(ExamPlanMeta.self, from: d) {
                plans.examPlanSchemaVersion = meta.examPlanSchemaVersion
                plans.activePlanId = meta.activePlanId
            }
            p.examPlans = plans

            var assets = AssetIndex()
            assets.items = try rows("SELECT payload FROM assets ORDER BY ord ASC, assetId ASC").compactMap { row in
                data(row).flatMap { try? dec.decode(AssetMeta.self, from: $0) }
            }
            if let d = data(try singleMeta(database, "assets_meta"), "value"),
               let meta = try? dec.decode(AssetsMeta.self, from: d) {
                assets.assetSchemaVersion = meta.assetSchemaVersion
            }
            p.assets = assets

            // 其余元数据
            func metaValue<T: Decodable>(_ key: String, _ type: T.Type, _ fallback: T) -> T {
                guard let row = try? singleMeta(database, key), let d = data(row, "value"),
                      let v = try? dec.decode(type, from: d) else { return fallback }
                return v
            }
            let pm = metaValue("payload_meta", PayloadMeta.self, PayloadMeta(version: p.version, questionSchemaVersion: p.questionSchemaVersion))
            p.version = pm.version
            p.questionSchemaVersion = pm.questionSchemaVersion
            p.settings = metaValue("settings", Settings.self, Settings())
            p.notifications = metaValue("notifications", NotificationPrefs.self, NotificationPrefs.defaults())
            p.questionMerges = metaValue("questionMerges", [String: QuestionMerge].self, [:])
            p.importTemplates = metaValue("importTemplates", [String: [String: String]].self, [:])
        }
        return p
    }

    private static func singleMeta(_ db: Database, _ key: String) throws -> Row? {
        try Row.fetchOne(db, sql: "SELECT value FROM app_meta WHERE key = ?", arguments: [key])
    }

    // MARK: 写（增量 diff）

    func save(_ payload: DataPayload, revisions: [String: Int] = [:]) throws {
        lock.lock()
        defer { lock.unlock() }
        let new = Self.computeSnapshot(payload, revisions: baselineSet ? revisions : nil,
                                       baseline: baseline, baselineRevisions: baselineRevisions)
        let old = baselineSet ? baseline : Snapshot()
        try db.write { database in
            try Self.applyDiff(database, payload: payload, old: old, new: new)
        }
        baseline = new
        baselineSet = true
        baselineRevisions = revisions
    }

    /// 迁移安装：清空全部表后一次性写入并建立基线（单事务）。
    func replaceAll(_ payload: DataPayload) throws {
        lock.lock()
        defer { lock.unlock() }
        let snap = Self.computeSnapshot(payload, revisions: nil, baseline: Snapshot(), baselineRevisions: [:])
        try db.write { database in
            try Self.deleteAllRows(database)
            try Self.applyDiff(database, payload: payload, old: Snapshot(), new: snap)
        }
        baseline = snap
        baselineSet = true
        baselineRevisions = [:]
    }

    static func deleteAllRows(_ db: Database) throws {
        let tables = ["papers", "questions", "wrong_items", "exam_records", "record_items", "attempts",
                      "user_question_states", "collections", "collection_items", "review_states",
                      "review_events", "daily_records", "chat_sessions", "chat_messages",
                      "knowledge_points", "question_knowledge", "ai_analyses", "exam_plans",
                      "assets", "app_meta", "sync_metadata"]
        for t in tables {
            try db.execute(sql: "DELETE FROM \(t)")
        }
    }

    private static func computeSnapshot(_ p: DataPayload, revisions: [String: Int]?,
                                        baseline: Snapshot, baselineRevisions: [String: Int]) -> Snapshot {
        var snap = Snapshot()
        func skipped(_ key: String, _ token: String) -> Bool {
            guard let revisions, let cur = revisions[token] else { return false }
            return baselineRevisions[token] == cur && baseline.tables[key] != nil
        }
        func rows<T: Encodable>(_ values: [T], key: (T) -> String, revisionKey: String? = nil, table: String) -> [String: RowState] {
            if let rk = revisionKey, skipped(table, rk) { return baseline.tables[table] ?? [:] }
            var out: [String: RowState] = [:]
            out.reserveCapacity(values.count)
            for (i, v) in values.enumerated() {
                guard let d = try? PayloadJSON.encode(v) else { continue }
                out[key(v)] = RowState(ord: i, data: d)
            }
            return out
        }
        func dictRows<T: Encodable>(_ values: [String: T], table: String) -> [String: RowState] {
            var out: [String: RowState] = [:]
            out.reserveCapacity(values.count)
            for (k, v) in values {
                guard let d = try? PayloadJSON.encode(v) else { continue }
                out[k] = RowState(ord: 0, data: d)
            }
            return out
        }

        snap.tables["papers"] = rows(p.papers, key: { $0.id }, revisionKey: PayloadRevisionKey.papers, table: "papers")
        snap.tables["wrong"] = rows(p.wrong, key: { $0.id }, revisionKey: PayloadRevisionKey.wrong, table: "wrong")
        snap.tables["records"] = rows(p.records, key: { $0.id }, revisionKey: PayloadRevisionKey.records, table: "records")
        snap.tables["attempts"] = dictRows(p.attempts, table: "attempts")
        snap.tables["uqs"] = dictRows(p.study.userQuestionStates, table: "uqs")
        snap.tables["collections"] = rows(p.study.collections, key: { $0.id }, table: "collections")
        snap.tables["collectionItems"] = dictRows(p.study.collectionItems, table: "collectionItems")
        snap.tables["reviewStates"] = dictRows(p.study.reviewStates, table: "reviewStates")
        snap.tables["reviewEvents"] = rows(p.study.reviewEvents, key: { $0.id }, table: "reviewEvents")
        snap.tables["dailyRecords"] = dictRows(p.study.dailyRecords, table: "dailyRecords")
        snap.tables["chats"] = dictRows(p.chats, table: "chats")
        snap.tables["knowledge"] = rows(p.knowledge.points, key: { $0.id }, table: "knowledge")
        snap.tables["knowledgeLinks"] = dictRows(p.knowledge.links, table: "knowledgeLinks")
        snap.tables["analyses"] = rows(p.aiAnalyses, key: { $0.id }, table: "analyses")
        snap.tables["examPlans"] = rows(p.examPlans.plans, key: { $0.id }, table: "examPlans")
        snap.tables["assets"] = rows(p.assets.items, key: { $0.assetId }, table: "assets")

        func put<T: Encodable>(_ key: String, _ v: T) {
            if let d = try? PayloadJSON.encode(v) { snap.meta[key] = d }
        }
        put("payload_meta", PayloadMeta(version: p.version, questionSchemaVersion: p.questionSchemaVersion))
        put("settings", p.settings)
        put("notifications", p.notifications)
        put("questionMerges", p.questionMerges)
        put("importTemplates", p.importTemplates)
        put("study_plan", p.study.dailyPlan)
        put("study_misc", StudyMisc(studySchemaVersion: p.study.studySchemaVersion, recentSearches: p.study.recentSearches))
        put("knowledge_meta", KnowledgeMeta(knowledgeSchemaVersion: p.knowledge.knowledgeSchemaVersion))
        put("assets_meta", AssetsMeta(assetSchemaVersion: p.assets.assetSchemaVersion))
        put("exam_plan_meta", ExamPlanMeta(examPlanSchemaVersion: p.examPlans.examPlanSchemaVersion, activePlanId: p.examPlans.activePlanId))
        return snap
    }

    // MARK: 落库

    private static func upsertRow(_ db: Database, table: String, keyColumn: String,
                                  cols: [String: (any DatabaseValueConvertible)?]) throws {
        let names = cols.keys.sorted()
        let placeholders = names.map { ":" + $0 }.joined(separator: ", ")
        let updates = names.filter { $0 != keyColumn }.map { "\($0) = excluded.\($0)" }.joined(separator: ", ")
        let sql = "INSERT INTO \(table) (\(names.joined(separator: ", "))) VALUES (\(placeholders)) ON CONFLICT(\(keyColumn)) DO UPDATE SET \(updates)"
        try db.execute(sql: sql, arguments: StatementArguments(cols))
    }

    /// 复合主键子表（questions / record_items / chat_messages）：调用前已整组删除，直接插入。
    private static func insertRow(_ db: Database, table: String, cols: [String: (any DatabaseValueConvertible)?]) throws {
        let names = cols.keys.sorted()
        let placeholders = names.map { ":" + $0 }.joined(separator: ", ")
        let sql = "INSERT INTO \(table) (\(names.joined(separator: ", "))) VALUES (\(placeholders))"
        try db.execute(sql: sql, arguments: StatementArguments(cols))
    }

    private static func diffRows(_ new: [String: RowState], _ old: [String: RowState]) -> (up: [String: RowState], del: [String]) {
        var up: [String: RowState] = [:]
        var del: [String] = []
        for (k, v) in new where old[k] != v { up[k] = v }
        for k in old.keys where new[k] == nil { del.append(k) }
        return (up, del)
    }

    private static func applyDiff(_ db: Database, payload: DataPayload, old: Snapshot, new: Snapshot) throws {
        // papers + questions
        do {
            let d = diffRows(new.tables["papers"] ?? [:], old.tables["papers"] ?? [:])
            for id in d.del {
                try db.execute(sql: "DELETE FROM questions WHERE paperId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM papers WHERE id = ?", arguments: [id])
            }
            let byId = Dictionary(payload.papers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (id, st) in d.up {
                guard let p = byId[id] else { continue }
                let cols: [String: (any DatabaseValueConvertible)?] = [
                    "id": p.id, "title": p.title, "subject": p.subject, "duration": p.duration,
                    "updatedAt": p.updatedAt, "ord": st.ord, "payload": st.data
                ]
                try upsertRow(db, table: "papers", keyColumn: "id", cols: cols)
                try db.execute(sql: "DELETE FROM questions WHERE paperId = ?", arguments: [id])
                for (i, q) in p.questions.enumerated() {
                    guard let qd = try? PayloadJSON.encode(q) else { continue }
                    let qcols: [String: (any DatabaseValueConvertible)?] = [
                        "paperId": p.id, "questionId": q.id, "ord": i,
                        "type": q.type.rawValue, "question": q.question, "answer": q.answer,
                        "score": q.score, "payload": qd
                    ]
                    try insertRow(db, table: "questions", cols: qcols)
                }
            }
        }
        // wrong
        do {
            let d = diffRows(new.tables["wrong"] ?? [:], old.tables["wrong"] ?? [:])
            for id in d.del { try db.execute(sql: "DELETE FROM wrong_items WHERE id = ?", arguments: [id]) }
            let byId = Dictionary(payload.wrong.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (id, st) in d.up {
                guard let w = byId[id] else { continue }
                try upsertRow(db, table: "wrong_items", keyColumn: "id", cols: [
                    "id": w.id, "key": w.key, "paperId": w.paperId, "questionId": w.question.id,
                    "mastered": w.mastered ? 1 : 0, "lastAt": w.lastAt, "updatedAt": w.updatedAt,
                    "ord": st.ord, "payload": st.data
                ])
            }
        }
        // records + record_items
        do {
            let d = diffRows(new.tables["records"] ?? [:], old.tables["records"] ?? [:])
            for id in d.del {
                try db.execute(sql: "DELETE FROM record_items WHERE recordId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM exam_records WHERE id = ?", arguments: [id])
            }
            let byId = Dictionary(payload.records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (id, st) in d.up {
                guard let r = byId[id] else { continue }
                try upsertRow(db, table: "exam_records", keyColumn: "id", cols: [
                    "id": r.id, "paperId": r.paperId, "mode": r.mode, "endAt": r.endAt,
                    "ord": st.ord, "payload": st.data
                ])
                try db.execute(sql: "DELETE FROM record_items WHERE recordId = ?", arguments: [id])
                for (i, it) in r.items.enumerated() {
                    guard let idata = try? PayloadJSON.encode(it) else { continue }
                    let ref = QuestionRef.make(r.paperId, it.id)
                    let icols: [String: (any DatabaseValueConvertible)?] = [
                        "recordId": r.id, "itemId": it.id, "questionRef": ref,
                        "correct": it.correct.map { $0 ? 1 : 0 }, "ord": i, "payload": idata
                    ]
                    try insertRow(db, table: "record_items", cols: icols)
                }
            }
        }
        // attempts
        do {
            let d = diffRows(new.tables["attempts"] ?? [:], old.tables["attempts"] ?? [:])
            for id in d.del { try db.execute(sql: "DELETE FROM attempts WHERE id = ?", arguments: [id]) }
            for (id, st) in d.up {
                guard let a = payload.attempts[id] else { continue }
                try upsertRow(db, table: "attempts", keyColumn: "id", cols: [
                    "id": id, "paperId": a.paperId, "mode": a.mode,
                    "savedAt": a.savedAt.timeIntervalSince1970, "payload": st.data
                ])
            }
        }
        // 学习数据
        do {
            let d = diffRows(new.tables["uqs"] ?? [:], old.tables["uqs"] ?? [:])
            for ref in d.del { try db.execute(sql: "DELETE FROM user_question_states WHERE ref = ?", arguments: [ref]) }
            for (ref, st) in d.up {
                guard let s = payload.study.userQuestionStates[ref] else { continue }
                try upsertRow(db, table: "user_question_states", keyColumn: "ref", cols: [
                    "ref": ref, "isFavorite": s.isFavorite ? 1 : 0, "difficulty": s.difficulty,
                    "updatedAt": s.updatedAt, "payload": st.data
                ])
            }
        }
        do {
            let d = diffRows(new.tables["collections"] ?? [:], old.tables["collections"] ?? [:])
            for id in d.del { try db.execute(sql: "DELETE FROM collections WHERE id = ?", arguments: [id]) }
            let byId = Dictionary(payload.study.collections.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (id, st) in d.up {
                guard let c = byId[id] else { continue }
                try upsertRow(db, table: "collections", keyColumn: "id", cols: [
                    "id": c.id, "name": c.name, "updatedAt": c.updatedAt,
                    "deletedAt": c.deletedAt, "ord": st.ord, "payload": st.data
                ])
            }
        }
        do {
            let d = diffRows(new.tables["collectionItems"] ?? [:], old.tables["collectionItems"] ?? [:])
            for k in d.del { try db.execute(sql: "DELETE FROM collection_items WHERE key = ?", arguments: [k]) }
            for (k, st) in d.up {
                guard let it = payload.study.collectionItems[k] else { continue }
                try upsertRow(db, table: "collection_items", keyColumn: "key", cols: [
                    "key": k, "collectionId": it.collectionId, "questionRef": it.questionRef,
                    "deletedAt": it.deletedAt, "ord": st.ord, "payload": st.data
                ])
            }
        }
        do {
            let d = diffRows(new.tables["reviewStates"] ?? [:], old.tables["reviewStates"] ?? [:])
            for ref in d.del { try db.execute(sql: "DELETE FROM review_states WHERE ref = ?", arguments: [ref]) }
            for (ref, st) in d.up {
                guard let s = payload.study.reviewStates[ref] else { continue }
                try upsertRow(db, table: "review_states", keyColumn: "ref", cols: [
                    "ref": ref, "nextReviewAt": s.nextReviewAt, "updatedAt": s.updatedAt, "payload": st.data
                ])
            }
        }
        do {
            let d = diffRows(new.tables["reviewEvents"] ?? [:], old.tables["reviewEvents"] ?? [:])
            for id in d.del { try db.execute(sql: "DELETE FROM review_events WHERE id = ?", arguments: [id]) }
            let byId = Dictionary(payload.study.reviewEvents.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (id, st) in d.up {
                guard let e = byId[id] else { continue }
                try upsertRow(db, table: "review_events", keyColumn: "id", cols: [
                    "id": e.id, "questionRef": e.questionRef, "reviewedAt": e.reviewedAt,
                    "ord": st.ord, "payload": st.data
                ])
            }
        }
        do {
            let d = diffRows(new.tables["dailyRecords"] ?? [:], old.tables["dailyRecords"] ?? [:])
            for day in d.del { try db.execute(sql: "DELETE FROM daily_records WHERE date = ?", arguments: [day]) }
            for (day, st) in d.up {
                try upsertRow(db, table: "daily_records", keyColumn: "date", cols: ["date": day, "payload": st.data])
            }
        }
        // AI 会话 + 消息
        do {
            let d = diffRows(new.tables["chats"] ?? [:], old.tables["chats"] ?? [:])
            for id in d.del {
                try db.execute(sql: "DELETE FROM chat_messages WHERE sessionId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM chat_sessions WHERE id = ?", arguments: [id])
            }
            for (id, st) in d.up {
                guard let s = payload.chats[id] else { continue }
                try upsertRow(db, table: "chat_sessions", keyColumn: "id", cols: [
                    "id": id, "kind": s.kind, "title": s.title, "updatedAt": s.updatedAt,
                    "archived": s.archived ? 1 : 0, "payload": st.data
                ])
                try db.execute(sql: "DELETE FROM chat_messages WHERE sessionId = ?", arguments: [id])
                for (i, m) in s.turns.enumerated() {
                    guard let md = try? PayloadJSON.encode(m) else { continue }
                    let mcols: [String: (any DatabaseValueConvertible)?] = [
                        "sessionId": id, "ord": i, "turnId": m.turnId, "role": m.role,
                        "failed": m.failed ? 1 : 0, "partial": m.partial ? 1 : 0, "payload": md
                    ]
                    try insertRow(db, table: "chat_messages", cols: mcols)
                }
            }
        }
        // 知识点
        do {
            let d = diffRows(new.tables["knowledge"] ?? [:], old.tables["knowledge"] ?? [:])
            for id in d.del { try db.execute(sql: "DELETE FROM knowledge_points WHERE id = ?", arguments: [id]) }
            let byId = Dictionary(payload.knowledge.points.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (id, st) in d.up {
                guard let k = byId[id] else { continue }
                try upsertRow(db, table: "knowledge_points", keyColumn: "id", cols: [
                    "id": id, "name": k.name, "parentId": k.parentId, "deletedAt": k.deletedAt,
                    "ord": st.ord, "payload": st.data
                ])
            }
        }
        do {
            let d = diffRows(new.tables["knowledgeLinks"] ?? [:], old.tables["knowledgeLinks"] ?? [:])
            for k in d.del { try db.execute(sql: "DELETE FROM question_knowledge WHERE key = ?", arguments: [k]) }
            for (k, st) in d.up {
                guard let l = payload.knowledge.links[k] else { continue }
                try upsertRow(db, table: "question_knowledge", keyColumn: "key", cols: [
                    "key": k, "questionRef": l.questionRef, "ord": st.ord, "payload": st.data
                ])
            }
        }
        // AI 分析 / 备考 / 资源
        do {
            let d = diffRows(new.tables["analyses"] ?? [:], old.tables["analyses"] ?? [:])
            for id in d.del { try db.execute(sql: "DELETE FROM ai_analyses WHERE id = ?", arguments: [id]) }
            let byId = Dictionary(payload.aiAnalyses.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (id, st) in d.up {
                guard let a = byId[id] else { continue }
                try upsertRow(db, table: "ai_analyses", keyColumn: "id", cols: [
                    "id": id, "questionRef": a.questionRef, "ord": st.ord, "payload": st.data
                ])
            }
        }
        do {
            let d = diffRows(new.tables["examPlans"] ?? [:], old.tables["examPlans"] ?? [:])
            for id in d.del { try db.execute(sql: "DELETE FROM exam_plans WHERE id = ?", arguments: [id]) }
            let byId = Dictionary(payload.examPlans.plans.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (id, st) in d.up {
                guard let p = byId[id] else { continue }
                try upsertRow(db, table: "exam_plans", keyColumn: "id", cols: [
                    "id": id, "status": p.status, "examAt": p.examAt, "ord": st.ord, "payload": st.data
                ])
            }
        }
        do {
            let d = diffRows(new.tables["assets"] ?? [:], old.tables["assets"] ?? [:])
            for id in d.del { try db.execute(sql: "DELETE FROM assets WHERE assetId = ?", arguments: [id]) }
            let byId = Dictionary(payload.assets.items.map { ($0.assetId, $0) }, uniquingKeysWith: { a, _ in a })
            for (id, st) in d.up {
                guard let a = byId[id] else { continue }
                try upsertRow(db, table: "assets", keyColumn: "assetId", cols: [
                    "assetId": id, "path": a.path, "ownerType": a.ownerType, "ownerRef": a.ownerRef,
                    "role": a.role, "mimeType": a.mimeType, "size": a.size, "sha256": a.sha256,
                    "ord": st.ord, "payload": st.data
                ])
            }
        }
        // 元数据
        for (k, d) in new.meta where old.meta[k] != d {
            try db.execute(sql: "INSERT INTO app_meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                           arguments: [k, d])
        }
        for k in old.meta.keys where new.meta[k] == nil {
            try db.execute(sql: "DELETE FROM app_meta WHERE key = ?", arguments: [k])
        }
    }
}

// MARK: - 旧 JSON 后端（仅回退用）

final class LegacyJSONBackend: PayloadBackend, @unchecked Sendable {
    let url: URL
    var label: String { "JSON（回退）" }
    private let lock = NSLock()

    init(url: URL) {
        self.url = url
    }

    func load() throws -> DataPayload {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(DataPayload.self, from: data)
    }

    func save(_ payload: DataPayload, revisions: [String: Int] = [:]) throws {
        lock.lock()
        defer { lock.unlock() }
        let data = try JSONEncoder().encode(payload)
        try data.write(to: url, options: .atomic)
    }
}
