//
//  AIHubView.swift
//  智阅题库 · AI 辅导入口（题库页左上角）
//
//  历史会话列表（哪些题用过 AI 提问 + 自由会话）：点进去继续聊，右上角新建会话。
//  列表、删除与题目找回都在 AIHubViewModel 里。
//

import SwiftUI

struct AIHubView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        // store 只能从环境里取，视图的 init 拿不到，所以套一层把 ViewModel 交给 @State 托管。
        AIHubContent(vm: AIHubViewModel(store: store))
    }
}

private struct AIHubContent: View {
    @State private var vm: AIHubViewModel
    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal
    /// 新建自由会话的跳转：纯呈现状态，留在视图里。
    @State private var newFree = false
    @State private var newFreeId = ""

    init(vm: AIHubViewModel) {
        _vm = State(initialValue: vm)
    }

    var body: some View {
        Group {
            if vm.sessions.isEmpty && store.aiAnalyses.isEmpty {
                GlassEmptyState(icon: "sparkles",
                                title: "还没有 AI 会话",
                                hint: "在题目里点「AI 讲解」发起提问，或点右上角新建自由会话。\n对话自动保存，随时回来接着聊。",
                                actionTitle: "新建会话") { startFree() }
                    .padding(16)
            } else {
                // 用 List 才能拿到左滑删除。
                List {
                    if !store.aiAnalyses.isEmpty {
                        Section("错题分析记录") {
                            ForEach(Array(store.aiAnalyses.sorted { $0.updatedAt > $1.updatedAt }.prefix(30))) { a in
                                NavigationLink {
                                    QuestionDetailView(ref: store.resolveRef(a.questionRef))
                                } label: {
                                    analysisRow(a)
                                }
                                .glassListRow(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                            }
                        }
                    }
                    ForEach(vm.sessions) { s in
                        NavigationLink { destination(for: s) } label: { row(s) }
                            .glassListRow(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                    }
                    .onDelete { vm.delete($0) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                // 标签栏浮在页面上：末尾垫出空位，最后一条会话能滚到标签栏上面。
                .contentMargins(.bottom, TabBarMetrics.scrollClearance, for: .scrollContent)
            }
        }
        .pageBG()
        .navigationTitle("AI 辅导")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                GlassIconButton(system: "square.and.pencil", inToolbar: true) { startFree() }
            }
        }
        .navigationDestination(isPresented: $newFree) {
            AITutorView(freeSessionId: newFreeId, settings: vm.settings)
        }
    }

    // MARK: - 子视图

    private func analysisRow(_ a: WrongAnswerAnalysis) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "lightbulb")
                .font(.system(size: 16))
                .foregroundColor(pal.warn)
                .frame(width: 40, height: 40)
                .background(Circle().fill(pal.warn.opacity(0.14)))
            VStack(alignment: .leading, spacing: 3) {
                Text(AnalysisErrorType.label(a.effectiveErrorType)).font(.subheadline.weight(.medium))
                Text(a.analysis.reason.isEmpty ? a.analysis.knowledgePoint : a.analysis.reason)
                    .font(.caption).foregroundColor(.secondary).lineLimit(2)
                Text(Clock.display(a.updatedAt)).font(.caption2).foregroundColor(.secondary)
            }
        }
    }

    private func row(_ s: ChatSession) -> some View {
        HStack(spacing: 12) {
            Image(systemName: s.kind == "free" ? "bubble.left.and.bubble.right" : "book.closed")
                .font(.system(size: 17))
                .foregroundColor(pal.primary)
                .frame(width: 40, height: 40)
                .background(Circle().fill(pal.primary.opacity(0.14)))
            VStack(alignment: .leading, spacing: 3) {
                Text(vm.title(s))
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(vm.meta(s))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    @ViewBuilder
    private func destination(for s: ChatSession) -> some View {
        if let ctx = vm.context(for: s) {
            AITutorView(ctx: ctx, settings: vm.settings)
        } else {
            // 自由会话，或题目已删掉的老会话：按原 key 继续聊。
            AITutorView(freeSessionId: s.id, settings: vm.settings)
        }
    }

    // MARK: - 动作

    private func startFree() {
        newFreeId = vm.newFreeSessionId()
        newFree = true
    }
}
