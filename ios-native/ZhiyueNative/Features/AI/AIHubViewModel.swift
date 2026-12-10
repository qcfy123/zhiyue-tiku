//
//  AIHubViewModel.swift
//  智阅题库 · AI 辅导入口
//
//  会话清单、行文案、删除、新建自由会话、找回题目；视图只负责排版与跳转。
//

import Foundation
import SwiftUI

@MainActor
@Observable
final class AIHubViewModel {
    private let store: AppStore

    init(store: AppStore) {
        self.store = store
    }

    // MARK: - 读取

    /// 全部 AI 会话（题目讲解 + 自由会话），按最近更新排序。
    var sessions: [ChatSession] { store.sessions }

    /// 进会话时要用的设置快照。
    var settings: Settings { store.settings }

    /// 行标题：会话自带标题优先，老数据没标题时按类型兜底。
    func title(_ s: ChatSession) -> String {
        let t = s.title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return t }
        return s.kind == "free" ? "自由会话" : "题目讲解"
    }

    /// 行副标题：聊过几轮 + 最近更新时间。
    func meta(_ s: ChatSession) -> String {
        String(s.turns.filter { $0.role == "assistant" }.count) + " 轮 · "
            + String(Clock.display(s.updatedAt).prefix(16))
    }

    /// 题目会话的讲解上下文；自由会话或题目已删掉时返回 nil（按原 key 继续聊）。
    func context(for s: ChatSession) -> AIContext? {
        guard let q = resolve(s) else { return nil }
        return AIContext(question: q, userAnswer: "", label: "题目讲解", answerText: "")
    }

    /// 找回会话对应的题目：优先用存下来的快照，老数据按 key 里的题号去题库 / 错题集找。
    private func resolve(_ s: ChatSession) -> Question? {
        if s.kind == "free" { return nil }
        if let q = s.question { return q }
        let qid = String(s.id.prefix(while: { $0 != "·" }))
        guard !qid.isEmpty else { return nil }
        for p in store.papers {
            if let q = p.questions.first(where: { $0.id == qid }) { return q }
        }
        if let w = store.wrong.first(where: { $0.question.id == qid }) { return w.question }
        return nil
    }

    // MARK: - 动作

    /// 新建自由会话，返回它的 key。
    func newFreeSessionId() -> String { store.newFreeChatId() }

    /// 左滑删除会话。
    func delete(_ offsets: IndexSet) {
        let list = store.sessions
        for i in offsets where i < list.count {
            store.clearChat(list[i].id)
        }
    }
}
