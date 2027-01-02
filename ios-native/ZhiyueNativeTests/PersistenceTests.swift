import XCTest
@testable import ZhiyueNative

final class PersistenceTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zhiyue-tests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
    }

    private func makeDatabase() throws -> AppDatabase {
        let db = try AppDatabase(inMemory: true)
        try db.migrate()
        return db
    }

    // MARK: - SQLite 全量往返

    func testGRDBRoundTripPreservesAllEntities() throws {
        let payload = Fixtures.payload()
        let db = try makeDatabase()
        let backend = GRDBPayloadBackend(db: db)
        try backend.replaceAll(payload)

        // 用全新后端从库里读：验证不是内存基线假象。
        let loaded = try GRDBPayloadBackend(db: db).load()
        XCTAssertEqual(PayloadDigest.counts(loaded), PayloadDigest.counts(payload))
        XCTAssertEqual(PayloadDigest.digest(loaded), PayloadDigest.digest(payload))

        // 关键语义字段逐项核对
        XCTAssertEqual(loaded.papers.map(\.id), ["paper-1", "paper-2"])
        XCTAssertEqual(loaded.papers.first?.questions.map(\.id), ["q1", "q2", "q3"])
        XCTAssertEqual(loaded.papers.first?.questions.first?.answer, "B")
        XCTAssertEqual(loaded.settings.theme, "sepia")
        XCTAssertEqual(loaded.settings.fontSize, 18)
        XCTAssertEqual(loaded.settings.wrong.maxItems, 500)
        XCTAssertEqual(loaded.chats.values.first?.turns.count, 2)
        XCTAssertEqual(loaded.chats.values.first?.turns.first?.turnId, "t1")
        XCTAssertEqual(loaded.attempts["paper-1|practice"]?.answers["q1"], "B")
        XCTAssertEqual(loaded.attempts["paper-1|practice"]?.flagged, ["q2"])
        XCTAssertEqual(loaded.attempts["paper-1|practice"]?.paperRevision, "rev-1")
        XCTAssertEqual(loaded.study.userQuestionStates["paper-1:q1"]?.isFavorite, true)
        XCTAssertEqual(loaded.study.collections.first?.name, "易错题")
        XCTAssertEqual(loaded.study.reviewStates["paper-1:q1"]?.stage, 1)
        XCTAssertEqual(loaded.study.dailyPlan.examDate, "2026-12-20")
        XCTAssertEqual(loaded.study.recentSearches, ["加法", "北京"])
        XCTAssertEqual(loaded.knowledge.links["paper-1:q1"]?.knowledgePointIds, ["kp-1"])
        XCTAssertEqual(loaded.examPlans.activePlanId, "exam-1")
        XCTAssertEqual(loaded.assets.items.first?.path, "assets/questions/asset-1.jpg")
        XCTAssertEqual(loaded.questionMerges["paper-1:q-old"]?.newQuestionRef, "paper-1:q1")
        XCTAssertEqual(loaded.importTemplates["数学模板"]?["question"], "题干")
        XCTAssertEqual(loaded.aiAnalyses.first?.analysis.knowledgePoint, "四则运算")
        XCTAssertEqual(loaded.notifications.rules.count, 2)
    }

    // MARK: - 增量保存

    func testIncrementalSaveAppliesAddsUpdatesDeletes() throws {
        let db = try makeDatabase()
        let backend = GRDBPayloadBackend(db: db)
        try backend.replaceAll(Fixtures.payload())
        var p = try backend.load()

        // 修改设置、新增试卷、删除错题、调整试卷顺序、给会话追加消息、更新复习状态
        p.settings.theme = "green"
        let q5 = Question(id: "q5", type: .single, question: "新增题目", options: ["A", "B"], answer: "A", score: 5)
        let p3 = Paper(id: "paper-3", title: "新增卷", subject: "物理", duration: 30,
                       createdAt: Fixtures.t1, updatedAt: Fixtures.t1, questions: [q5])
        p.papers.insert(p3, at: 0)
        p.wrong = []
        if var chat = p.chats.values.first {
            chat.turns.append(AIChatMessage("user", "再问一句", turnId: "t2"))
            p.chats[chat.id] = chat
        }
        if var st = p.study.reviewStates["paper-1:q1"] {
            st.stage = 2
            st.intervalDays = 3
            st.nextReviewAt = "2026-06-04T09:00:00.000Z"
            p.study.reviewStates["paper-1:q1"] = st
        }

        try backend.save(p, revisions: [PayloadRevisionKey.papers: 2, PayloadRevisionKey.wrong: 2,
                                        PayloadRevisionKey.records: 1])

        let loaded = try GRDBPayloadBackend(db: db).load()
        XCTAssertEqual(PayloadDigest.digest(loaded), PayloadDigest.digest(p))
        XCTAssertEqual(loaded.papers.map(\.id), ["paper-3", "paper-1", "paper-2"])
        XCTAssertEqual(loaded.settings.theme, "green")
        XCTAssertTrue(loaded.wrong.isEmpty)
        XCTAssertEqual(loaded.chats.values.first?.turns.count, 3)
        XCTAssertEqual(loaded.study.reviewStates["paper-1:q1"]?.intervalDays, 3)
        XCTAssertEqual(loaded.records.count, 1)
    }

    /// 试卷 revision 没变时跳过重建；wrong / records 同理，但仍按给定值落库。
    func testSaveSkipsUnchangedCollectionByRevision() throws {
        let db = try makeDatabase()
        let backend = GRDBPayloadBackend(db: db)
        try backend.replaceAll(Fixtures.payload())
        var p = try backend.load()
        // 第 1 次带 revision 保存：建立基线
        let revs: [String: Int] = [PayloadRevisionKey.papers: 5, PayloadRevisionKey.wrong: 3,
                                   PayloadRevisionKey.records: 2]
        try backend.save(p, revisions: revs)
        p.settings.fontSize = 20
        try backend.save(p, revisions: revs)
        let loaded = try GRDBPayloadBackend(db: db).load()
        XCTAssertEqual(loaded.settings.fontSize, 20)
        XCTAssertEqual(loaded.papers.count, 2)
    }

    // MARK: - JSON → SQLite 迁移

    func testMigrationFromJSONIsVerifiedIdempotentAndKeepsOriginal() throws {
        let payload = Fixtures.payload()
        let jsonData = try JSONEncoder().encode(payload)
        let jsonURL = tempDir.appendingPathComponent("data.json")
        try jsonData.write(to: jsonURL)

        let boot = StoreLauncher.boot(directory: tempDir)
        XCTAssertTrue(boot.usedDatabase)
        XCTAssertEqual(boot.migration?.state, "completed")
        XCTAssertNil(boot.brokenNote)
        let migrated = try XCTUnwrap(boot.payload)
        XCTAssertEqual(PayloadDigest.counts(migrated), PayloadDigest.counts(payload))
        XCTAssertEqual(PayloadDigest.digest(migrated), PayloadDigest.digest(payload))
        XCTAssertEqual(boot.migration?.digestBefore, boot.migration?.digestAfter)

        // 原 data.json 不被改写，另保留备份与数据库文件
        XCTAssertEqual(try Data(contentsOf: jsonURL), jsonData)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("data.json.pre-sqlite.bak").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("zhiyue.sqlite").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("migration-report.json").path))

        // 幂等：再次启动直接读库，不重复迁移；写入的数据跨启动保留
        var changed = migrated
        changed.settings.theme = "green"
        changed.attempts["paper-1|practice"]?.elapsed = 99
        try boot.backend.save(changed, revisions: [:])

        let second = StoreLauncher.boot(directory: tempDir)
        XCTAssertTrue(second.usedDatabase)
        XCTAssertNil(second.migration)
        let reloaded = try XCTUnwrap(second.payload)
        XCTAssertEqual(reloaded.settings.theme, "green")
        XCTAssertEqual(reloaded.attempts["paper-1|practice"]?.elapsed, 99)
        XCTAssertEqual(reloaded.papers.count, 2)
        // 原 data.json 依旧原样
        XCTAssertEqual(try Data(contentsOf: jsonURL), jsonData)
    }

    func testCorruptJSONIsArchivedAndStartsEmptyDatabase() throws {
        let jsonURL = tempDir.appendingPathComponent("data.json")
        try Data("{ this is not json".utf8).write(to: jsonURL)

        let boot = StoreLauncher.boot(directory: tempDir)
        XCTAssertTrue(boot.usedDatabase)
        XCTAssertNotNil(boot.brokenNote)
        XCTAssertEqual(boot.payload?.papers.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL.path))
        let files = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        XCTAssertTrue(files.contains { $0.hasPrefix("data.broken-") && $0.hasSuffix(".json") })
    }

    func testFreshInstallCreatesEmptyCompletedDatabase() throws {
        let boot = StoreLauncher.boot(directory: tempDir)
        XCTAssertTrue(boot.usedDatabase)
        XCTAssertNil(boot.migration)
        XCTAssertEqual(boot.payload?.papers.count, 0)
        // 第二次启动读到 completed 状态
        let second = StoreLauncher.boot(directory: tempDir)
        XCTAssertTrue(second.usedDatabase)
        XCTAssertNil(second.brokenNote)
    }

    // MARK: - 旧 JSON 后端兜底

    func testLegacyJSONBackendRoundTrip() throws {
        let url = tempDir.appendingPathComponent("legacy.json")
        let payload = Fixtures.payload()
        let backend = LegacyJSONBackend(url: url)
        try backend.save(payload, revisions: [:])
        let loaded = try backend.load()
        XCTAssertEqual(PayloadDigest.digest(loaded), PayloadDigest.digest(payload))
    }
}
