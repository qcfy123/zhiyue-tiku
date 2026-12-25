//
//  AIHubView.swift
//  智阅题库 · AI 辅导入口（题库页左上角）
//
//  历史会话列表（哪些题用过 AI 提问 + 自由会话）：点进去继续聊，右上角新建会话。
//  列表、删除、重命名 / 归档与题目找回都在 AIHubViewModel 里。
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
    /// 重命名会话。
    @State private var renameTarget: ChatSession?
    @State private var renameText = ""

    init(vm: AIHubViewModel) {
        _vm = State(initialValue: vm)
    }

    var body: some View {
        @Bindable var vm = vm
        Group {
            if vm.sessions.isEmpty && vm.analyses.isEmpty {
                GlassEmptyState(icon: "sparkles",
                                title: "还没有 AI 会话",
                                hint: "在题目里点「AI 讲解」发起提问，或点右上角新建自由会话。\n对话自动保存，随时回来接着聊。",
                                actionTitle: "新建会话") { startFree() }
                    .padding(16)
            } else {
                // 用 List 才能拿到左滑删除。
                List {
                    if !vm.analyses.isEmpty {
                        Section("错题分析记录") {
                            ForEach(vm.analyses) { a in
                                NavigationLink {
                                    AnalysisDetailView(analysis: a)
                                } label: {
                                    analysisRow(a)
                                }
                                .glassListRow(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                            }
                        }
                    }
                    if vm.archivedCount > 0 {
                        Section {
                            Button {
                                vm.showArchived.toggle()
                            } label: {
                                Label(vm.showArchived ? "隐藏已归档会话" : "显示已归档会话（" + String(vm.archivedCount) + "）",
                                      systemImage: vm.showArchived ? "archivebox.fill" : "archivebox")
                                    .font(.footnote)
                            }
                        }
                    }
                    ForEach(vm.sessions) { s in
                        NavigationLink { destination(for: s) } label: { row(s) }
                            .glassListRow(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                            .contextMenu {
                                Button {
                                    renameTarget = s
                                    renameText = vm.title(s)
                                } label: {
                                    Label("重命名", systemImage: "pencil")
                                }
                                Button {
                                    vm.toggleArchive(s)
                                } label: {
                                    Label(s.archived ? "取消归档" : "归档", systemImage: s.archived ? "archivebox" : "archivebox.fill")
                                }
                            }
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
                    .accessibilityLabel("新建会话")
            }
        }
        .navigationDestination(isPresented: $newFree) {
            AITutorView(freeSessionId: newFreeId, settings: vm.settings)
        }
        .alert("重命名会话", isPresented: Binding(get: { renameTarget != nil },
                                                set: { if !$0 { renameTarget = nil } })) {
            TextField("会话名称", text: $renameText)
            Button("保存") {
                if let t = renameTarget { vm.rename(t, to: renameText) }
                renameTarget = nil
            }
            Button("取消", role: .cancel) { renameTarget = nil }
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
        // 原样使用会话 key / 类型续聊：原题删除后也能打开历史，不会错当自由会话（018）。
        AITutorView(session: s, settings: vm.settings)
    }

    // MARK: - 动作

    private func startFree() {
        newFreeId = vm.newFreeSessionId()
        newFree = true
    }
}

/// AI 分析历史完整详情：原题被删除后仍能查看完整分析内容（152）。
struct AnalysisDetailView: View {
    let analysis: WrongAnswerAnalysis
    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal
    @State private var current: WrongAnswerAnalysis?
    @State private var confirmDelete = false

    private var a: WrongAnswerAnalysis { current ?? analysis }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("错误类型").font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Menu {
                            ForEach(AnalysisErrorType.allCases, id: \.rawValue) { t in
                                Button(t.label) {
                                    store.setAnalysisCorrectedType(a.id, type: t.rawValue)
                                    current = store.aiAnalyses.first { $0.id == a.id }
                                }
                            }
                        } label: {
                            GlassTag(text: AnalysisErrorType.label(a.effectiveErrorType), tone: .warn)
                        }
                    }
                    if store.questionChanged(analysis: a) {
                        Text("题目内容已修改或原题已删除，以下分析基于保存时的快照")
                            .font(.caption2).foregroundColor(.orange)
                    }
                    Text(Clock.display(a.updatedAt)).font(.caption2).foregroundColor(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(14)

                if let q = a.questionSnapshot {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("原题快照").font(.caption).foregroundColor(.secondary)
                        MarkupText(raw: q.question).font(.subheadline.weight(.medium))
                        MarkupImages(raw: q.question)
                        Text("正确答案：" + (a.correctAnswer.isEmpty ? Grader(store.settings.grading).displayAnswer(q) : a.correctAnswer))
                            .font(.caption).foregroundColor(.secondary)
                        Text("你的作答：" + (a.userAnswer.isEmpty ? "（未作答）" : a.userAnswer))
                            .font(.caption).foregroundColor(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(14)
                }

                analysisFields
                actions
            }
            .padding(16)
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("AI 错因分析")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("删除这条 AI 分析？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                store.deleteAnalysis(a.id)
                current = nil
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var analysisFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            field("错在哪里", a.analysis.reason)
            field("正确思路", a.analysis.correctExplanation)
            field("记忆技巧", a.analysis.memoryTip)
            if !a.analysis.knowledgePoint.isEmpty {
                HStack(spacing: 8) {
                    Text("建议知识点：" + a.analysis.knowledgePoint).font(.caption).lineLimit(1)
                    Spacer()
                    let linked = store.knowledgePoints(for: a.questionRef).contains { $0.name == a.analysis.knowledgePoint }
                    GlassSmallButton(title: linked ? "已关联" : "确认关联", icon: "link", disabled: linked) {
                        if store.confirmSuggestedKnowledge(ref: a.questionRef, name: a.analysis.knowledgePoint) != nil {
                            store.toast("已关联知识点：" + a.analysis.knowledgePoint)
                        } else {
                            store.toast("关联失败：知识点名称可能重复")
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    @ViewBuilder
    private func field(_ title: String, _ text: String) -> some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption.weight(.semibold)).foregroundColor(.secondary)
                Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if let hit = store.question(for: a.questionRef) {
                NavigationLink {
                    QuestionDetailView(ref: QuestionRef.make(hit.paper.id, hit.question.id))
                } label: {
                    Label("打开题目详情", systemImage: "doc.text.magnifyingglass")
                        .font(.footnote)
                }
                .buttonStyle(GlassPressStyle(scale: 0.97))
            }
            if let q = a.questionSnapshot {
                NavigationLink {
                    WrongAnalysisDetailPractice(analysis: a, question: q)
                } label: {
                    Label("错因巩固练习", systemImage: "play.fill")
                        .font(.footnote)
                }
                .buttonStyle(GlassPressStyle(scale: 0.97))
            }
            Spacer()
            GlassSmallButton(title: "删除", icon: "trash", destructive: true) { confirmDelete = true }
        }
    }
}

/// 原题已删除时的轻量回看页：只展示题目快照，不依赖题库。
private struct WrongAnalysisDetailPractice: View {
    let analysis: WrongAnswerAnalysis
    let question: Question
    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("原题已不在题库中，以下为分析时保存的题目快照。")
                    .font(.caption).foregroundColor(.secondary)
                MarkupText(raw: question.question, size: store.settings.fontSize, weight: .medium)
                MarkupImages(raw: question.question)
                if !question.options.isEmpty {
                    ForEach(Array(question.options.enumerated()), id: \.offset) { pair in
                        HStack(alignment: .top, spacing: 8) {
                            Text(String(Grader.letters[min(pair.offset, Grader.letters.count - 1)]))
                                .font(.caption.bold())
                            MarkupText(raw: pair.element).font(.subheadline)
                        }
                    }
                }
                Text("正确答案：" + (analysis.correctAnswer.isEmpty ? question.answer : analysis.correctAnswer))
                    .font(.subheadline.weight(.semibold)).foregroundColor(pal.ok)
                if !analysis.analysis.reason.isEmpty {
                    Text("错因：" + analysis.analysis.reason).font(.footnote)
                }
            }
            .padding(16)
        }
        .pageBG()
        .navigationTitle("错因回看")
        .navigationBarTitleDisplayMode(.inline)
    }
}
