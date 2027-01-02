//
//  AITutorViewModel.swift
//  智阅题库 · AI 讲解 / 自由会话
//
//  会话状态与全部动作：回填历史、排队提问、停止生成、单条重试、失败现场持久化、
//  清空取消在途任务、写回 AppStore。视图只负责排版与绑定。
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
        var partial = false
        var queued = false
        var retryText: String? = nil
        /// 同一轮问答（user + assistant）共用的 turnID：排队占位、失败重试按它精确定位。
        var turnId: String? = nil
    }

    /// 待发送的一轮：发送时就预占助手气泡位置，保证界面顺序始终是 问→答→问→答。
    private struct PendingTurn {
        let turnId: String
        let text: String
        let bubbleId: UUID
    }

    var bubbles: [Bubble] = []
    var input = ""
    var busy = false
    /// 只存 user / assistant，供写回 AppStore（与网页版一样不落 system）。
    var transcript: [AIChatMessage] = []
    /// 已聊过几轮（按成功的 assistant 条数算）。
    var rounds = 0
    /// 会话已在其他窗口被删除：不再允许写回，避免已删会话复活。
    private(set) var sessionDeleted = false

    /// 题目讲解上下文；自由会话为 nil。
    let ctx: AIContext?
    /// 自由会话 id（AppStore.newFreeChatId() 或历史会话续聊）。
    let freeId: String?
    /// 本窗口标识：用于多窗口 toast / 标签栏状态隔离。
    let windowID: String

    /// 自由会话（无题目上下文）：不自动发第一问。
    var isFree: Bool { freeSession }

    /// 会话 key：题目会话带 paperId；自由会话 = free|UUID；续聊历史会话保持原 key。
    var chatKey: String { sessionKey }

    /// 导航标题：续聊时带上「上次聊过几轮」。
    var titleText: String {
        let base = isFree ? "AI 会话" : (ctx == nil ? "AI 讲解（原题已删除）" : "AI 讲解")
        return rounds > 0 ? base + "（上次聊过 " + String(rounds) + " 轮）" : base
    }

    /// 当前模型配置实时从设置读取：页面打开后修改模型 / 参数立即生效（010）。
    private var cfg: AICfg { store.settings.ai }
    private var modelName: String {
        store.settings.ai.model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private let store: AppStore
    private let sessionKey: String
    private let freeSession: Bool
    private let wasExisting: Bool
    /// 发给模型的完整上下文：system + 成功的每一轮。
    @ObservationIgnored private var history: [AIChatMessage] = []
    @ObservationIgnored private var hydrated = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var requestToken = 0
    @ObservationIgnored private var pendingQueue: [PendingTurn] = []
    @ObservationIgnored private var lastPersistedTurns: [AIChatMessage] = []

    init(store: AppStore, ctx: AIContext?, freeSessionId: String?, settings: Settings,
         windowID: String = "main") {
        self.store = store
        self.ctx = ctx
        self.freeId = freeSessionId
        self.windowID = windowID
        if let ctx {
            var key = AppStore.aiChatKey(ctx.question, paperId: ctx.paperId)
            // 旧版会话没有 paperId：同题旧 key 存在时继续沿用，避免历史“消失”。
            if store.chats[key] == nil {
                let legacy = AppStore.aiChatKey(ctx.question)
                if store.chats[legacy] != nil { key = legacy }
            }
            sessionKey = key
            freeSession = false
        } else {
            sessionKey = freeSessionId ?? ""
            freeSession = true
        }
        wasExisting = store.chats[sessionKey] != nil
        history = [AITutorViewModel.systemMessage(store: store, ctx: ctx)]
    }

    /// 从历史会话直接续聊：原样使用会话 key 与类型，原题删除后也不误判成自由会话（018）。
    init(store: AppStore, session: ChatSession, settings: Settings, windowID: String = "main") {
        self.store = store
        self.windowID = windowID
        if session.kind == "free" {
            self.ctx = nil
            self.freeId = session.id
            self.freeSession = true
        } else {
            let parsed = AITutorViewModel.parseSessionKey(session.id)
            var q = session.question
            if q == nil, !parsed.paperId.isEmpty, !parsed.questionId.isEmpty {
                q = store.question(for: QuestionRef.make(parsed.paperId, parsed.questionId))?.question
            }
            if let q {
                self.ctx = AIContext(question: q, userAnswer: "", label: "题目讲解",
                                     answerText: "", paperId: parsed.paperId)
            } else {
                self.ctx = nil
            }
            self.freeId = nil
            self.freeSession = false
        }
        self.sessionKey = session.id
        self.wasExisting = true
        history = [AITutorViewModel.systemMessage(store: store, ctx: self.ctx)]
    }

    /// 会话 key 解析：新 key `paperId:qid·题干`，旧 key `qid·题干`。
    static func parseSessionKey(_ key: String) -> (paperId: String, questionId: String) {
        let head = String(key.split(separator: "·", maxSplits: 1).first ?? "")
        if let parsed = QuestionRef.parse(head) {
            return (parsed.paperId, parsed.questionId)
        }
        return ("", head)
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

    private static func systemMessage(store: AppStore, ctx: AIContext?) -> AIChatMessage {
        let ai = store.settings.ai
        let head = ai.system.trimmingCharacters(in: .whitespacesAndNewlines)
        var sys = head.isEmpty ? AICfg.defaultSystem : head
        if let ctx { sys += "\n\n当前题目：\n" + AITutorViewModel.block(ctx) }
        return AIChatMessage("system", sys)
    }

    /// 每次请求前用最新设置重建 system 消息（010）。
    private func syncSystemMessage() {
        let sys = AITutorViewModel.systemMessage(store: store, ctx: ctx)
        if !history.isEmpty, history[0].role == "system" {
            history[0] = sys
        } else {
            history.insert(sys, at: 0)
        }
    }

    // MARK: - 生命周期

    /// 上次聊过的内容回填：只补一次；只有真正恢复到历史会话才跳过首次启动（F-007）。
    func hydrate() {
        guard !hydrated else { return }
        hydrated = true
        let saved = store.chatTurns(chatKey)
        guard !saved.isEmpty else { return }   // 新会话：保持 started = false，交给 start() 执行首次启动
        var normalized: [AIChatMessage] = []
        var currentTurn: String? = nil
        var currentUserText: String? = nil
        for m in saved where m.role == "user" || m.role == "assistant" {
            var msg = m
            if msg.turnId == nil {
                if msg.role == "user" {
                    msg.turnId = UUID().uuidString
                } else {
                    msg.turnId = currentTurn ?? UUID().uuidString
                }
            }
            if msg.role == "user" {
                currentTurn = msg.turnId
                currentUserText = msg.content
            }
            normalized.append(msg)
            // 失败气泡重进会话后仍可点重试：从同轮的用户提问恢复重试文本（F-008）
            let retry = (msg.role == "assistant" && msg.failed) ? (currentUserText ?? "") : nil
            bubbles.append(Bubble(mine: msg.role == "user", text: msg.content,
                                  failed: msg.failed, partial: msg.partial,
                                  retryText: retry, turnId: msg.turnId))
        }
        transcript = normalized
        rebuildHistory()
        rounds = transcript.filter { $0.role == "assistant" && !$0.failed }.count
        lastPersistedTurns = saved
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
        guard ctx != nil else {
            bubbles.append(Bubble(mine: false, text: "原题已删除，可继续追问历史内容，或返回新建会话。"))
            return
        }
        send("请讲解这道题：先点明考点，再逐步推理，最后指出我这次作答错在哪里、以后怎么避免。")
    }

    // MARK: - 动作

    /// 发一句提问：请求进行中时进入待发送队列，并为这一轮预占助手气泡位置（F-010）。
    func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        guard !sessionDeleted else {
            store.toast("会话已在其他窗口删除，无法继续发送", window: windowID)
            return
        }
        input = ""
        sendTurn(t, turnId: UUID().uuidString)
    }

    private func sendTurn(_ t: String, turnId: String) {
        bubbles.append(Bubble(mine: true, text: t, turnId: turnId))
        let placeholder = Bubble(mine: false, text: "", queued: busy, turnId: turnId)
        bubbles.append(placeholder)
        if busy {
            pendingQueue.append(PendingTurn(turnId: turnId, text: t, bubbleId: placeholder.id))
            return
        }
        startRequest(t, turnId: turnId, placeholderId: placeholder.id)
    }

    private func startRequest(_ t: String, turnId: String, placeholderId: UUID) {
        guard !sessionDeleted else { return }
        guard let slot = bubbles.firstIndex(where: { $0.id == placeholderId }) else { return }
        if wasExisting && store.chats[chatKey] == nil {
            markDeleted()
            return
        }
        bubbles[slot].queued = false
        bubbles[slot].text = ""
        syncSystemMessage()
        let userMsg = AIChatMessage("user", t, turnId: turnId)
        history.append(userMsg)
        transcript.append(userMsg)
        persist()
        busy = true
        requestToken &+= 1
        let token = requestToken
        let msgs = history
        let client = AIClient(cfg: cfg, key: key)
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            var acc = ""
            // 流式增量批量刷新：SSE 解析在后台，界面最多约 60ms 更新一次，长回答不刷爆 SwiftUI。
            let clock = ContinuousClock()
            var lastFlush = clock.now
            do {
                for try await event in client.streamChat(msgs) {
                    if Task.isCancelled { throw CancellationError() }
                    guard token == self.requestToken else { return }
                    switch event {
                    case .delta(let d):
                        acc += d
                        let now = clock.now
                        if now - lastFlush >= .milliseconds(60) {
                            lastFlush = now
                            if slot < self.bubbles.count { self.bubbles[slot].text = acc }
                        }
                    case .done:
                        break
                    }
                }
                guard token == self.requestToken else { return }
                let final = acc.trimmingCharacters(in: .whitespacesAndNewlines)
                if final.isEmpty { throw AIError.empty }
                self.history.append(AIChatMessage("assistant", final, turnId: turnId))
                self.transcript.append(AIChatMessage("assistant", final, turnId: turnId))
                if slot < self.bubbles.count {
                    self.bubbles[slot].text = final
                    self.bubbles[slot].failed = false
                    self.bubbles[slot].partial = false
                    self.bubbles[slot].retryText = nil
                }
                self.rounds = self.transcript.filter { $0.role == "assistant" && !$0.failed }.count
                self.persist()
            } catch {
                guard token == self.requestToken else { return }
                self.handleFailure(error: error, partial: acc, slot: slot, userText: t, turnId: turnId)
            }
            guard token == self.requestToken else { return }
            self.busy = false
            self.task = nil
            self.startNextQueued()
        }
    }

    private func handleFailure(error: Error, partial: String, slot: Int, userText: String, turnId: String) {
        // 失败的用户问题不留在模型上下文里，避免连续 user 消息 / 污染后续回答（004 / 011）。
        if let last = history.last, last.role == "user" { history.removeLast() }
        if let ui = transcript.lastIndex(where: { $0.role == "user" && $0.turnId == turnId }) {
            transcript[ui].failed = true
        }
        let partialText = partial.trimmingCharacters(in: .whitespacesAndNewlines)
        let cancelled = error is CancellationError
        let reason: String
        if cancelled {
            reason = partialText.isEmpty ? "已停止生成" : partialText + "\n\n（已停止生成）"
        } else {
            let msg = error.localizedDescription.isEmpty ? "生成失败" : error.localizedDescription
            reason = partialText.isEmpty ? "⚠️ " + msg : partialText + "\n\n⚠️ " + msg
        }
        let isPartial = !partialText.isEmpty
        if slot < bubbles.count {
            bubbles[slot].text = reason
            bubbles[slot].failed = true
            bubbles[slot].partial = isPartial
            bubbles[slot].retryText = userText
            bubbles[slot].turnId = turnId
        }
        transcript.append(AIChatMessage("assistant", reason, failed: true, partial: isPartial, turnId: turnId))
        persist()
    }

    private func startNextQueued() {
        guard !sessionDeleted, !pendingQueue.isEmpty else { return }
        let next = pendingQueue.removeFirst()
        startRequest(next.text, turnId: next.turnId, placeholderId: next.bubbleId)
    }

    /// 停止当前生成（002）：保留已接收的部分回答，任务取消后不会再写回。
    func stop() {
        guard busy else { return }
        task?.cancel()
    }

    /// 单条失败重试（005 / F-009）：按 turnID 精确移除被点击那一轮的问答对，再重新发送同一问题。
    func retryFailed(_ bubbleID: UUID) {
        guard !busy, let idx = bubbles.firstIndex(where: { $0.id == bubbleID }),
              bubbles[idx].failed else { return }
        let turnId = bubbles[idx].turnId
        let text = bubbles[idx].retryText
            ?? bubbles.prefix(idx).reversed().first(where: { $0.mine })?.text
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let turnId {
            bubbles.removeAll { $0.turnId == turnId }
            transcript.removeAll { $0.turnId == turnId }
        } else {
            // 极旧数据兜底：无 turnID 时按相邻的失败助手/用户消息配对
            bubbles.remove(at: idx)
            if idx > 0, bubbles[idx - 1].mine { bubbles.remove(at: idx - 1) }
            if let ai = transcript.lastIndex(where: { $0.role == "assistant" && $0.failed }) {
                transcript.remove(at: ai)
                if ai > 0, transcript[ai - 1].role == "user" { transcript.remove(at: ai - 1) }
            }
        }
        rebuildHistory()
        rounds = transcript.filter { $0.role == "assistant" && !$0.failed }.count
        persist()
        sendTurn(text, turnId: turnId ?? UUID().uuidString)
    }

    /// 清空本对话：取消在途任务与队列，气泡、transcript、AppStore 会话一起清（003）。
    func clearChat() {
        requestToken &+= 1
        task?.cancel()
        task = nil
        pendingQueue.removeAll()
        busy = false
        bubbles.removeAll()
        transcript.removeAll()
        rounds = 0
        lastPersistedTurns = []
        history = [AITutorViewModel.systemMessage(store: store, ctx: ctx)]
        started = true
        store.clearChat(chatKey)
    }

    /// 离开页面：取消在途请求；已收到的部分内容由取消路径保留（006 / 008 / 009）。
    func cancelForExit() {
        pendingQueue.removeAll()
        task?.cancel()
    }

    private func rebuildHistory() {
        history = [AITutorViewModel.systemMessage(store: store, ctx: ctx)]
        for m in transcript where (m.role == "user" || m.role == "assistant") && !m.failed {
            history.append(m)
        }
    }

    private func markDeleted() {
        sessionDeleted = true
        busy = false
        bubbles.append(Bubble(mine: false, text: "该会话已在其他窗口被删除，本次内容不会再次保存。", failed: true))
    }

    /// 写回 AppStore：题目会话带题目快照，自由会话用第一句提问当标题；
    /// 多窗口同会话时把另一窗口新增的消息并进来，避免整份 transcript 互相覆盖（178）。
    private func persist() {
        guard !transcript.isEmpty else { return }
        if wasExisting && store.chats[chatKey] == nil {
            markDeleted()
            return
        }
        var toSave = transcript
        if let cur = store.chats[chatKey] {
            let incoming = cur.turns.filter { m in !toSave.contains(m) }
            if !incoming.isEmpty, cur.turns != lastPersistedTurns {
                toSave = cur.turns + toSave.filter { m in !cur.turns.contains(m) }
            }
        }
        if let ctx {
            store.saveChat(chatKey, toSave, kind: "question",
                           title: String(Markup.plain(ctx.question.question).prefix(30)),
                           question: ctx.question)
        } else if freeSession {
            let firstUser = toSave.first { $0.role == "user" }?.content ?? ""
            store.saveChat(chatKey, toSave, kind: "free", title: String(firstUser.prefix(20)))
        } else {
            // 续聊已删除原题的旧会话：保留原标题，不拿第一句提问覆盖。
            store.saveChat(chatKey, toSave, kind: "question", title: nil)
        }
        lastPersistedTurns = toSave
    }
}
