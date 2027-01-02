import Foundation
import GRDB

// MARK: - 读取辅助

enum RepoRead {
    static func decodeRows<T: Decodable>(_ type: T.Type, _ db: Database, sql: String,
                                         arguments: StatementArguments = []) throws -> [T] {
        let dec = JSONDecoder()
        let rows = try Row.fetchAll(db, sql: sql, arguments: arguments)
        return rows.compactMap { row in
            guard let d = Data.fromDatabaseValue(row["payload"]),
                  let v = try? dec.decode(T.self, from: d) else { return nil }
            return v
        }
    }

    static func decodeOne<T: Decodable>(_ type: T.Type, _ db: Database, sql: String,
                                        arguments: StatementArguments = []) throws -> T? {
        try decodeRows(type, db, sql: sql, arguments: arguments).first
    }

    static func meta<T: Decodable>(_ type: T.Type, _ db: Database, _ key: String) throws -> T? {
        guard let data = try Data.fetchOne(db, sql: "SELECT value FROM app_meta WHERE key = ?", arguments: [key]) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func putMeta<T: Encodable>(_ db: Database, _ key: String, _ value: T) throws {
        let data = try PayloadJSON.encode(value)
        try db.execute(sql: "INSERT INTO app_meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                       arguments: [key, data])
    }
}

// MARK: - Repository 协议（Feature 只依赖这些接口）

protocol PaperRepository: Sendable {
    func allPapers() throws -> [Paper]
    func paper(id: String) throws -> Paper?
    func totalQuestionCount() throws -> Int
    func findQuestions(keyword: String, limit: Int) throws -> [Question]
}

protocol AttemptRepository: Sendable {
    func allAttempts() throws -> [Attempt]
    func latestAttempt(paperId: String, mode: String) throws -> Attempt?
    func save(_ attempt: Attempt) throws
    func delete(id: String) throws
}

protocol RecordRepository: Sendable {
    func recentRecords(limit: Int) throws -> [ExamRecord]
    func record(id: String) throws -> ExamRecord?
    func recordsCount() throws -> Int
}

protocol ChatRepository: Sendable {
    func sessions(includeArchived: Bool) throws -> [ChatSession]
    func session(id: String) throws -> ChatSession?
    func save(_ session: ChatSession) throws
    func delete(id: String) throws
}

protocol StudyRepository: Sendable {
    func userState(ref: String) throws -> UserQuestionState?
    func favoriteRefs() throws -> [String]
    func activeCollections() throws -> [StudyCollection]
    func collectionItems(collectionId: String) throws -> [CollectionItem]
    func dueReviewStates(before: String, limit: Int) throws -> [ReviewState]
    func reviewEvents(questionRef: String) throws -> [ReviewEvent]
    func dailyRecord(date: String) throws -> DailyStudyRecord?
    func dailyRecordCount() throws -> Int
}

protocol SettingsRepository: Sendable {
    func loadSettings() throws -> Settings
    func saveSettings(_ settings: Settings) throws
}

protocol AssetRepository: Sendable {
    func allAssets() throws -> [AssetMeta]
    func assets(ownerRef: String) throws -> [AssetMeta]
    func asset(assetId: String) throws -> AssetMeta?
}

protocol SyncMetadataRepository: Sendable {
    func value(forKey key: String) throws -> String?
    func setValue(_ value: String, forKey key: String) throws
}

// MARK: - GRDB 实现

struct GRDBPaperRepository: PaperRepository {
    let db: AppDatabase

    func allPapers() throws -> [Paper] {
        try db.read { d in try RepoRead.decodeRows(Paper.self, d, sql: "SELECT payload FROM papers ORDER BY ord ASC, id ASC") }
    }

    func paper(id: String) throws -> Paper? {
        try db.read { d in
            try RepoRead.decodeOne(Paper.self, d, sql: "SELECT payload FROM papers WHERE id = ?", arguments: [id])
        }
    }

    func totalQuestionCount() throws -> Int {
        try db.read { d in try Int.fetchOne(d, sql: "SELECT COUNT(*) FROM questions") ?? 0 }
    }

    func findQuestions(keyword: String, limit: Int) throws -> [Question] {
        let k = "%" + keyword + "%"
        return try db.read { d in
            try RepoRead.decodeRows(Question.self, d,
                                    sql: "SELECT payload FROM questions WHERE question LIKE ? OR answer LIKE ? ORDER BY paperId ASC, ord ASC LIMIT ?",
                                    arguments: [k, k, max(1, limit)])
        }
    }
}

struct GRDBAttemptRepository: AttemptRepository {
    let db: AppDatabase

    func allAttempts() throws -> [Attempt] {
        try db.read { d in try RepoRead.decodeRows(Attempt.self, d, sql: "SELECT payload FROM attempts ORDER BY savedAt DESC") }
    }

    func latestAttempt(paperId: String, mode: String) throws -> Attempt? {
        try db.read { d in
            try RepoRead.decodeOne(Attempt.self, d,
                                   sql: "SELECT payload FROM attempts WHERE paperId = ? AND mode = ? ORDER BY savedAt DESC LIMIT 1",
                                   arguments: [paperId, mode])
        }
    }

    func save(_ attempt: Attempt) throws {
        let data = try PayloadJSON.encode(attempt)
        try db.write { d in
            try d.execute(sql: """
                INSERT INTO attempts (id, paperId, mode, savedAt, payload) VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET paperId = excluded.paperId, mode = excluded.mode,
                    savedAt = excluded.savedAt, payload = excluded.payload
                """, arguments: [attempt.id, attempt.paperId, attempt.mode, attempt.savedAt.timeIntervalSince1970, data])
        }
    }

    func delete(id: String) throws {
        try db.write { d in try d.execute(sql: "DELETE FROM attempts WHERE id = ?", arguments: [id]) }
    }
}

struct GRDBRecordRepository: RecordRepository {
    let db: AppDatabase

    func recentRecords(limit: Int) throws -> [ExamRecord] {
        try db.read { d in
            try RepoRead.decodeRows(ExamRecord.self, d, sql: "SELECT payload FROM exam_records ORDER BY endAt DESC, ord ASC LIMIT ?",
                                    arguments: [max(1, limit)])
        }
    }

    func record(id: String) throws -> ExamRecord? {
        try db.read { d in
            try RepoRead.decodeOne(ExamRecord.self, d, sql: "SELECT payload FROM exam_records WHERE id = ?", arguments: [id])
        }
    }

    func recordsCount() throws -> Int {
        try db.read { d in try Int.fetchOne(d, sql: "SELECT COUNT(*) FROM exam_records") ?? 0 }
    }
}

struct GRDBChatRepository: ChatRepository {
    let db: AppDatabase

    func sessions(includeArchived: Bool) throws -> [ChatSession] {
        try db.read { d in
            let sql = includeArchived
                ? "SELECT payload FROM chat_sessions ORDER BY updatedAt DESC"
                : "SELECT payload FROM chat_sessions WHERE archived = 0 ORDER BY updatedAt DESC"
            return try RepoRead.decodeRows(ChatSession.self, d, sql: sql)
        }
    }

    func session(id: String) throws -> ChatSession? {
        try db.read { d in
            try RepoRead.decodeOne(ChatSession.self, d, sql: "SELECT payload FROM chat_sessions WHERE id = ?", arguments: [id])
        }
    }

    func save(_ session: ChatSession) throws {
        let data = try PayloadJSON.encode(session)
        let messages: [(Int, Data)] = session.turns.enumerated().compactMap { i, m in
            (try? PayloadJSON.encode(m)).map { (i, $0) }
        }
        try db.write { d in
            try d.execute(sql: """
                INSERT INTO chat_sessions (id, kind, title, updatedAt, archived, payload) VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET kind = excluded.kind, title = excluded.title,
                    updatedAt = excluded.updatedAt, archived = excluded.archived, payload = excluded.payload
                """, arguments: [session.id, session.kind, session.title, session.updatedAt, session.archived ? 1 : 0, data])
            try d.execute(sql: "DELETE FROM chat_messages WHERE sessionId = ?", arguments: [session.id])
            for (i, m) in session.turns.enumerated() {
                guard i < messages.count else { continue }
                try d.execute(sql: "INSERT INTO chat_messages (sessionId, ord, turnId, role, failed, partial, payload) VALUES (?, ?, ?, ?, ?, ?, ?)",
                              arguments: [session.id, i, m.turnId, m.role, m.failed ? 1 : 0, m.partial ? 1 : 0, messages[i].1])
            }
        }
    }

    func delete(id: String) throws {
        try db.write { d in
            try d.execute(sql: "DELETE FROM chat_messages WHERE sessionId = ?", arguments: [id])
            try d.execute(sql: "DELETE FROM chat_sessions WHERE id = ?", arguments: [id])
        }
    }
}

struct GRDBStudyRepository: StudyRepository {
    let db: AppDatabase

    func userState(ref: String) throws -> UserQuestionState? {
        try db.read { d in
            try RepoRead.decodeOne(UserQuestionState.self, d, sql: "SELECT payload FROM user_question_states WHERE ref = ?", arguments: [ref])
        }
    }

    func favoriteRefs() throws -> [String] {
        try db.read { d in
            try String.fetchAll(d, sql: "SELECT ref FROM user_question_states WHERE isFavorite = 1 ORDER BY updatedAt DESC")
        }
    }

    func activeCollections() throws -> [StudyCollection] {
        try db.read { d in
            try RepoRead.decodeRows(StudyCollection.self, d,
                                    sql: "SELECT payload FROM collections WHERE deletedAt IS NULL ORDER BY ord ASC, id ASC")
        }
    }

    func collectionItems(collectionId: String) throws -> [CollectionItem] {
        try db.read { d in
            try RepoRead.decodeRows(CollectionItem.self, d,
                                    sql: "SELECT payload FROM collection_items WHERE collectionId = ? AND deletedAt IS NULL ORDER BY ord ASC",
                                    arguments: [collectionId])
        }
    }

    func dueReviewStates(before: String, limit: Int) throws -> [ReviewState] {
        try db.read { d in
            try RepoRead.decodeRows(ReviewState.self, d,
                                    sql: "SELECT payload FROM review_states WHERE nextReviewAt <= ? ORDER BY nextReviewAt ASC LIMIT ?",
                                    arguments: [before, max(1, limit)])
        }
    }

    func reviewEvents(questionRef: String) throws -> [ReviewEvent] {
        try db.read { d in
            try RepoRead.decodeRows(ReviewEvent.self, d,
                                    sql: "SELECT payload FROM review_events WHERE questionRef = ? ORDER BY reviewedAt ASC",
                                    arguments: [questionRef])
        }
    }

    func dailyRecord(date: String) throws -> DailyStudyRecord? {
        try db.read { d in
            try RepoRead.decodeOne(DailyStudyRecord.self, d, sql: "SELECT payload FROM daily_records WHERE date = ?", arguments: [date])
        }
    }

    func dailyRecordCount() throws -> Int {
        try db.read { d in try Int.fetchOne(d, sql: "SELECT COUNT(*) FROM daily_records") ?? 0 }
    }
}

struct GRDBSettingsRepository: SettingsRepository {
    let db: AppDatabase

    func loadSettings() throws -> Settings {
        try db.read { d in try RepoRead.meta(Settings.self, d, "settings") ?? Settings() }
    }

    func saveSettings(_ settings: Settings) throws {
        try db.write { d in try RepoRead.putMeta(d, "settings", settings) }
    }
}

struct GRDBAssetRepository: AssetRepository {
    let db: AppDatabase

    func allAssets() throws -> [AssetMeta] {
        try db.read { d in try RepoRead.decodeRows(AssetMeta.self, d, sql: "SELECT payload FROM assets ORDER BY ord ASC, assetId ASC") }
    }

    func assets(ownerRef: String) throws -> [AssetMeta] {
        try db.read { d in
            try RepoRead.decodeRows(AssetMeta.self, d, sql: "SELECT payload FROM assets WHERE ownerRef = ? ORDER BY ord ASC",
                                    arguments: [ownerRef])
        }
    }

    func asset(assetId: String) throws -> AssetMeta? {
        try db.read { d in
            try RepoRead.decodeOne(AssetMeta.self, d, sql: "SELECT payload FROM assets WHERE assetId = ?", arguments: [assetId])
        }
    }
}

struct GRDBSyncMetadataRepository: SyncMetadataRepository {
    let db: AppDatabase

    func value(forKey key: String) throws -> String? {
        try db.read { d in
            try String.fetchOne(d, sql: "SELECT value FROM sync_metadata WHERE key = ?", arguments: [key])
        }
    }

    func setValue(_ value: String, forKey key: String) throws {
        try db.write { d in
            try d.execute(sql: """
                INSERT INTO sync_metadata (key, updatedAt, value) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET updatedAt = excluded.updatedAt, value = excluded.value
                """, arguments: [key, Clock.iso(), value])
        }
    }
}

/// 聚合容器：由 AppContainer 创建并注入；Feature 层只依赖这里的协议集合。
struct AppRepositories: Sendable {
    let papers: any PaperRepository
    let attempts: any AttemptRepository
    let records: any RecordRepository
    let chats: any ChatRepository
    let study: any StudyRepository
    let settings: any SettingsRepository
    let assets: any AssetRepository
    let syncMeta: any SyncMetadataRepository

    static func grdb(_ db: AppDatabase) -> AppRepositories {
        AppRepositories(papers: GRDBPaperRepository(db: db),
                        attempts: GRDBAttemptRepository(db: db),
                        records: GRDBRecordRepository(db: db),
                        chats: GRDBChatRepository(db: db),
                        study: GRDBStudyRepository(db: db),
                        settings: GRDBSettingsRepository(db: db),
                        assets: GRDBAssetRepository(db: db),
                        syncMeta: GRDBSyncMetadataRepository(db: db))
    }
}
