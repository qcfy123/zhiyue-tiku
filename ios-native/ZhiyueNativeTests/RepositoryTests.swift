import XCTest
@testable import ZhiyueNative

final class RepositoryTests: XCTestCase {
    private var db: AppDatabase!
    private var repos: AppRepositories!

    override func setUpWithError() throws {
        db = try AppDatabase(inMemory: true)
        try db.migrate()
        try GRDBPayloadBackend(db: db).replaceAll(Fixtures.payload())
        repos = AppRepositories.grdb(db)
    }

    func testPaperRepository() throws {
        let papers = try repos.papers.allPapers()
        XCTAssertEqual(papers.map(\.id), ["paper-1", "paper-2"])
        XCTAssertEqual(try repos.papers.paper(id: "paper-2")?.title, "常识卷")
        XCTAssertNil(try repos.papers.paper(id: "missing"))
        XCTAssertEqual(try repos.papers.totalQuestionCount(), 4)
        let hits = try repos.papers.findQuestions(keyword: "1+1", limit: 10)
        XCTAssertEqual(hits.map(\.id), ["q1"])
    }

    func testAttemptRepository() throws {
        XCTAssertEqual(try repos.attempts.allAttempts().count, 1)
        let latest = try repos.attempts.latestAttempt(paperId: "paper-1", mode: "practice")
        XCTAssertEqual(latest?.elapsed, 42)
        XCTAssertNil(try repos.attempts.latestAttempt(paperId: "paper-1", mode: "exam"))

        var a = try XCTUnwrap(latest)
        a.elapsed = 100
        try repos.attempts.save(a)
        XCTAssertEqual(try repos.attempts.latestAttempt(paperId: "paper-1", mode: "practice")?.elapsed, 100)
        try repos.attempts.delete(id: a.id)
        XCTAssertTrue(try repos.attempts.allAttempts().isEmpty)
    }

    func testRecordAndChatRepositories() throws {
        XCTAssertEqual(try repos.records.recordsCount(), 1)
        XCTAssertEqual(try repos.records.recentRecords(limit: 5).first?.id, "rec-1")
        XCTAssertEqual(try repos.records.record(id: "rec-1")?.items.first?.userAnswer, "A")

        let sessions = try repos.chats.sessions(includeArchived: false)
        XCTAssertEqual(sessions.count, 1)
        let key = sessions[0].id
        var s = try XCTUnwrap(try repos.chats.session(id: key))
        s.archived = true
        try repos.chats.save(s)
        XCTAssertTrue(try repos.chats.sessions(includeArchived: false).isEmpty)
        XCTAssertEqual(try repos.chats.sessions(includeArchived: true).count, 1)
        s.archived = false
        s.turns.append(AIChatMessage("user", "追加问题", turnId: "t2"))
        try repos.chats.save(s)
        XCTAssertEqual(try repos.chats.session(id: key)?.turns.count, 3)
        try repos.chats.delete(id: key)
        XCTAssertNil(try repos.chats.session(id: key))
    }

    func testStudyRepository() throws {
        XCTAssertEqual(try repos.study.favoriteRefs(), ["paper-1:q1"])
        XCTAssertEqual(try repos.study.userState(ref: "paper-1:q1")?.difficulty, "hard")
        XCTAssertEqual(try repos.study.activeCollections().map(\.id), ["col-1"])
        XCTAssertEqual(try repos.study.collectionItems(collectionId: "col-1").first?.questionRef, "paper-1:q1")
        let due = try repos.study.dueReviewStates(before: "2026-12-31T00:00:00.000Z", limit: 10)
        XCTAssertEqual(due.map(\.questionRef), ["paper-1:q1"])
        XCTAssertEqual(try repos.study.reviewEvents(questionRef: "paper-1:q1").count, 1)
        XCTAssertEqual(try repos.study.dailyRecord(date: "2026-06-01")?.newQuestionCount, 3)
        XCTAssertEqual(try repos.study.dailyRecordCount(), 1)
    }

    func testSettingsAssetAndSyncMetaRepositories() throws {
        XCTAssertEqual(try repos.settings.loadSettings().theme, "sepia")
        var s = try repos.settings.loadSettings()
        s.theme = "dark"
        try repos.settings.saveSettings(s)
        XCTAssertEqual(try repos.settings.loadSettings().theme, "dark")

        XCTAssertEqual(try repos.assets.allAssets().count, 1)
        XCTAssertEqual(try repos.assets.assets(ownerRef: "paper-1:q1").first?.assetId, "asset-1")
        XCTAssertEqual(try repos.assets.asset(assetId: "asset-1")?.sha256, "abc")

        XCTAssertNil(try repos.syncMeta.value(forKey: "cursor"))
        try repos.syncMeta.setValue("2026-06-01", forKey: "cursor")
        XCTAssertEqual(try repos.syncMeta.value(forKey: "cursor"), "2026-06-01")
    }
}
