//
//  WrongDetailView.swift
//  智阅题库 · 错题详情
//
//  只读 item + 排版；讲解、出同类题、掌握状态都交给 WrongDetailViewModel。
//

import SwiftUI

struct WrongDetailView: View {
    @Environment(AppStore.self) private var store
    let item: WrongItem

    var body: some View {
        WrongDetailContent(item: item, store: store)
    }
}

/// 详情主体。store 来自环境、只能在 body 里拿到，所以由这一层把 store 交给 ViewModel。
private struct WrongDetailContent: View {
    @State private var vm: WrongDetailViewModel
    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal
    @Environment(\.dismiss) private var dismiss
    /// AI 讲解弹窗 / 单题重做的推入：纯呈现状态，留在视图里。
    @State private var aiCtx: AIContext?
    @State private var startRedo = false
    // AI 错题分析
    @State private var analysis: WrongAnswerAnalysis?
    @State private var analysisLoading = false
    @State private var analysisError = ""
    @State private var confirmAnalyze = false
    @State private var practiceRun: BuiltPractice?
    @State private var analysisTask: Task<Void, Never>?
    @State private var showCollectionPicker = false
    @State private var learnKp: KnowledgePoint?
    @State private var practiceBusy = false

    private var questionRef: String { QuestionRef.make(vm.item.paperId, vm.item.question.id) }

    @MainActor
    init(item: WrongItem, store: AppStore) {
        _vm = State(initialValue: WrongDetailViewModel(item: item, store: store))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 6) {
                        GlassTag(text: vm.item.question.type.short, tone: .primary)
                        GlassTag(text: "错 " + String(vm.item.wrongCount) + " 次", tone: .bad)
                        Spacer()
                    }
                    MarkupText(raw: vm.item.question.question, size: vm.fontSize, weight: .medium, imageHint: false)
                        .fixedSize(horizontal: false, vertical: true)

                    MarkupImages(raw: vm.item.question.question)

                    if !vm.item.question.options.isEmpty {
                        VStack(spacing: 8) {
                            ForEach(Array(vm.item.question.options.enumerated()), id: \.offset) { pair in
                                // 选项超过 26 个时夹住下标，避免越界崩溃。
                                GlassOptionRow(letter: String(Grader.letters[min(pair.offset, Grader.letters.count - 1)]),
                                               text: pair.element,
                                               fontSize: vm.fontSize) {}
                                    .disabled(true)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("正确答案").font(.caption).foregroundColor(.secondary)
                        MarkupText(raw: vm.answerText).font(.subheadline.weight(.semibold)).foregroundColor(pal.ok)
                        Text("你的作答").font(.caption).foregroundColor(.secondary).padding(.top, 4)
                        MarkupText(raw: vm.item.userAnswer.isEmpty ? "（未作答）" : vm.item.userAnswer)
                            .font(.subheadline)
                            .foregroundColor(pal.bad)
                        // 拍照作答留下的照片。
                        if !vm.item.photos.isEmpty {
                            PhotoStrip(names: vm.item.photos)
                                .padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .glassCard(12)

                    if !vm.item.question.explanation.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("解析").font(.caption).foregroundColor(.secondary)
                            MarkupText(raw: vm.item.question.explanation)
                                .font(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .glassCard(12)
                    }

                    // 三个按钮在窄屏上一行放不下：换成可换行排布，不再被挤掉。
                    FlowRow(spacing: 8, lineSpacing: 8) {
                        GlassSmallButton(title: vm.aiTitle, icon: "sparkles") {
                            aiCtx = vm.makeAIContext()
                        }
                        GlassSmallButton(title: vm.genBusy ? "生成中…" : "AI 同类题",
                                         icon: "wand.and.stars", disabled: vm.genBusy) { vm.genSimilar() }
                        GlassSmallButton(title: "重做本题", icon: "arrow.counterclockwise") { startRedo = true }
                    }

                    analysisSection

                    Text("来源：" + vm.item.paperTitle)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .padding(16)
            }
            .pageBG()
            .navigationTitle("错题详情")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $aiCtx) { ctx in
                AITutorView(ctx: ctx, settings: vm.settings)
                    .environment(\.flowBG, false)
            }
            .navigationDestination(isPresented: $startRedo) {
                QuizView(paper: vm.redoPaper, mode: "practice", source: vm.redoSource)
            }
            .navigationDestination(item: $practiceRun) { run in
                QuizView(paper: run.paper, mode: run.mode, source: run.source)
            }
            .navigationDestination(item: $learnKp) { kp in
                KnowledgeDetailView(kpId: kp.id)
            }
            .sheet(isPresented: $showCollectionPicker) {
                NavigationStack {
                    List {
                        if store.activeCollections().isEmpty {
                            Text("还没有专题，可先在「题库 → 专题夹」新建").font(.footnote).foregroundColor(.secondary)
                        }
                        ForEach(store.activeCollections()) { c in
                            let on = store.collectionsContaining(questionRef).contains { $0.id == c.id }
                            Button {
                                if on { store.removeQuestion(questionRef, fromCollection: c.id) }
                                else { store.addQuestion(questionRef, toCollection: c.id) }
                                store.toast(on ? "已从专题「" + c.name + "」移除" : "已加入专题「" + c.name + "」")
                                showCollectionPicker = false
                            } label: {
                                HStack {
                                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    Text(c.name)
                                    Spacer()
                                    Text(String(store.collectionRefs(c.id).count) + " 题").font(.caption2).foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                    .navigationTitle("加入专题夹")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("关闭") { showCollectionPicker = false }
                        }
                    }
                }
                .environment(\.flowBG, false)
            }
            .onAppear {
                analysis = store.findAnalysis(questionRef: questionRef, question: vm.item.question,
                                              userAnswer: vm.item.userAnswer)
            }
            .confirmationDialog("用 AI 分析这道错题？", isPresented: $confirmAnalyze, titleVisibility: .visible) {
                Button("开始分析") { runAnalysis(force: false) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将把题目、选项、标准答案与你的作答发送到已配置的 AI 接口；历史作答摘要发送受设置开关控制。AI 不会修改标准答案。")
            }
            .onDisappear { analysisTask?.cancel() }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    GlassIconButton(system: "xmark", inToolbar: true) {
                        analysisTask?.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    GlassIconButton(system: vm.item.mastered ? "checkmark.circle.fill" : "checkmark.circle",
                                    inToolbar: true) {
                        vm.toggleMastered()
                        dismiss()
                    }
                }
            }
        }
    }

    // MARK: - AI 错题分析

    private var analysisSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("AI 错题分析").font(.subheadline.weight(.semibold))
            if analysisLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("AI 正在分析错因…").font(.footnote).foregroundColor(.secondary)
                }
            }
            if !analysisError.isEmpty {
                Text("⚠️ " + analysisError).font(.caption).foregroundColor(.orange)
            }
            if let a = analysis {
                analysisBody(a)
            } else if !analysisLoading {
                GlassSmallButton(title: "AI 分析错因", icon: "sparkles", prominent: true) {
                    confirmAnalyze = true
                }
                Text("AI 会分析错误类型、错因、正确思路与记忆技巧；结果保存在本机，不自动修改标准答案。")
                    .font(.caption2).foregroundColor(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    @ViewBuilder
    private func analysisBody(_ a: WrongAnswerAnalysis) -> some View {
        if store.questionChanged(analysis: a) {
            Text("题目内容已修改，以下分析基于旧快照").font(.caption2).foregroundColor(.orange)
        }
        HStack(spacing: 8) {
            Text("错误类型").font(.caption).foregroundColor(.secondary)
            Spacer()
            Menu {
                ForEach(AnalysisErrorType.allCases, id: \.rawValue) { t in
                    Button(t.label) {
                        store.setAnalysisCorrectedType(a.id, type: t.rawValue)
                        analysis = store.aiAnalyses.first { $0.id == a.id }
                    }
                }
            } label: {
                GlassTag(text: AnalysisErrorType.label(a.effectiveErrorType), tone: .warn)
            }
        }
        if !a.analysis.reason.isEmpty { analysisField("错在哪里", a.analysis.reason) }
        if !a.analysis.correctExplanation.isEmpty { analysisField("正确思路", a.analysis.correctExplanation) }
        if !a.analysis.memoryTip.isEmpty { analysisField("记忆技巧", a.analysis.memoryTip) }
        if !a.analysis.knowledgePoint.isEmpty {
            HStack(spacing: 8) {
                Text("建议知识点：" + a.analysis.knowledgePoint).font(.caption).lineLimit(1)
                Spacer()
                let linked = store.knowledgePoints(for: questionRef).contains { $0.name == a.analysis.knowledgePoint }
                GlassSmallButton(title: linked ? "已关联" : "确认关联", icon: "link", disabled: linked) {
                    if store.confirmSuggestedKnowledge(ref: questionRef, name: a.analysis.knowledgePoint) != nil {
                        store.toast("已关联知识点：" + a.analysis.knowledgePoint)
                    } else {
                        store.toast("关联失败：知识点名称可能重复或已删除")
                    }
                }
            }
        }
        if !a.analysis.suggestedActions.isEmpty {
            FlowRow(spacing: 6, lineSpacing: 6) {
                ForEach(a.analysis.suggestedActions, id: \.self) { act in
                    Button {
                        runSuggestedAction(act, analysis: a)
                    } label: {
                        Text("✓ " + AIAnalysisService.actionLabel(act)).font(.caption)
                    }
                    .buttonStyle(GlassPressStyle(scale: 0.96))
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Capsule().fill(pal.primary.opacity(0.12)))
                }
            }
        }
        HStack(spacing: 8) {
            GlassSmallButton(title: analysisLoading ? "分析中…" : "重新分析", icon: "arrow.clockwise",
                             disabled: analysisLoading) { runAnalysis(force: true) }
            GlassSmallButton(title: "删除", icon: "trash", destructive: true) {
                analysisTask?.cancel()
                store.deleteAnalysis(a.id)
                analysis = nil
                analysisError = ""
            }
            Spacer()
        }
    }

    private func analysisField(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundColor(.secondary)
            Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func runAnalysis(force: Bool) {
        guard !analysisLoading else { return }
        analysisLoading = true
        analysisError = ""
        analysisTask?.cancel()
        let ref = questionRef
        let ua = vm.item.userAnswer
        analysisTask = Task { @MainActor in
            let res = await store.analyzeWrong(questionRef: ref, userAnswer: ua,
                                               attemptId: "", force: force)
            guard !Task.isCancelled else { return }
            analysisLoading = false
            switch res {
            case .success(let a): analysis = a
            case .failure(let e): analysisError = e
            }
        }
    }

    private func runSuggestedAction(_ act: String, analysis a: WrongAnswerAnalysis) {
        switch act {
        case "review":
            let added = store.addToReview(questionRef)
            store.toast(added ? "已加入间隔复习" : "已在复习队列中")
        case "practice_similar":
            guard !practiceBusy else { return }
            practiceBusy = true
            let target = store.resolveRef(questionRef)
            let tags = vm.item.question.tags
            Task { @MainActor in
                let all = await store.searchItemsAsync()
                // 先按同标签 / 原题筛，数量不足时逐步放宽到同题型，仍不足则取全部候选。
                var items = all.filter { $0.ref == target || $0.question.tags.contains { tags.contains($0) && !$0.isEmpty } }
                if items.count < 2 {
                    items = all.filter { $0.ref == target || $0.question.type == vm.item.question.type }
                }
                if items.count < 2 { items = all }
                practiceBusy = false
                guard let built = PracticeBuilder.build(items: items, kind: "wrong",
                                                        title: "巩固练习 · 相似题", limit: 10) else {
                    store.toast("没有可用的相关题目")
                    return
                }
                practiceRun = built
            }
        case "add_collection":
            showCollectionPicker = true
        case "re_learn":
            if let kp = store.findKnowledgePoint(named: a.analysis.knowledgePoint) {
                learnKp = kp
            } else if let first = store.knowledgePoints(for: questionRef).first {
                learnKp = first
            } else {
                let added = store.addToReview(questionRef)
                store.toast(added ? "未找到对应知识点，已加入间隔复习" : "未找到对应知识点，可在知识点管理中创建")
            }
        default:
            store.toast("可在知识点页查看相关内容")
        }
    }
}
