//
//  ResultViewModel.swift
//  智阅题库 · 成绩单
//
//  成绩单的业务状态与动作：AI 讲解上下文、AI 同类题生成，
//  以及老记录没有选项 / 答案 / 解析快照时回题库反查题目。
//  读写 AppStore 的地方全部收在这一层，视图只读状态、发动作。
//

import Foundation
import SwiftUI

@MainActor
@Observable
final class ResultViewModel {
    // MARK: - 依赖

    @ObservationIgnored private let store: AppStore
    /// 这份成绩单对应的作答记录。
    let record: ExamRecord

    // MARK: - 状态

    /// 当前要讲解的题目；非 nil 时弹出 AI 讲解页。
    var aiContext: AIContext?
    /// 正在生成同类题的题目 id 集合：每题独立进度，互不覆盖（037 / 189）。
    var genBusyIds = Set<String>()
    @ObservationIgnored private var genTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var alive = true

    init(store: AppStore, record: ExamRecord) {
        self.store = store
        self.record = record
    }

    /// AI 讲解页 / 出同类题要用的设置。
    var settings: Settings { store.settings }

    /// 得分率：满分为 0 时按 0 算，避免除零。
    var pct: Double { record.fullScore > 0 ? record.gotScore / record.fullScore : 0 }

    // MARK: - 题目反查

    /// 记录里带了交卷时的选项 / 答案快照就优先用快照；没有（旧记录）才回题库反查。
    /// 选项乱序的卷子回看时也能正确对照，AI 讲解不会指错选项。
    func question(for it: RecordItem) -> Question {
        if !it.options.isEmpty || !it.answer.isEmpty || !it.explanation.isEmpty {
            return Question(id: it.id,
                            type: it.type,
                            question: it.question,
                            options: it.options,
                            answer: it.answer.isEmpty ? it.answerDisplay : it.answer,
                            score: it.full,
                            explanation: it.explanation)
        }
        if let p = store.papers.first(where: { $0.id == record.paperId }),
           let q = p.questions.first(where: { $0.id == it.id }) { return q }
        for p in store.papers {
            if let q = p.questions.first(where: { $0.id == it.id }) { return q }
        }
        return Question(id: it.id,
                        type: it.type,
                        question: it.question,
                        options: [],
                        answer: it.answerDisplay,
                        score: it.full,
                        explanation: "")
    }

    // MARK: - 动作

    /// 发起 AI 讲解：题目 + 我的作答 + 展示用参考答案一起交给讲解页。
    func askAI(_ it: RecordItem, index: Int) {
        aiContext = AIContext(question: question(for: it),
                              userAnswer: it.userAnswer,
                              label: "第 " + String(index + 1) + " 题",
                              answerText: it.answerDisplay)
    }

    /// AI 同类题：生成后追加到「AI 同类题」试卷，每题独立进度，离开页面取消未完成请求（037 / 188 / 189）。
    func genSimilar(_ it: RecordItem) {
        let q = question(for: it)
        let key = it.id
        guard !genBusyIds.contains(key) else { return }
        genBusyIds.insert(key)
        let settings = store.settings
        let subject = record.subject
        genTasks[key]?.cancel()
        genTasks[key] = Task { @MainActor [weak self] in
            defer {
                self?.genBusyIds.remove(key)
                self?.genTasks.removeValue(forKey: key)
            }
            do {
                let nq = try await AIGen.generate(q, settings: settings)
                guard let self, self.alive, !Task.isCancelled else { return }
                _ = self.store.addSimilarQuestions([nq], subject: subject)
                self.store.toast("已生成同类题，追加到试卷「AI 同类题」")
            } catch {
                guard let self, self.alive, !Task.isCancelled else { return }
                self.store.toast("生成同类题失败：" + error.localizedDescription)
            }
        }
    }

    /// 离开成绩单：取消仍在执行的同类题生成，防止退出后继续写入题库（188）。
    func cancelAll() {
        alive = false
        for (_, t) in genTasks { t.cancel() }
        genTasks.removeAll()
        genBusyIds.removeAll()
    }
}
