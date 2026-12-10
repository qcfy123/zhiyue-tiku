//
//  AITutorViewModel.swift
//  智阅题库 · AI 讲解 / 自由会话
//
//  会话状态与全部动作：回填历史、流式提问、清空、写回 AppStore。
//  视图只负责排版与绑定，读写 AppStore 与钥匙串都在这里。
//

import Foundation
import SwiftUI

@MainActor
@Observable
final class AITutorViewModel {
    /// 气泡：一条消息一格；流式回复时原地追加文本（打字机效果）。
    struct Bubble: Identifiable {
        let id = UUID()
        var mine: Bool
        var text: String
        var failed = false
    }

    var bubbles: [Bubble] = []
    var input = ""
    var busy = false
    /// 只存 user / assistant，供写回 AppStore（与网页版一样不落 system）。
    var transcript: [AIChatMessage] = []
    /// 已聊过几轮（按 assistant 条数算）。
    var rounds = 0

    /// 题目讲解上下文；自由会话为 nil。
    let ctx: AIContext?
    /// 自由会话 id（AppStore.newFreeChatId() 或历史会话续聊）。
    let freeId: String?

    /// 自由会话（无题目上下文）：不自动发第一问。
    var isFree: Bool { ctx == nil }

    /// 会话 key：题目会话 = 题号 + 题干前 40 字；自由会话 = free|UUID。
    var chatKey: String {
        if let ctx { return AppStore.aiChatKey(ctx.question) }
        return freeId ?? ""
    }

    /// 导航标题：续聊时带上「上次聊过几轮」。
    var titleText: String {
        let base = isFree ? "AI 会话" : "AI 讲解"
        return rounds > 0 ? base + "（上次聊过 " + String(rounds) + " 轮）" : base
    }

    private let store: AppStore
    private let cfg: AICfg
    private let modelName: String
    /// 发给模型的完整上下文：system + 已聊过的每一轮。
    @ObservationIgnored private var history: [AIChatMessage] = []
    @ObservationIgnored private var started = false

    init(store: AppStore, ctx: AIContext?, freeSessionId: String?, settings: Settings) {
        self.store = store
        self.ctx = ctx
        self.freeId = freeSessionId
        cfg = settings.ai
        modelName = settings.ai.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let head = settings.ai.system.trimmingCharacters(in: .whitespacesAndNewlines)
        var sys = head.isEmpty ? AICfg.defaultSystem : head
        if let ctx {
            sys += "\n\n当前题目：\n" + AITutorViewModel.block(ctx)
        }
        history = [AIChatMessage("system", sys)]
    }

    /// API Key 存在钥匙串里：用的时候再读，初始化阶段不碰钥匙串。
    private var key: String { SecretStore.aiKey }

    /// 与网页版 aiQuestionBlock 对齐：题型 / 题干 / 选项 / 参考答案 / 解析 / 我的作答。
    static func block(_ c: AIContext) -> String {
        var out: [String] = []
        out.append("【题型】" + c.question.type.short)
        out.append("【题干】" + Markup.plain(c.question.question))
        if !c.question.options.isEmpty {
            let opts = c.question.options.enumerated().map { pair -> String in
                let letter = Grader.letters[min(pair.offset, Grader.letters.count - 1)]
                return String(letter) + ". " + Markup.plain(pair.element)
            }
            out.append("【选项】" + opts.joined(separator: " / "))
        }
        let answer = Markup.plain(c.answerText.isEmpty ? c.question.answer : c.answerText)
        out.append("【参考答案】" + answer)
        if !c.question.explanation.isEmpty {
            out.append("【解析】" + Markup.plain(c.question.explanation))
        }
        out.append("【我的作答】" + (c.userAnswer.isEmpty ? "（未作答）" : Markup.plain(c.userAnswer)))
        return out.joined(separator: "\n")
    }

    // MARK: - 生命周期

    /// 上次聊过的内容回填：只补一次，且不触发自动讲解。
    func hydrate() {
        guard !started else { return }
        let saved = store.chatTurns(chatKey)
        guard !saved.isEmpty else { return }
        for m in saved where m.role == "user" || m.role == "assistant" {
            bubbles.append(Bubble(mine: m.role == "user", text: m.content))
            history.append(m)
            transcript.append(m)
        }
        rounds = transcript.filter { $0.role == "assistant" }.count
        started = true
    }

    /// 首次进入：缺 Key / 缺模型名先给出提示，题目会话再自动发第一问。
    func start() {
        guard !started else { return }
        started = true
        if key.isEmpty {
            bubbles.append(Bubble(mine: false,
                                  text: "还没有配置 API Key。打开「设置 → AI 辅导」，填好接口格式、模型名和 Key 之后回来点一次「AI 讲解」。",
                                  failed: true))
            return
        }
        if modelName.isEmpty {
            bubbles.append(Bubble(mine: false,
                                  text: "还没有填模型名。打开「设置 → AI 辅导」填一个，例如 gpt-4o-mini / deepseek-chat / qwen-plus。",
                                  failed: true))
            return
        }
        if isFree {
            bubbles.append(Bubble(mine: false, text: "自由会话已就绪，直接在下方输入你的问题。"))
            return
        }
        send("请讲解这道题：先点明考点，再逐步推理，最后指出我这次作答错在哪里、以后怎么避免。")
    }

    // MARK: - 动作

    /// 发一句提问：先落用户气泡，再流式接收回复，回复写回 transcript。
    func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !busy else { return }
        input = ""
        bubbles.append(Bubble(mine: true, text: t))
        history.append(AIChatMessage("user", t))
        transcript.append(AIChatMessage("user", t))
        // 提问先存一次：回复还没回来就退出，会话里也留得住这句。
        persist()
        let slot = bubbles.count
        bubbles.append(Bubble(mine: false, text: ""))
        busy = true
        let client = AIClient(cfg: cfg, key: key)
        let msgs = history
        Task { @MainActor in
            do {
                var acc = ""
                try await client.chat(msgs) { d in
                    acc += d
                    if slot < self.bubbles.count { self.bubbles[slot].text = acc }
                }
                let final = acc.trimmingCharacters(in: .whitespacesAndNewlines)
                if final.isEmpty {
                    if slot < self.bubbles.count {
                        self.bubbles[slot].text = "模型这次没有返回内容，可以再问一次。"
                        self.bubbles[slot].failed = true
                    }
                } else {
                    self.history.append(AIChatMessage("assistant", final))
                    self.transcript.append(AIChatMessage("assistant", final))
                    self.rounds = self.transcript.filter { $0.role == "assistant" }.count
                    self.persist()
                }
            } catch {
                if slot < self.bubbles.count {
                    self.bubbles[slot].text = "⚠️ " + error.localizedDescription
                    self.bubbles[slot].failed = true
                }
            }
            self.busy = false
        }
    }

    /// 清空本对话：气泡与 transcript 一起清，system 保留，AppStore 里的会话也删掉。
    func clearChat() {
        bubbles.removeAll()
        transcript.removeAll()
        rounds = 0
        started = false
        if let sys = history.first, sys.role == "system" {
            history = [sys]
        } else {
            history = []
        }
        store.clearChat(chatKey)
    }

    /// 写回 AppStore：题目会话带题目快照，自由会话用第一句提问当标题。
    private func persist() {
        guard !transcript.isEmpty else { return }
        if let ctx {
            store.saveChat(chatKey, transcript, kind: "question",
                           title: String(Markup.plain(ctx.question.question).prefix(30)),
                           question: ctx.question)
        } else {
            let firstUser = transcript.first { $0.role == "user" }?.content ?? ""
            store.saveChat(chatKey, transcript, kind: "free",
                           title: String(firstUser.prefix(20)))
        }
    }
}
