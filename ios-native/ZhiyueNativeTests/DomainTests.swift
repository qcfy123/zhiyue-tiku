import XCTest
@testable import ZhiyueNative

final class DomainTests: XCTestCase {
    // MARK: - 判分

    func testGraderSingleChoice() {
        let g = Grader(GradingCfg())
        let q = Fixtures.question1()
        let right = g.grade(q, "B")
        XCTAssertTrue(right.correct == true)
        XCTAssertEqual(right.got, 5)
        let wrong = g.grade(q, "A")
        XCTAssertTrue(wrong.correct == false)
        XCTAssertEqual(wrong.got, 0)
        // 写选项文本也能识别为同一个答案
        let byText = g.grade(q, "2")
        XCTAssertTrue(byText.correct == true)
    }

    func testGraderJudgeAndFill() {
        let g = Grader(GradingCfg())
        let judge = Fixtures.question2()
        XCTAssertTrue(g.grade(judge, "A").correct == true)
        XCTAssertTrue(g.grade(judge, "B").correct == false)

        let fill = Fixtures.question3()
        XCTAssertTrue(g.grade(fill, "北京").correct == true)
        XCTAssertTrue(g.grade(fill, "上海").correct == false)
    }

    func testGraderShortManualNeedsHumanReview() {
        var cfg = GradingCfg()
        cfg.shortMode = "manual"
        let q = Question(id: "s1", type: .shortAnswer, question: "简述光合作用", answer: "叶绿体把光能转化为化学能", score: 10)
        let r = Grader(cfg).grade(q, "植物利用光能合成有机物")
        XCTAssertTrue(r.needManual)
        XCTAssertNil(r.correct)
    }

    // MARK: - 复习调度

    func testReviewScheduleProgressionAndReplay() throws {
        let t = Date(timeIntervalSince1970: 1_780_000_000)
        let s0 = ReviewScheduler.freshState(questionRef: "paper-1:q1")
        let r1 = ReviewScheduler.schedule(current: s0, rating: .good, reviewedAt: t)
        XCTAssertEqual(r1.state.stage, 1)
        XCTAssertEqual(r1.state.intervalDays, 1)
        XCTAssertEqual(r1.state.algorithmVersion, ReviewScheduler.algorithmVersion)

        let r2 = ReviewScheduler.schedule(current: r1.state, rating: .good, reviewedAt: t.addingTimeInterval(86_400))
        XCTAssertEqual(r2.state.stage, 2)
        XCTAssertGreaterThanOrEqual(r2.state.intervalDays, 2)

        let r3 = ReviewScheduler.schedule(current: r2.state, rating: .again, reviewedAt: t.addingTimeInterval(3 * 86_400))
        XCTAssertEqual(r3.state.stage, 0)
        XCTAssertEqual(r3.state.lapseCount, 1)
        XCTAssertEqual(r3.state.intervalDays, 0)

        // 事件重放与顺序计算得到同一状态
        let events = [r1.event, r2.event, r3.event]
        let replayed = try XCTUnwrap(ReviewScheduler.replay(events: events))
        XCTAssertEqual(replayed.stage, r3.state.stage)
        XCTAssertEqual(replayed.intervalDays, r3.state.intervalDays)
        XCTAssertEqual(replayed.easeFactor, r3.state.easeFactor, accuracy: 0.0001)
        XCTAssertEqual(replayed.lapseCount, r3.state.lapseCount)
        XCTAssertEqual(replayed.nextReviewAt, r3.state.nextReviewAt)
    }

    // MARK: - 搜索

    func testSearchEngineBuildAndFilter() {
        let p = Fixtures.payload()
        let items = QuestionSearchEngine.build(papers: p.papers, study: p.study, wrong: p.wrong, records: p.records)
        XCTAssertEqual(items.count, 4)

        var q = QuestionSearchQuery()
        q.keyword = "1+1"
        let byKeyword = QuestionSearchEngine.filter(items, query: q, now: Date())
        XCTAssertEqual(byKeyword.map(\.ref), ["paper-1:q1"])

        var q2 = QuestionSearchQuery()
        q2.subject = "数学"
        let bySubject = QuestionSearchEngine.filter(items, query: q2, now: Date())
        XCTAssertEqual(Set(bySubject.map(\.ref)), Set(["paper-1:q1", "paper-1:q2", "paper-1:q3"]))

        var q3 = QuestionSearchQuery()
        q3.favorite = "yes"
        let favs = QuestionSearchEngine.filter(items, query: q3, now: Date())
        XCTAssertEqual(favs.map(\.ref), ["paper-1:q1"])
    }

    // MARK: - 引用与合并

    func testRefMergeChainAndCycle() {
        let m1 = QuestionMerge(oldQuestionRef: "A", newQuestionRef: "B")
        let m2 = QuestionMerge(oldQuestionRef: "B", newQuestionRef: "C")
        XCTAssertEqual(RefMerge.resolve("A", ["A": m1, "B": m2]), "C")
        XCTAssertEqual(RefMerge.resolve("C", ["A": m1, "B": m2]), "C")

        let c1 = QuestionMerge(oldQuestionRef: "X", newQuestionRef: "Y")
        let c2 = QuestionMerge(oldQuestionRef: "Y", newQuestionRef: "X")
        let resolved = RefMerge.resolve("X", ["X": c1, "Y": c2])
        XCTAssertEqual(resolved, "X")
        XCTAssertEqual(RefMerge.resolve("Y", ["X": c1, "Y": c2]), "X")

        let ref = QuestionRef.make("paper-1", "q1")
        XCTAssertEqual(ref, "paper-1:q1")
        XCTAssertEqual(QuestionRef.parse(ref)?.paperId, "paper-1")
        XCTAssertEqual(QuestionRef.parse(ref)?.questionId, "q1")
        XCTAssertNil(QuestionRef.parse("no-colon"))
        XCTAssertTrue(Paper.isValidID("paper_1-ok"))
        XCTAssertFalse(Paper.isValidID("paper/1"))
        XCTAssertFalse(Paper.isValidID("../x"))
    }

    func testV16MergeUnionAndAssets() {
        let local = KnowledgeData(points: [KnowledgePoint(id: "k1", name: "甲")], links: [:])
        let remote = KnowledgeData(points: [KnowledgePoint(id: "k2", name: "乙")], links: [:])
        let merged = V16Merge.mergeKnowledge(local, remote)
        XCTAssertEqual(Set(merged.data.points.map(\.id)), Set(["k1", "k2"]))

        let a1 = AssetMeta(assetId: "a1", path: "assets/a1.jpg", sha256: "s1")
        let a2 = AssetMeta(assetId: "a2", path: "assets/a2.jpg", sha256: "s2")
        let assetMerge = V16Merge.mergeAssets(AssetIndex(items: [a1]), AssetIndex(items: [a2]))
        XCTAssertEqual(Set(assetMerge.index.items.map(\.assetId)), Set(["a1", "a2"]))
    }

    // MARK: - ZIP 与完整备份

    func testZipArchiveRoundTripAndPaths() throws {
        let payload = Data((0..<600).map { UInt8($0 % 251) })
        let zip = ZipArchive.write([(name: "hello.txt", data: Data("你好，知阅".utf8)),
                                    (name: "dir/blob.bin", data: payload)])
        let entries = try ZipArchive.read(zip)
        XCTAssertEqual(entries.count, 2)
        let map = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0.data) })
        XCTAssertEqual(map["hello.txt"], Data("你好，知阅".utf8))
        XCTAssertEqual(map["dir/blob.bin"], payload)

        XCTAssertTrue(ZipArchive.isSafePath("a/b.txt"))
        XCTAssertFalse(ZipArchive.isSafePath("../evil.txt"))
        XCTAssertFalse(ZipArchive.isSafePath("/abs.txt"))
        XCTAssertFalse(ZipArchive.isSafePath("a/../../b"))
        XCTAssertFalse(ZipArchive.isSafePath("a\\b"))
    }

    func testBackupArchiveRoundTripWithAsset() throws {
        var p = Fixtures.payload()
        p.assetBlobs = [:]
        let bytes = Data([1, 2, 3, 4, 5])
        let meta = AssetMeta(assetId: "asset-1", path: "assets/questions/asset-1.jpg",
                             ownerType: "question", ownerRef: "paper-1:q1", role: "questionImage",
                             mimeType: "image/jpeg", size: bytes.count,
                             sha256: HashUtil.sha256Hex(bytes), createdAt: Fixtures.t0)
        // 数据里的资源元数据必须与备份中的实际内容哈希一致（恢复端会校验这一点）
        p.assets.items = [meta]
        let zip = try BackupArchive.makeZip(payload: p, assets: [(meta: meta, data: bytes)],
                                            appVersion: "1.7.0", platform: "ios",
                                            now: Date(timeIntervalSince1970: 1_780_000_000))
        let parsed = try BackupArchive.parseAndValidate(zip)
        XCTAssertEqual(parsed.manifest.appVersion, "1.7.0")
        XCTAssertEqual(parsed.manifest.data.counts.papers, 2)
        XCTAssertEqual(parsed.files[meta.path], bytes)
        XCTAssertEqual(PayloadDigest.digest(parsed.payload), PayloadDigest.digest(p))
    }
}
