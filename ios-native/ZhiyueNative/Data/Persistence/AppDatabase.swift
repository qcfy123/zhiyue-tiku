import Foundation
import GRDB

/// 本地 SQLite 数据库（GRDB 封装）。
///
/// 数据访问层内部唯一入口：连接、WAL、外键、迁移和事务都在这里管理；
/// Feature / ViewModel 不直接持有该对象或拼 SQL，只通过 Repository 或 AppStore 门面访问。
final class AppDatabase: @unchecked Sendable {
    let queue: DatabaseQueue
    let url: URL?

    /// 固定版本的 schema 迁移；编号即顺序，已执行过的 migration 不会重复执行。
    static let migrator: DatabaseMigrator = {
        var m = DatabaseMigrator()
        m.registerMigration("v1_initial") { db in
            // 试卷与题目
            try db.execute(sql: """
                CREATE TABLE papers (
                    id TEXT PRIMARY KEY,
                    title TEXT NOT NULL DEFAULT '',
                    subject TEXT NOT NULL DEFAULT '',
                    duration INTEGER NOT NULL DEFAULT 30,
                    updatedAt TEXT NOT NULL DEFAULT '',
                    ord INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL
                );
                CREATE INDEX idx_papers_updatedAt ON papers(updatedAt);
                CREATE INDEX idx_papers_subject ON papers(subject);
                CREATE TABLE questions (
                    paperId TEXT NOT NULL,
                    questionId TEXT NOT NULL,
                    ord INTEGER NOT NULL DEFAULT 0,
                    type TEXT NOT NULL DEFAULT '',
                    question TEXT NOT NULL DEFAULT '',
                    answer TEXT NOT NULL DEFAULT '',
                    score REAL NOT NULL DEFAULT 5,
                    payload BLOB NOT NULL,
                    PRIMARY KEY (paperId, questionId)
                );
                CREATE INDEX idx_questions_type ON questions(type);
                CREATE INDEX idx_questions_paper ON questions(paperId, ord);
                """)
            // 错题
            try db.execute(sql: """
                CREATE TABLE wrong_items (
                    id TEXT PRIMARY KEY,
                    key TEXT NOT NULL DEFAULT '',
                    paperId TEXT NOT NULL DEFAULT '',
                    questionId TEXT NOT NULL DEFAULT '',
                    mastered INTEGER NOT NULL DEFAULT 0,
                    lastAt TEXT NOT NULL DEFAULT '',
                    updatedAt TEXT NOT NULL DEFAULT '',
                    ord INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL
                );
                CREATE INDEX idx_wrong_paper ON wrong_items(paperId);
                CREATE INDEX idx_wrong_mastered ON wrong_items(mastered);
                CREATE INDEX idx_wrong_key ON wrong_items(key);
                """)
            // 答题记录
            try db.execute(sql: """
                CREATE TABLE exam_records (
                    id TEXT PRIMARY KEY,
                    paperId TEXT NOT NULL DEFAULT '',
                    mode TEXT NOT NULL DEFAULT '',
                    endAt TEXT NOT NULL DEFAULT '',
                    ord INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL
                );
                CREATE INDEX idx_records_endAt ON exam_records(endAt);
                CREATE TABLE record_items (
                    recordId TEXT NOT NULL,
                    itemId TEXT NOT NULL,
                    questionRef TEXT NOT NULL DEFAULT '',
                    correct INTEGER,
                    ord INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL,
                    PRIMARY KEY (recordId, itemId)
                );
                CREATE INDEX idx_record_items_ref ON record_items(questionRef);
                """)
            // 作答进度
            try db.execute(sql: """
                CREATE TABLE attempts (
                    id TEXT PRIMARY KEY,
                    paperId TEXT NOT NULL DEFAULT '',
                    mode TEXT NOT NULL DEFAULT '',
                    savedAt REAL NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL
                );
                CREATE INDEX idx_attempts_paper_mode ON attempts(paperId, mode);
                """)
            // 学习数据
            try db.execute(sql: """
                CREATE TABLE user_question_states (
                    ref TEXT PRIMARY KEY,
                    isFavorite INTEGER NOT NULL DEFAULT 0,
                    difficulty TEXT NOT NULL DEFAULT '',
                    updatedAt TEXT NOT NULL DEFAULT '',
                    payload BLOB NOT NULL
                );
                CREATE INDEX idx_uqs_favorite ON user_question_states(isFavorite);
                CREATE TABLE collections (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL DEFAULT '',
                    updatedAt TEXT NOT NULL DEFAULT '',
                    deletedAt TEXT,
                    ord INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL
                );
                CREATE TABLE collection_items (
                    key TEXT PRIMARY KEY,
                    collectionId TEXT NOT NULL DEFAULT '',
                    questionRef TEXT NOT NULL DEFAULT '',
                    deletedAt TEXT,
                    ord INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL
                );
                CREATE INDEX idx_collection_items_col ON collection_items(collectionId);
                CREATE TABLE review_states (
                    ref TEXT PRIMARY KEY,
                    nextReviewAt TEXT NOT NULL DEFAULT '',
                    updatedAt TEXT NOT NULL DEFAULT '',
                    payload BLOB NOT NULL
                );
                CREATE INDEX idx_review_states_next ON review_states(nextReviewAt);
                CREATE TABLE review_events (
                    id TEXT PRIMARY KEY,
                    questionRef TEXT NOT NULL DEFAULT '',
                    reviewedAt TEXT NOT NULL DEFAULT '',
                    ord INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL
                );
                CREATE INDEX idx_review_events_ref ON review_events(questionRef, reviewedAt);
                CREATE TABLE daily_records (
                    date TEXT PRIMARY KEY,
                    payload BLOB NOT NULL
                );
                """)
            // AI 会话
            try db.execute(sql: """
                CREATE TABLE chat_sessions (
                    id TEXT PRIMARY KEY,
                    kind TEXT NOT NULL DEFAULT '',
                    title TEXT NOT NULL DEFAULT '',
                    updatedAt TEXT NOT NULL DEFAULT '',
                    archived INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL
                );
                CREATE INDEX idx_chat_sessions_updated ON chat_sessions(updatedAt);
                CREATE TABLE chat_messages (
                    sessionId TEXT NOT NULL,
                    ord INTEGER NOT NULL,
                    turnId TEXT,
                    role TEXT NOT NULL DEFAULT '',
                    failed INTEGER NOT NULL DEFAULT 0,
                    partial INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL,
                    PRIMARY KEY (sessionId, ord)
                );
                CREATE INDEX idx_chat_messages_turn ON chat_messages(sessionId, turnId);
                """)
            // 知识点 / 分析 / 备考
            try db.execute(sql: """
                CREATE TABLE knowledge_points (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL DEFAULT '',
                    parentId TEXT NOT NULL DEFAULT '',
                    deletedAt TEXT,
                    ord INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL
                );
                CREATE TABLE question_knowledge (
                    key TEXT PRIMARY KEY,
                    questionRef TEXT NOT NULL DEFAULT '',
                    ord INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL
                );
                CREATE INDEX idx_question_knowledge_ref ON question_knowledge(questionRef);
                CREATE TABLE ai_analyses (
                    id TEXT PRIMARY KEY,
                    questionRef TEXT NOT NULL DEFAULT '',
                    ord INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL
                );
                CREATE INDEX idx_ai_analyses_ref ON ai_analyses(questionRef);
                CREATE TABLE exam_plans (
                    id TEXT PRIMARY KEY,
                    status TEXT NOT NULL DEFAULT '',
                    examAt TEXT NOT NULL DEFAULT '',
                    ord INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL
                );
                """)
            // 资源元数据（二进制仍在文件系统）
            try db.execute(sql: """
                CREATE TABLE assets (
                    assetId TEXT PRIMARY KEY,
                    path TEXT NOT NULL DEFAULT '',
                    ownerType TEXT NOT NULL DEFAULT '',
                    ownerRef TEXT NOT NULL DEFAULT '',
                    role TEXT NOT NULL DEFAULT '',
                    mimeType TEXT NOT NULL DEFAULT '',
                    size INTEGER NOT NULL DEFAULT 0,
                    sha256 TEXT NOT NULL DEFAULT '',
                    ord INTEGER NOT NULL DEFAULT 0,
                    payload BLOB NOT NULL
                );
                CREATE INDEX idx_assets_owner ON assets(ownerType, ownerRef);
                CREATE INDEX idx_assets_sha ON assets(sha256);
                """)
            // 键值元数据与同步诊断
            try db.execute(sql: """
                CREATE TABLE app_meta (
                    key TEXT PRIMARY KEY,
                    value BLOB NOT NULL
                );
                CREATE TABLE sync_metadata (
                    key TEXT PRIMARY KEY,
                    updatedAt TEXT NOT NULL DEFAULT '',
                    value TEXT NOT NULL DEFAULT ''
                );
                """)
        }
        return m
    }()

    init(path: String) throws {
        var config = Configuration()
        config.busyMode = .timeout(5)
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
        }
        let q = try DatabaseQueue(path: path, configuration: config)
        queue = q
        url = URL(fileURLWithPath: path)
        // WAL：读写不互锁；放在事务外执行（事务内改 journal_mode 会失败）。
        try q.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA journal_mode = WAL")
        }
    }

    /// 内存库：单元测试与迁移预检使用。
    init(inMemory: Bool = true) throws {
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
        }
        queue = try DatabaseQueue(configuration: config)
        url = nil
        _ = inMemory
    }

    func migrate() throws {
        try Self.migrator.migrate(queue)
    }

    func read<T>(_ body: (Database) throws -> T) throws -> T {
        try queue.read(body)
    }

    func write<T>(_ body: (Database) throws -> T) throws -> T {
        try queue.write(body)
    }

    /// 完整性检查：迁移与启动自检使用。
    func integrityCheck() throws -> Bool {
        try queue.read { db in
            try String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok"
        }
    }

    // MARK: - app_meta 辅助

    func metaData(_ key: String) throws -> Data? {
        try queue.read { db in
            try Data.fetchOne(db, sql: "SELECT value FROM app_meta WHERE key = ?", arguments: [key])
        }
    }

    func setMetaData(_ key: String, _ data: Data?) throws {
        try queue.write { db in
            if let data {
                try db.execute(sql: "INSERT INTO app_meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                               arguments: [key, data])
            } else {
                try db.execute(sql: "DELETE FROM app_meta WHERE key = ?", arguments: [key])
            }
        }
    }

    func metaString(_ key: String) throws -> String? {
        try metaData(key).flatMap { String(data: $0, encoding: .utf8) }
    }

    func setMetaString(_ key: String, _ value: String?) throws {
        try setMetaData(key, value?.data(using: .utf8))
    }
}
