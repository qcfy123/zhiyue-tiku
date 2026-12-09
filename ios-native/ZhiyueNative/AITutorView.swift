import SwiftUI
import UIKit

/// 一次 AI 讲解的上下文：题目 + 我的作答 + 展示用参考答案。
struct AIContext: Identifiable {
    let id = UUID()
    var question: Question
    var userAnswer: String
    var label: String
    var answerText: String
}

final class AITutor: ObservableObject {
    struct Bubble: Identifiable {
        let id = UUID()
        var mine: Bool
        var text: String
        var failed = false
    }

    @Published var bubbles: [Bubble] = []
    @Published var input = ""
    @Published var busy = false
    /// 只存 user / assistant，供外层写回 Store（与网页版一样不落 system）。
    @Published var transcript: [AIChatMessage] = []
    @Published var rounds = 0

    private let cfg: AICfg
    private let key: String
    private let modelName: String
    private var history: [AIChatMessage] = []
    private var started = false
    /// 自由会话（无题目上下文）：不自动发第一问。
    let isFree: Bool

    init(context: AIContext?, settings: Settings) {
        cfg = settings.ai
        key = AIKeyStore.load()
        modelName = settings.ai.model.trimmingCharacters(in: .whitespacesAndNewlines)
        isFree = context == nil
        let head = settings.ai.system.trimmingCharacters(in: .whitespacesAndNewlines)
        var sys = head.isEmpty ? AICfg.defaultSystem : head
        if let context {
            sys += "\n\n当前题目：\n" + AITutor.block(context)
        }
        history = [AIChatMessage("system", sys)]
    }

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

    /// 上次聊过的内容回填：只补一次，且不触发自动讲解。
    func hydrate(_ saved: [AIChatMessage]) {
        guard !started, !saved.isEmpty else { return }
        for m in saved where m.role == "user" || m.role == "assistant" {
            bubbles.append(Bubble(mine: m.role == "user", text: m.content))
            history.append(m)
            transcript.append(m)
        }
        rounds = transcript.filter { $0.role == "assistant" }.count
        started = true
    }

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

    func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !busy else { return }
        input = ""
        bubbles.append(Bubble(mine: true, text: t))
        history.append(AIChatMessage("user", t))
        transcript.append(AIChatMessage("user", t))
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

    /// 清空本对话：DOM 与 transcript 一起清，system 保留。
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
    }
}

struct AITutorView: View {
    /// 题目讲解上下文；自由会话为 nil。
    let ctx: AIContext?
    /// 自由会话 id（Store.newFreeChatId() 或历史会话续聊）。
    let freeId: String?
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: AITutor
    @State private var confirmClear = false

    private var chatKey: String {
        if let ctx { return Store.aiChatKey(ctx.question) }
        return freeId ?? ""
    }

    private var titleText: String {
        let base = ctx == nil ? "AI 会话" : "AI 讲解"
        return model.rounds > 0 ? base + "（上次聊过 " + String(model.rounds) + " 轮）" : base
    }

    init(ctx: AIContext, settings: Settings) {
        self.ctx = ctx
        self.freeId = nil
        _model = StateObject(wrappedValue: AITutor(context: ctx, settings: settings))
    }

    init(freeSessionId: String, settings: Settings) {
        self.ctx = nil
        self.freeId = freeSessionId
        _model = StateObject(wrappedValue: AITutor(context: nil, settings: settings))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { sp in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            header
                            if model.rounds > 0 {
                                Text("接着上次的对话继续问，历史已恢复。")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            ForEach(model.bubbles) { b in
                                bubble(b).id(b.id)
                            }
                            if model.busy {
                                HStack(spacing: 8) {
                                    ProgressView()
                                    Text("思考中…").font(.caption).foregroundColor(.secondary)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                        .padding(14)
                    }
                    .onChange(of: model.bubbles.count) { _ in
                        if let last = model.bubbles.last {
                            withAnimation { sp.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                }
                inputBar
            }
            .pageBG()
            .navigationTitle(titleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        confirmClear = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(model.bubbles.isEmpty)
                }
            }
            .alert("清空本对话？", isPresented: $confirmClear) {
                Button("清空", role: .destructive) {
                    model.clearChat()
                    store.clearChat(chatKey)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只清除本会话的 AI 聊天记录，题目和作答不受影响。")
            }
            .task {
                model.hydrate(store.chatTurns(chatKey))
                model.start()
            }
            .onChange(of: model.transcript) { turns in
                if turns.isEmpty { return }
                if let ctx {
                    store.saveChat(chatKey, turns, kind: "question",
                                   title: String(Markup.plain(ctx.question.question).prefix(30)),
                                   question: ctx.question)
                } else {
                    let firstUser = turns.first { $0.role == "user" }?.content ?? ""
                    store.saveChat(chatKey, turns, kind: "free",
                                   title: String(firstUser.prefix(20)))
                }
            }
        }
    }

    @ViewBuilder
    private var header: some View {
        if let ctx {
            VStack(alignment: .leading, spacing: 4) {
                Text(ctx.label + " · " + ctx.question.type.short)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                MarkupText(raw: ctx.question.question)
                    .font(.footnote)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .glassCard(10)
        }
    }

    private func bubble(_ b: AITutor.Bubble) -> some View {
        HStack(spacing: 0) {
            if b.mine { Spacer(minLength: 44) }
            Text(b.text.isEmpty ? " " : b.text)
                .font(.system(size: 15))
                .textSelection(.enabled)
                .foregroundColor(b.failed ? store.pal.bad : (b.mine ? .white : .primary))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(b.mine
                              ? AnyShapeStyle(LinearGradient(colors: [store.pal.gradStart, store.pal.gradEnd],
                                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                              : AnyShapeStyle(store.pal.primary.opacity(0.10)))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(colors: [Color.white.opacity(b.mine ? 0.45 : (store.pal.dark ? 0.30 : 0.55)),
                                                            Color.white.opacity(0.06)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                        }
                        .shadow(color: Color.black.opacity(store.pal.dark ? 0.30 : 0.08), radius: 6, y: 2)
                )
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = b.text
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                    }
                }
            if !b.mine { Spacer(minLength: 44) }
        }
        .frame(maxWidth: .infinity, alignment: b.mine ? .trailing : .leading)
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("继续追问…", text: $model.input, axis: .vertical)
                .lineLimit(1...4)
                .padding(10)
                .background(store.pal.primary.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(store.pal.dark ? 0.22 : 0.5), lineWidth: 1)
                }
            Button {
                model.send(model.input)
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 31))
                    .foregroundStyle(LinearGradient(colors: [store.pal.gradStart, store.pal.gradEnd],
                                                    startPoint: .top, endPoint: .bottom))
                    .shadow(color: store.pal.primary.opacity(0.4), radius: 6, y: 2)
            }
            .buttonStyle(GlassPressStyle(scale: 0.88))
            .disabled(model.busy || model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(store.pal.primary.opacity(0.08))
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.18)).frame(height: 0.5) }
    }
}
