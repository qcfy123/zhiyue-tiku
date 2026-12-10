import SwiftUI

/// AI 独立入口（题库页左上角）：
/// 历史会话列表（哪些题用过 AI 提问 + 自由会话），点进去继续聊，右上角新建会话。
struct AIHubView: View {
    @EnvironmentObject var store: Store
    @State private var newFree = false
    @State private var newFreeId = ""

    var body: some View {
        Group {
            if store.sessions.isEmpty {
                GlassEmptyState(icon: "sparkles",
                                title: "还没有 AI 会话",
                                hint: "在题目里点「AI 讲解」发起提问，或点右上角新建自由会话。\n对话自动保存，随时回来接着聊。",
                                actionTitle: "新建会话") { startFree() }
                    .padding(16)
            } else {
                List {
                    ForEach(store.sessions) { s in
                        NavigationLink { destination(for: s) } label: { row(s) }
                            .glassListRow(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                    }
                    .onDelete(perform: deleteSessions)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .pageBG()
        .navigationTitle("AI 辅导")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                GlassIconButton(system: "square.and.pencil") { startFree() }
            }
        }
        .navigationDestination(isPresented: $newFree) {
            AITutorView(freeSessionId: newFreeId, settings: store.settings)
        }
    }

    // MARK: - 子视图

    private func row(_ s: ChatSession) -> some View {
        HStack(spacing: 12) {
            Image(systemName: s.kind == "free" ? "bubble.left.and.bubble.right" : "book.closed")
                .font(.system(size: 17))
                .foregroundColor(store.pal.primary)
                .frame(width: 40, height: 40)
                .background(Circle().fill(store.pal.primary.opacity(0.14)))
            VStack(alignment: .leading, spacing: 3) {
                Text(rowTitle(s))
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(String(s.turns.filter { $0.role == "assistant" }.count) + " 轮 · "
                     + String(Clock.display(s.updatedAt).prefix(16)))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    private func rowTitle(_ s: ChatSession) -> String {
        let t = s.title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return t }
        return s.kind == "free" ? "自由会话" : "题目讲解"
    }

    @ViewBuilder
    private func destination(for s: ChatSession) -> some View {
        if let q = resolve(s) {
            AITutorView(ctx: AIContext(question: q, userAnswer: "", label: "题目讲解", answerText: ""),
                        settings: store.settings)
        } else {
            // 自由会话，或题目已删掉的老会话：按原 key 继续聊。
            AITutorView(freeSessionId: s.id, settings: store.settings)
        }
    }

    // MARK: - 动作

    private func startFree() {
        newFreeId = store.newFreeChatId()
        newFree = true
    }

    /// 找回会话对应的题目：优先用存下来的快照，老数据按 key 里的题号去题库/错题集找。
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

    private func deleteSessions(_ offsets: IndexSet) {
        let list = store.sessions
        for i in offsets where i < list.count {
            store.clearChat(list[i].id)
        }
    }
}
