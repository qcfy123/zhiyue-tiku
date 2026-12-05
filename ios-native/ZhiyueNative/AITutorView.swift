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

    private let cfg: AICfg
    private let key: String
    private let modelName: String
    private var history: [AIChatMessage] = []
    private var started = false

    init(context: AIContext, settings: Settings) {
        cfg = settings.ai
        key = AIKeyStore.load()
        modelName = settings.ai.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let head = settings.ai.system.trimmingCharacters(in: .whitespacesAndNewlines)
        let sys = (head.isEmpty ? AICfg.defaultSystem : head)
            + "\n\n当前题目：\n" + AITutor.block(context)
        history = [AIChatMessage("system", sys)]
    }

    /// 与网页版 aiQuestionBlock 对齐：题型 / 题干 / 选项 / 参考答案 / 解析 / 我的作答。
    static func block(_ c: AIContext) -> String {
        var out: [String] = []
        out.append("【题型】" + c.question.type.short)
        out.append("【题干】" + c.question.question)
        if !c.question.options.isEmpty {
            let opts = c.question.options.enumerated().map { pair -> String in
                let letter = Grader.letters[min(pair.offset, Grader.letters.count - 1)]
                return String(letter) + ". " + pair.element
            }
            out.append("【选项】" + opts.joined(separator: " / "))
        }
        let answer = c.answerText.isEmpty ? c.question.answer : c.answerText
        out.append("【参考答案】" + answer)
        if !c.question.explanation.isEmpty {
            out.append("【解析】" + c.question.explanation)
        }
        out.append("【我的作答】" + (c.userAnswer.isEmpty ? "（未作答）" : c.userAnswer))
        return out.joined(separator: "\n")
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
        send("请讲解这道题：先点明考点，再逐步推理，最后指出我这次作答错在哪里、以后怎么避免。")
    }

    func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !busy else { return }
        input = ""
        bubbles.append(Bubble(mine: true, text: t))
        history.append(AIChatMessage("user", t))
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
}

struct AITutorView: View {
    let ctx: AIContext
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: AITutor

    init(ctx: AIContext, settings: Settings) {
        self.ctx = ctx
        _model = StateObject(wrappedValue: AITutor(context: ctx, settings: settings))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { sp in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            header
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
            .background(Color(.systemGroupedBackground))
            .navigationTitle("AI 讲解")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { model.start() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(ctx.label + " · " + ctx.question.type.short)
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(ctx.question.question)
                .font(.footnote)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func bubble(_ b: AITutor.Bubble) -> some View {
        HStack(spacing: 0) {
            if b.mine { Spacer(minLength: 44) }
            Text(b.text.isEmpty ? " " : b.text)
                .font(.system(size: 15))
                .textSelection(.enabled)
                .foregroundColor(b.failed ? .red : .primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(b.mine ? Color.accentColor.opacity(0.16)
                                     : Color(.secondarySystemGroupedBackground))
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
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Button {
                model.send(model.input)
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 30))
            }
            .disabled(model.busy || model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
