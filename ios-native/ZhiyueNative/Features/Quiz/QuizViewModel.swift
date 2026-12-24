//
//  QuizViewModel.swift
//  智阅题库 · 练习 / 考试会话
//
//  页面上的全部业务状态都在这里：组卷、作答、标记、计时、进度存档、AI 复核与交卷。
//  视图只读状态、调用动作；凡是读写 AppStore 的地方都收在这一层。
//

import Foundation
import SwiftUI
import UIKit

@MainActor
@Observable
final class QuizViewModel {
    // MARK: - 依赖

    private let store: AppStore
    private let paper: Paper
    private let mode: String
    private let source: PracticeSource?
    /// 原始 paper.questions 的题号 → 来源引用：会话题目乱序后仍能按题目 id 找回原始位置。
    private let sourceRefByQuestionId: [String: String]
    /// 向根视图申请收起标签栏的标识：每个会话一份，离开时只归还自己那一份。
    private let tabBarOwner = "quiz-" + UUID().uuidString

    // MARK: - 会话状态

    /// 本次作答的题目（乱序 / 选项重排后的结果）；交卷时按它写记录。
    private(set) var session: [Question] = []
    private(set) var answers: [String: String] = [:]
    private(set) var index = 0
    private(set) var flagged = Set<String>()
    /// 练习态已经「看解析」的题号。
    private(set) var revealed = Set<String>()
    private(set) var elapsed = 0
    /// 本卷总时长（秒）。
    private(set) var total = 0
    private var startAt = Date()
    /// AI 复核覆盖的判分结果（题号 → 结果），随进度一起保存。
    private(set) var aiOverrides: [String: GradeResult] = [:]
    private(set) var aiBusy = Set<String>()
    private(set) var genBusy = false
    private(set) var result: ExamRecord?
    /// 交卷进行中（AI 复核可能耗时很久），期间禁止重复交卷。
    private(set) var submitting = false
    /// 交卷时手动跳过剩余的 AI 复核（只在 submitting 期间可点）。
    private(set) var skipAI = false
    /// 进页时发现的存档，等用户在弹窗里决定继续还是重来。
    private var resumeAttempt: Attempt?
    /// 每秒一跳的计时任务；不参与观察，否则每秒都会把整页重绘一遍。
    @ObservationIgnored private var timerTask: Task<Void, Never>?

    // MARK: - 展示开关（sheet / alert）

    var showNav = false
    var showSubmitAlert = false
    var showResumeAlert = false
    var aiCtx: AIContext?
    /// Esc 退出当前答题页（由 QuizView 注入 dismiss）。
    @ObservationIgnored var requestExit: (() -> Void)?

    /// iPad 手写区：草稿 / 答题两块独立画布，保存进度时一起落盘。
    let hand = HandwritingModel()

    /// 拍照作答：题目 id → 照片文件名。照片本身只存本机 photos 目录，这里只记名字。
    private(set) var photos: [String: [String]] = [:]
    /// 正在识别文字的题目 id；空串 = 空闲。
    private(set) var ocrBusyId = ""

    init(paper: Paper, mode: String, store: AppStore, source: PracticeSource? = nil) {
        self.paper = paper
        self.mode = mode
        self.store = store
        self.source = source
        var map: [String: String] = [:]
        if let source, source.questionRefs.count == paper.questions.count {
            for (i, q) in paper.questions.enumerated() { map[q.id] = source.questionRefs[i] }
        }
        self.sourceRefByQuestionId = map
    }

    // MARK: - 派生

    var isPractice: Bool { mode == "practice" }
    /// 视图要读设置时从这里取，视图层不直接碰 store。
    var settings: Settings { store.settings }
    var showNavButton: Bool { isPractice ? settings.practice.showNav : settings.exam.showNav }
    var remaining: Int { max(0, total - elapsed) }
    var unansweredCount: Int { session.filter { !answered($0) }.count }
    var currentQuestion: Question? { index < session.count ? session[index] : nil }
    var canGoPrev: Bool { index > 0 }
    var canGoNext: Bool { index + 1 < session.count }

    // MARK: - 生命周期

    /// 进页：收起标签栏（底部只留自己的「上一题 / 下一题」），准备会话并开始计时。
    func onAppear() {
        store.hideTabBar(tabBarOwner)
        prepare()
        startTimer()
        let center = KeyboardCommandCenter.shared
        center.set(.submit, owner: tabBarOwner) { [weak self] in self?.requestSubmit() }
        center.set(.prevQuestion, owner: tabBarOwner) { [weak self] in self?.goPrev() }
        center.set(.nextQuestion, owner: tabBarOwner) { [weak self] in self?.goNext() }
        center.set(.escape, owner: tabBarOwner) { [weak self] in self?.requestExit?() }
    }

    /// 离页：归还自己那份标签栏申请；没交卷就把进度存下来，下次可以接着答。
    func onDisappear() {
        store.showTabBar(tabBarOwner)
        stopTimer()
        KeyboardCommandCenter.shared.clear(owner: tabBarOwner)
        if result == nil, !submitting, !session.isEmpty { saveProgress(quiet: true) }
    }

    private func startTimer() {
        guard timerTask == nil else { return }
        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                _ = try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.onTick()
            }
        }
    }

    private func stopTimer() {
        timerTask?.cancel()
        timerTask = nil
    }

    private func onTick() {
        // 卷子还没就绪（正在问要不要续答）时不计时：此时 total 还是 0，
        // 考试模式会当场判「已到点」而交一份空卷。
        guard result == nil, !submitting, !session.isEmpty else { return }
        elapsed += 1
        if !isPractice, remaining == 0, settings.exam.autoSubmitOnTimeout { submit() }
    }

    // MARK: - 翻题与标记

    func goPrev() { if index > 0 { index -= 1 } }

    func goNext() { if index + 1 < session.count { index += 1 } }

    func jump(to i: Int) { if session.indices.contains(i) { index = i } }

    func toggleFlag(_ q: Question) {
        if flagged.contains(q.id) { flagged.remove(q.id) } else { flagged.insert(q.id) }
    }

    /// 复制题干到剪贴板：编程题的题干自带代码片段，要拿去别处跑或问 AI 时不用手敲。
    /// 复制的是页面上看到的那份纯文本（题库里的 HTML 标记已洗掉）。
    func copyQuestion(_ q: Question) {
        let text = Markup.plain(q.question, imageHint: false)
        guard !text.isEmpty else { return }
        UIPasteboard.general.string = text
        store.toast("题目已复制")
    }

    // MARK: - 编程题的运行输入

    /// 编程题「测试运行」的标准输入：题目 id → 用户填的内容。
    /// 只喂给解释器，不进成绩、不写数据文件；没填过时用题目 options[0] 当默认值。
    private(set) var runInputs: [String: String] = [:]

    /// 运行输入绑定：默认题目 options[0]，用户改过就用自己的。
    func runInputBinding(_ q: Question) -> Binding<String> {
        Binding(
            get: { self.runInputs[q.id] ?? (q.options.first ?? "") },
            set: { self.runInputs[q.id] = $0 }
        )
    }

    // MARK: - 拍照作答

    func photos(of q: Question) -> [String] { photos[q.id] ?? [] }

    /// 拍照 / 选图之后：按用户的选择存照片、识别文字，或两者都做。
    func attachPhoto(_ image: UIImage, to q: Question, keepPhoto: Bool, recognize: Bool) {
        var saved = false
        if keepPhoto {
            if let name = PhotoStore.save(image) {
                photos[q.id, default: []].append(name)
                saved = true
            } else {
                store.toast("照片保存失败，磁盘可能已满")
            }
        }
        // 照片存失败也不耽误识别：选了「两者都留」的人至少还能拿到文字。
        guard recognize else {
            if saved { store.toast("照片已存到本题作答") }
            return
        }
        ocrBusyId = q.id
        Task { @MainActor in
            let text = await PhotoOCR.recognize(image)
            if self.ocrBusyId == q.id { self.ocrBusyId = "" }
            guard !text.isEmpty else {
                self.store.toast("没识别出文字，可以改选「只存照片」")
                return
            }
            self.appendRecognized(text, to: q)
            self.store.toast("已识别出 " + String(text.count) + " 个字符")
        }
    }

    /// 识别结果接到原答案后面（原来有内容就换行隔开），不覆盖已经写好的内容。
    private func appendRecognized(_ text: String, to q: Question) {
        let old = answers[q.id] ?? ""
        if old.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            setAnswer(q, text)
        } else {
            setAnswer(q, old + "\n" + text)
        }
    }

    /// 删掉一张照片：引用和本机文件一起删。
    func removePhoto(_ name: String, from q: Question) {
        photos[q.id]?.removeAll { $0 == name }
        if photos[q.id]?.isEmpty == true { photos[q.id] = nil }
        PhotoStore.delete(name)
    }

    // MARK: - 作答

    func answer(_ q: Question) -> String { answers[q.id] ?? "" }

    func setAnswer(_ q: Question, _ text: String) { answers[q.id] = text }

    func answered(_ q: Question) -> Bool {
        let v = answers[q.id] ?? ""
        if q.type == .fill {
            return v.components(separatedBy: "||").contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }
        return !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func chosenLetters(_ q: Question) -> Set<Character> {
        Set((answers[q.id] ?? "").filter { $0.isLetter })
    }

    func blankCount(_ q: Question) -> Int {
        max(1, q.answer.components(separatedBy: "||").count)
    }

    /// 简答 / 编程的文本绑定。
    func answerBinding(_ q: Question) -> Binding<String> {
        Binding(get: { self.answers[q.id] ?? "" }, set: { v in self.setAnswer(q, v) })
    }

    /// 填空第 i 空的绑定：多个空在同一个答案串里用 || 分隔。
    func blankBinding(_ q: Question, _ i: Int) -> Binding<String> {
        Binding(
            get: {
                let parts = (self.answers[q.id] ?? "").components(separatedBy: "||")
                return i < parts.count ? parts[i] : ""
            },
            set: { v in
                var parts = (self.answers[q.id] ?? "").components(separatedBy: "||")
                while parts.count <= i { parts.append("") }
                parts[i] = v
                self.setAnswer(q, parts.joined(separator: "||"))
            }
        )
    }

    func choose(_ q: Question, _ letter: Character) {
        guard !revealed.contains(q.id) else { return }
        switch q.type {
        case .single:
            setAnswer(q, String(letter))
            revealIfInstant(q)
        case .multi:
            var cur = chosenLetters(q)
            if cur.contains(letter) { cur.remove(letter) } else { cur.insert(letter) }
            setAnswer(q, String(cur.sorted()))
        case .judge:
            setAnswer(q, letter == "A" ? "true" : "false")
            revealIfInstant(q)
        default:
            break
        }
    }

    private func revealIfInstant(_ q: Question) {
        if isPractice, settings.practice.instantFeedback { revealed.insert(q.id) }
    }

    // MARK: - 练习态即时反馈

    /// 多选 / 填空 / 大题必须点「确认本题」才判分；其余题型看是否开了即时判分。
    func needsConfirm(_ q: Question) -> Bool {
        if q.type == .multi || q.type == .fill || q.type == .shortAnswer || q.type == .programming { return true }
        return !settings.practice.instantFeedback
    }

    func confirm(_ q: Question) {
        revealed.insert(q.id)
        runAIReview(q)
    }

    /// 「确认本题」后：先亮本地判分，再让 AI 复核这一题，结论覆盖到判分卡并随交卷落库。
    private func runAIReview(_ q: Question) {
        let ua = answers[q.id] ?? ""
        let local = Grader(settings.grading).grade(q, ua)
        guard AIGrade.eligible(q, local, settings: settings) else { return }
        aiBusy.insert(q.id)
        Task { @MainActor in
            // 错题统一在交卷时按 overrides 收集，练习中不重复计数。
            let out = await AIGrade.reviewVerbose(q, userAnswer: ua, local: local, settings: settings)
            if let r = out.result {
                aiOverrides[q.id] = r
            } else if let e = out.error {
                store.toast(e)   // 失败原因透出，不再静默
            }
            aiBusy.remove(q.id)
        }
    }

    /// 本地判分；本题已由 AI 复核过就用 AI 的结果。
    func effectResult(_ q: Question) -> GradeResult {
        if let r = aiOverrides[q.id] { return r }
        return Grader(settings.grading).grade(q, answers[q.id] ?? "")
    }

    /// 填空 / 大题没开 AI 复核时给一句引导，不再静默失效。
    func aiHint(_ q: Question) -> String? {
        if q.type == .fill, !settings.grading.aiFill {
            return "填空 AI 复核未开启：设置 → 判分 打开后，语义对但写法不同的答案也能救回。"
        }
        if q.type == .shortAnswer, !settings.grading.aiShort {
            return "大题 AI 复核未开启：设置 → 判分 打开后按要点给分。"
        }
        return nil
    }

    /// 看解析后这个选项的批改态：0 中性 / 1 是正确答案 / 2 选错了。
    func optionState(_ q: Question, letter: Character, chosen: Bool) -> Int {
        guard revealed.contains(q.id) else { return 0 }
        let ans = q.answer.uppercased()
        let isRight: Bool
        if q.type == .judge {
            isRight = ans == (letter == "A" ? "TRUE" : "FALSE")
        } else {
            isRight = ans.contains(letter)
        }
        if isRight { return 1 }
        return chosen ? 2 : 0
    }

    /// AI 讲解：把题目、我的作答和展示用参考答案交给辅导页。
    func openAIExplain(_ q: Question) {
        aiCtx = AIContext(question: q,
                          userAnswer: answers[q.id] ?? "",
                          label: "第 " + String(index + 1) + " 题",
                          answerText: effectResult(q).answerDisplay)
    }

    /// AI 同类题：生成一道同考点同题型的新题，追加进「AI 同类题」试卷。
    func genSimilar(_ q: Question) {
        guard !genBusy else { return }
        genBusy = true
        Task { @MainActor in
            defer { genBusy = false }
            do {
                let nq = try await AIGen.generate(q, settings: settings)
                _ = store.addSimilarQuestions([nq], subject: paper.subject)
                store.toast("已生成同类题，追加到试卷「AI 同类题」")
            } catch {
                store.toast("生成同类题失败：" + error.localizedDescription)
            }
        }
    }

    // MARK: - 交卷

    /// 「完成 / 交卷」按钮：考试模式按设置先弹确认。
    func requestSubmit() {
        guard result == nil, !submitting else { return }
        if !isPractice, settings.exam.confirmSubmit {
            showSubmitAlert = true
        } else {
            submit()
        }
    }

    /// 跳过剩下的 AI 复核（只在 submitting 期间可点）。
    func skipAIReview() {
        guard submitting else { return }
        skipAI = true
    }

    /// 交卷：先让 AI 复核主观题（结论以 override 一次性并入判分），再写记录、清进度。
    func submit() {
        guard result == nil, !submitting else { return }
        submitting = true
        skipAI = false
        var p = paper
        p.questions = session
        // 题目乱序后 session 与原始 paper.questions 顺序不同：按题目 id 重建与 session 同序的引用。
        var submitSource = source
        if let s = source, !sourceRefByQuestionId.isEmpty {
            var aligned = s
            aligned.questionRefs = session.map { sourceRefByQuestionId[$0.id] ?? $0.id }
            submitSource = aligned
        }
        let qs = session
        let ans = answers
        let shots = photos
        let sec = elapsed
        let started = startAt
        let cfg = settings.grading
        let settingsSnap = settings
        Task { @MainActor in
            defer { submitting = false }
            // 本地判分放到后台线程：题量大时主线程只负责更新进度与最终落库。
            // Grader 在循环外建一次复用，不再每题重新创建。
            let graded = await Task.detached(priority: .userInitiated) {
                let grader = Grader(cfg)
                var results: [String: GradeResult] = [:]
                results.reserveCapacity(qs.count)
                var pending = 0
                for q in qs {
                    let ua = ans[q.id] ?? ""
                    let r = grader.grade(q, ua)
                    results[q.id] = r
                    if AIGrade.eligible(q, r, settings: settingsSnap) { pending += 1 }
                }
                return (results, pending)
            }.value
            let localResults = graded.0
            let pending = graded.1
            if pending > 0 {
                store.toast("🤖 AI 正在复核 " + String(pending) + " 道主观题…")
            }
            var overrides: [String: GradeResult] = [:]
            var firstError: String?
            for q in qs {
                if skipAI { break }
                let ua = ans[q.id] ?? ""
                guard let local = localResults[q.id] else { continue }
                guard AIGrade.eligible(q, local, settings: settings) else { continue }
                let out = await AIGrade.reviewVerbose(q, userAnswer: ua, local: local, settings: settings)
                if let r = out.result {
                    overrides[q.id] = r
                } else if firstError == nil {
                    firstError = out.error
                }
            }
            if let e = firstError { store.toast(e) }
            let rec = store.submit(paper: p, mode: mode, answers: ans,
                                   startAt: started, usedSec: sec, overrides: overrides,
                                   photos: shots, preGraded: localResults, source: submitSource)
            aiOverrides.merge(overrides) { a, _ in a }
            result = rec
            store.toast(isPractice ? "练习完成，得分 " + String(format: "%.1f", rec.gotScore) : "已交卷")
        }
    }

    // MARK: - 进度保存与恢复

    /// 保存当前作答进度（含手写画布），退出后可继续作答。
    func saveProgress(quiet: Bool = false) {
        guard result == nil, !submitting, !session.isEmpty else { return }
        let a = Attempt(id: AppStore.attemptId(paper.id, mode),
                        paperId: paper.id, paperTitle: paper.title, mode: mode,
                        index: index, answers: answers, flagged: flagged, revealed: revealed,
                        elapsed: elapsed, total: total, startAt: startAt, aiOverrides: aiOverrides,
                        order: session.map { $0.id },
                        draft: hand.draftData, answerSheet: hand.answerData,
                        photos: photos, savedAt: Date())
        store.saveAttempt(a)
        if !quiet { store.toast("进度已保存，可从试卷列表继续作答") }
    }

    /// 有存档先弹窗问「继续作答 / 重新开始」，不再默默恢复。
    private func prepare() {
        guard session.isEmpty else { return }
        if let a = store.attempt(paper.id, mode), attemptIsValid(a) {
            resumeAttempt = a
            showResumeAlert = true
            return
        }
        prepareFresh()
    }

    /// 进度与当前卷题目是否对得上（题目增删过则视为失效）。
    private func attemptIsValid(_ a: Attempt) -> Bool {
        !paper.questions.isEmpty && restoredOrder(a).count == paper.questions.count
    }

    /// 按保存时的题目顺序还原（乱序卷保持同一顺序）。
    private func restoredOrder(_ a: Attempt) -> [Question] {
        let byId = Dictionary(paper.questions.map { ($0.id, $0) },
                              uniquingKeysWith: { first, _ in first })
        return a.order.compactMap { byId[$0] }
    }

    func resumeSaved() {
        if let a = resumeAttempt { restoreAttempt(a) }
        resumeAttempt = nil
        showResumeAlert = false
    }

    func restartFresh() {
        store.deleteAttempt(AppStore.attemptId(paper.id, mode))
        resumeAttempt = nil
        showResumeAlert = false
        prepareFresh()
    }

    /// 弹窗里选「返回」：不动存档，直接离开。
    func cancelResume() {
        resumeAttempt = nil
        showResumeAlert = false
    }

    private func restoreAttempt(_ a: Attempt) {
        let restored = restoredOrder(a)
        session = restored
        answers = a.answers
        flagged = a.flagged
        revealed = a.revealed
        index = min(max(0, a.index), max(0, restored.count - 1))
        elapsed = a.elapsed
        total = a.total
        startAt = a.startAt
        aiOverrides = a.aiOverrides
        // 题目对不上的照片（题库重新导入过、题号变了）直接清掉，免得留一堆没人看的文件。
        let ids = Set(restored.map(\.id))
        for (qid, names) in a.photos where !ids.contains(qid) { PhotoStore.delete(names) }
        photos = a.photos.filter { ids.contains($0.key) }
        hand.restore(draft: a.draft, answer: a.answerSheet)
        store.toast("已恢复上次保存的进度，可继续作答")
    }

    private func prepareFresh() {
        startAt = Date()
        session = QuizViewModel.buildSession(paper, practice: isPractice, settings: settings)
        let mins = isPractice ? max(1, paper.duration)
                              : max(1, settings.exam.duration > 0 ? settings.exam.duration : paper.duration)
        total = mins * 60
        elapsed = 0
    }

    /// 成绩单上的「再做一遍」：清空作答与存档，重新组卷。
    func restart() {
        result = nil
        answers = [:]
        revealed = []
        flagged = []
        index = 0
        elapsed = 0
        aiOverrides = [:]
        // 照片只清引用、不删文件：上一份成绩单和错题集还引用着它们。
        photos = [:]
        hand.reset()
        store.deleteAttempt(AppStore.attemptId(paper.id, mode))
        startAt = Date()
        session = QuizViewModel.buildSession(paper, practice: isPractice, settings: settings)
    }

    // MARK: - 组卷（乱序 + 选项重排并同步重映射答案）

    static func buildSession(_ paper: Paper, practice: Bool, settings: Settings) -> [Question] {
        var qs = paper.questions
        let shuffleQ = practice ? settings.practice.shuffleQuestions : settings.exam.shuffleQuestions
        let shuffleO = practice ? settings.practice.shuffleOptions : settings.exam.shuffleOptions
        if shuffleQ { qs.shuffle() }
        if shuffleO {
            qs = qs.map { q -> Question in
                guard q.type == .single || q.type == .multi, q.options.count > 1 else { return q }
                let n = q.options.count
                var order = Array(0..<n)
                order.shuffle()
                var out = q
                out.options = order.map { q.options[$0] }
                out.answer = remapAnswer(q.answer, order: order)
                return out
            }
        }
        return qs
    }

    static func remapAnswer(_ answer: String, order: [Int]) -> String {
        var mapped: [Character] = []
        for ch in answer.uppercased() {
            guard let oldIdx = Grader.letters.firstIndex(of: ch) else { continue }
            guard let newIdx = order.firstIndex(of: oldIdx), newIdx < Grader.letters.count else { continue }
            mapped.append(Grader.letters[newIdx])
        }
        return String(Set(mapped).sorted())
    }
}
