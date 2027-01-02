import Foundation
@testable import ZhiyueNative

/// 单元测试公共夹具：一份覆盖全部 DataPayload 字段的数据样本。
enum Fixtures {
    static let t0 = "2026-06-01T08:00:00.000Z"
    static let t1 = "2026-06-01T09:00:00.000Z"

    static func question1() -> Question {
        Question(id: "q1", type: .single, question: "1+1=?", options: ["1", "2", "3", "4"],
                 answer: "B", score: 5, explanation: "基础加法", tags: ["数学", "加法"])
    }

    static func question2() -> Question {
        Question(id: "q2", type: .judge, question: "地球是圆的", options: ["正确", "错误"],
                 answer: "A", score: 4, explanation: "常识", tags: ["常识"])
    }

    static func question3() -> Question {
        Question(id: "q3", type: .fill, question: "中国首都是____", options: [],
                 answer: "北京", score: 6, explanation: "地理", tags: ["地理"])
    }

    static func payload() -> DataPayload {
        let q1 = question1(), q2 = question2(), q3 = question3()
        let p1 = Paper(id: "paper-1", title: "数学测试卷", subject: "数学", duration: 45,
                       summary: "基础题", createdAt: t0, updatedAt: t0, questions: [q1, q2, q3])
        let q4 = Question(id: "q4", type: .single, question: "水的化学式是？",
                          options: ["H2O", "CO2", "O2", "NaCl"], answer: "A", score: 5,
                          explanation: "常识", tags: ["常识"])
        let p2 = Paper(id: "paper-2", title: "常识卷", subject: "常识", duration: 20,
                       summary: "", createdAt: t0, updatedAt: t1, questions: [q4])

        let wrong = WrongItem(id: "w1", key: "paper-1|q1|1+1=?", paperId: "paper-1",
                              paperTitle: "数学测试卷", question: q1, userAnswer: "A",
                              got: 0, full: 5, wrongCount: 1, firstAt: t0, lastAt: t0,
                              updatedAt: t0, mastered: false, source: "auto", subject: "数学")

        let recItem = RecordItem(id: "q1", question: "1+1=?", type: .single, userAnswer: "A",
                                 answerDisplay: "B", got: 0, full: 5, correct: false, note: "粗心",
                                 options: ["1", "2", "3", "4"], answer: "B",
                                 explanation: "基础加法", photos: [], runInputs: [:])
        let record = ExamRecord(id: "rec-1", paperId: "paper-1", paperTitle: "数学测试卷",
                                mode: "practice", startAt: t0, endAt: t1, usedSec: 120,
                                fullScore: 15, gotScore: 11, autoFull: 15, autoGot: 11,
                                pending: 0, correctCount: 2, wrongCount: 1, items: [recItem],
                                subject: "数学", source: nil)

        var attempt = Attempt(id: "paper-1|practice", paperId: "paper-1", paperTitle: "数学测试卷",
                              mode: "practice", index: 1, answers: ["q1": "B"],
                              flagged: ["q2"], revealed: ["q1"], elapsed: 42, total: 3,
                              startAt: Date(timeIntervalSince1970: 1_760_000_000),
                              order: ["q1", "q2", "q3"], paperRevision: "rev-1",
                              savedAt: Date(timeIntervalSince1970: 1_760_000_100))
        attempt.draft = Data([1, 2, 3])

        let chat = ChatSession(id: "paper-1:q1·1+1=?", kind: "question", title: "1+1=?",
                               question: q1,
                               turns: [AIChatMessage("user", "为什么选 B？", turnId: "t1"),
                                       AIChatMessage("assistant", "因为 1+1=2。", turnId: "t1")],
                               createdAt: t0, updatedAt: t1)

        var study = StudyData()
        study.userQuestionStates["paper-1:q1"] = UserQuestionState(id: "paper-1:q1", paperId: "paper-1",
                                                                   questionId: "q1", isFavorite: true,
                                                                   difficulty: "hard", note: "再看一遍",
                                                                   createdAt: t0, updatedAt: t1)
        let col = StudyCollection(id: "col-1", name: "易错题", description: "常错",
                                  color: "orange", sortOrder: 1, createdAt: t0, updatedAt: t0)
        study.collections = [col]
        let item = CollectionItem(collectionId: "col-1", questionRef: "paper-1:q1",
                                  addedAt: t0, updatedAt: t0)
        study.collectionItems[item.id] = item
        let rs = ReviewState(questionRef: "paper-1:q1", stage: 1, repetitions: 1, intervalDays: 1,
                             easeFactor: 2.5, lastReviewedAt: t0, nextReviewAt: t1,
                             lastRating: "good", lapseCount: 0, updatedAt: t0, algorithmVersion: 1)
        study.reviewStates["paper-1:q1"] = rs
        study.reviewEvents = [ReviewEvent(id: "ev-1", questionRef: "paper-1:q1", rating: "good",
                                          reviewedAt: t0, prevIntervalDays: 0, newIntervalDays: 1,
                                          prevStage: 0, newStage: 1, prevEase: 2.5, newEase: 2.5,
                                          answerCorrect: true, algorithmVersion: 1,
                                          questionPreview: "1+1=?", paperTitle: "数学测试卷")]
        study.dailyPlan = DailyPlanConfig(dailyQuestionTarget: 25, dailyMinuteTarget: 30,
                                          newQuestionLimit: 10, reviewLimit: 40, enabled: true,
                                          weekdays: [1, 2, 3, 4, 5], examDate: "2026-12-20",
                                          updatedAt: t0)
        study.dailyRecords["2026-06-01"] = DailyStudyRecord(date: "2026-06-01", reviewedCount: 2,
                                                            newQuestionCount: 3, practiceCount: 1,
                                                            uniqueQuestionCount: 4, answerCount: 5,
                                                            usedSeconds: 300, completed: false,
                                                            updatedAt: t1,
                                                            refs: ["paper-1:q1"], reviewRefs: ["paper-1:q1"])
        study.recentSearches = ["加法", "北京"]

        var knowledge = KnowledgeData()
        knowledge.points = [KnowledgePoint(id: "kp-1", name: "四则运算", parentId: "",
                                           aliases: ["加法"], description: "基础运算",
                                           createdAt: t0, updatedAt: t0)]
        knowledge.links["paper-1:q1"] = QuestionKnowledgeLink(questionRef: "paper-1:q1",
                                                              knowledgePointIds: ["kp-1"],
                                                              source: "manual", confidence: 1.0,
                                                              updatedAt: t0)

        let analysis = WrongAnswerAnalysis(id: "an-1", questionRef: "paper-1:q1", attemptId: "a",
                                           userAnswer: "A", correctAnswer: "B",
                                           analysis: AnalysisBody(errorType: "knowledge", knowledgePoint: "四则运算",
                                                                  reason: "计算错误", correctExplanation: "1+1=2",
                                                                  memoryTip: "背熟", suggestedActions: ["多练"]),
                                           model: "test-model", promptVersion: 1, questionHash: "h1",
                                           questionSnapshot: q1, createdAt: t0, updatedAt: t0)

        var plans = ExamPlanData()
        plans.plans = [ExamPlan(id: "exam-1", name: "期末考试", examAt: "2026-12-20T09:00:00.000Z",
                                targetScore: 90, status: "active", dailyMinutes: 60,
                                knowledgePointIds: ["kp-1"], note: "重点复习数学",
                                createdAt: t0, updatedAt: t0)]
        plans.activePlanId = "exam-1"

        let asset = AssetMeta(assetId: "asset-1", path: "assets/questions/asset-1.jpg",
                              ownerType: "question", ownerRef: "paper-1:q1", role: "questionImage",
                              mimeType: "image/jpeg", size: 4, sha256: "abc", createdAt: t0,
                              originalName: "", width: 100, height: 80)

        var settings = Settings()
        settings.theme = "sepia"
        settings.fontSize = 18
        settings.performanceMode = true
        settings.practice.shuffleQuestions = true
        settings.grading.fillLoose = true
        settings.wrong.maxItems = 500

        var notifications = NotificationPrefs.defaults()
        notifications.rules = Array(notifications.rules.prefix(2))

        var payload = DataPayload()
        payload.papers = [p1, p2]
        payload.wrong = [wrong]
        payload.records = [record]
        payload.settings = settings
        payload.chats = [chat.id: chat]
        payload.attempts = [attempt.id: attempt]
        payload.study = study
        payload.assets = AssetIndex(assetSchemaVersion: 1, items: [asset])
        payload.knowledge = knowledge
        payload.aiAnalyses = [analysis]
        payload.examPlans = plans
        payload.notifications = notifications
        payload.questionMerges = ["paper-1:q-old": QuestionMerge(oldQuestionRef: "paper-1:q-old",
                                                                 newQuestionRef: "paper-1:q1",
                                                                 mergedAt: t0, reason: "user_confirmed")]
        payload.importTemplates = ["数学模板": ["question": "题干", "answer": "答案"]]
        return payload
    }
}
