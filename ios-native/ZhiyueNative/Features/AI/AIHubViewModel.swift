//
//  AIHubViewModel.swift
//  智阅题库 · AI 辅导入口
//
//  会话清单、行文案、删除、重命名 / 归档、新建自由会话；视图只负责排版与跳转。
//

import Foundation
import SwiftUI

@MainActor
@Observable
final class AIHubViewModel {
    private let store: AppStore
    /// 是否显示已归档会话。
    var showArchived = false

    init(store: AppStore) {
        self.store = store
    }

    // MARK: - 读取

    /// 全部 AI 会话（题目讲解 + 自由会话），按最近更新排序。
    var sessions: [ChatSession] { store.sessions(includeArchived: showArchived) }

    /// 未归档会话数量（用于“显示已归档”开关）。
    var activeCount: Int { store.sessions(includeArchived: false).count }
    var archivedCount: Int { store.chats.values.filter(\.archived).count }

    /// 进会话时要用的设置快照。
    var settings: Settings { store.settings }

    /// 历史分析按更新时间倒序全部展示（不再只显示前 30 条）。
    var analyses: [WrongAnswerAnalysis] {
        store.aiAnalyses.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// 行标题：会话自带标题优先，老数据没标题时按类型兜底。
    func title(_ s: ChatSession) -> String {
        let t = s.title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return t }
        return s.kind == "free" ? "自由会话" : "题目讲解"
    }

    /// 行副标题：聊过几轮 + 最近更新时间。
    func meta(_ s: ChatSession) -> String {
        String(s.turns.filter { $0.role == "assistant" && !$0.failed }.count) + " 轮 · "
            + String(Clock.display(s.updatedAt).prefix(16))
            + (s.archived ? " · 已归档" : "")
    }

    /// 题目会话的讲解上下文；自由会话或题目已删掉时返回 nil。
    func context(for s: ChatSession) -> AIContext? {
        if s.kind == "free" { return nil }
        guard let q = resolve(s) else { return nil }
        let key = AITutorViewModel.parseSessionKey(s.id)
        return AIContext(question: q, userAnswer: "", label: "题目讲解", answerText: "",
                         paperId: key.paperId)
    }

    /// 找回会话对应的题目：优先用存下来的快照，老数据按 key 里的题号去题库 / 错题集找。
    private func resolve(_ s: ChatSession) -> Question? {
        if s.kind == "free" { return nil }
        if let q = s.question { return q }
        let key = AITutorViewModel.parseSessionKey(s.id)
        let qid = key.questionId
        guard !qid.isEmpty else { return nil }
        if !key.paperId.isEmpty, let hit = store.question(for: QuestionRef.make(key.paperId, qid)) {
            return hit.question
        }
        // 旧会话无 paperId：同题号可能出现在多套试卷，只有唯一匹配时才敢绑定（A50）。
        var matches: [Question] = []
        for p in store.papers {
            if let q = p.questions.first(where: { $0.id == qid }) { matches.append(q) }
        }
        if matches.count == 1 { return matches[0] }
        if matches.isEmpty, let w = store.wrong.first(where: { $0.question.id == qid }) { return w.question }
        return nil
    }

    // MARK: - 动作

    /// 新建自由会话，返回它的 key。
    func newFreeSessionId() -> String { store.newFreeChatId() }

    /// 左滑删除会话。
    func delete(_ offsets: IndexSet) {
        let list = sessions
        for i in offsets where i < list.count {
            store.clearChat(list[i].id)
        }
    }

    func rename(_ s: ChatSession, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        store.renameChat(s.id, title: t)
    }

    func toggleArchive(_ s: ChatSession) {
        store.archiveChat(s.id, !s.archived)
    }
}
