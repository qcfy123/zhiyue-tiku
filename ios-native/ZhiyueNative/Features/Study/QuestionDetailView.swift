import SwiftUI

/// 题目详情：原始题目内容 + 个人学习记录（收藏 / 难度 / 笔记 / 专题 / 复习 / AI 讲解）。
struct QuestionDetailView: View {
    let ref: String

    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal
    @Environment(\.openWindow) private var openWindow
    @State private var noteText = ""
    @State private var noteLoadedFor = ""
    @State private var showAI = false
    @State private var aiCtx: AIContext?
    @State private var showExplanation = true
    @State private var noteSaveTask: Task<Void, Never>?
    @State private var baseNote = ""
    @State private var confirmClearNote = false
    @State private var knowledgeSearch = ""
    @Environment(\.scenePhase) private var scenePhase

    private var activeRef: String { store.resolveRef(ref) }

    private var parsed: (paperId: String, questionId: String)? { QuestionRef.parse(activeRef) }

    private var paper: Paper? {
        guard let parsed, let i = store.indexOfPaper(parsed.paperId), i < store.papers.count else { return nil }
        return store.papers[i]
    }

    private var question: Question? {
        guard let parsed else { return nil }
        return paper?.questions.first { $0.id == parsed.questionId }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let paper, let q = question {
                    headerCard(paper: paper, q: q)
                    questionCard(q)
                    answerCard(q)
                    studyCard(q)
                    knowledgeCard
                    if let a = latestAnalysis { analysisSummary(a) }
                    reviewCard
                } else {
                    GlassEmptyState(icon: "questionmark.folder",
                                    title: "题目已不存在",
                                    hint: "原试卷可能已被删除；它的个人笔记、收藏与复习历史仍保留在数据里。")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("题目详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 题目不存在时（017）不再显示收藏 / 更多等无效操作。
            if question != nil {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            store.toggleFavorite(activeRef)
                        } label: {
                            Image(systemName: store.isFavorite(activeRef) ? "star.fill" : "star")
                                .foregroundColor(store.isFavorite(activeRef) ? pal.warn : nil)
                        }
                        .accessibilityLabel(store.isFavorite(activeRef) ? "取消收藏" : "收藏")
                        Menu {
                            Button {
                                openWindow(value: WindowSession(route: "qdetail", questionRef: activeRef))
                            } label: {
                                Label("在新窗口打开", systemImage: "rectangle.on.rectangle")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("更多操作")
                    }
                }
            }
        }
        .onAppear { loadNoteIfNeeded() }
        .onChange(of: ref) { _, _ in
            // 先提交旧题目的防抖笔记，再切到新题，并重置解析展开状态（194 / 198）。
            flushNote()
            showExplanation = true
            knowledgeSearch = ""
            loadNoteIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            // 进入后台立即落盘最后一次笔记输入（207）。
            if phase == .background { flushNote() }
        }
        .onDisappear { flushNote() }
        .confirmationDialog("清空这道题的笔记？", isPresented: $confirmClearNote, titleVisibility: .visible) {
            Button("清空笔记", role: .destructive) {
                noteSaveTask?.cancel()
                noteText = ""
                baseNote = ""
                store.setQuestionNote(activeRef, "")
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("笔记清空后无法恢复。")
        }
        .sheet(isPresented: $showAI) {
            if let ctx = aiCtx {
                AITutorView(ctx: ctx, settings: store.settings)
                    .environment(\.flowBG, false)
            }
        }
    }

    private func loadNoteIfNeeded() {
        let target = activeRef
        guard noteLoadedFor != target else { return }
        let saved = store.questionNote(target)
        noteText = saved
        baseNote = saved
        noteLoadedFor = target
    }

    /// 笔记输入防抖：停止输入 400ms 后再落库，避免每敲一个字就触发整库编码写盘。
    private func scheduleNoteSave(_ text: String) {
        noteSaveTask?.cancel()
        let targetRef = activeRef
        noteSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            saveNoteIfChanged(text, targetRef: targetRef)
        }
    }

    /// 稳定合并两窗口笔记：包含关系取更长，否则只拼接一次（避免重复追加，176 / A05）。
    private func mergeNoteText(local: String, remote: String) -> String {
        if local == remote { return local }
        if local.isEmpty { return remote }
        if remote.isEmpty { return local }
        if local.contains(remote) { return local }
        if remote.contains(local) { return remote }
        return local + "\n\n【另一窗口内容】\n" + remote
    }

    private func saveNoteIfChanged(_ text: String, targetRef: String) {
        let current = store.questionNote(targetRef)
        if current != baseNote && current != text {
            // 另一个窗口在编辑期间改过笔记：合并后再保存，不覆盖对方输入。
            let merged = mergeNoteText(local: text, remote: current)
            noteText = merged
            store.setQuestionNote(targetRef, merged)
            baseNote = merged
        } else if text != current {
            store.setQuestionNote(targetRef, text)
            baseNote = text
        }
    }

    /// 离开页面、切题或进入后台时把未落库的笔记立即保存。
    private func flushNote() {
        noteSaveTask?.cancel()
        noteSaveTask = nil
        guard !noteLoadedFor.isEmpty else { return }
        saveNoteIfChanged(noteText, targetRef: noteLoadedFor)
    }

    // MARK: - 头部

    private func headerCard(paper: Paper, q: Question) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(paper.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
            FlowRow(spacing: 6, lineSpacing: 6) {
                GlassTag(text: q.type.short, tone: .primary)
                if !paper.subject.isEmpty { GlassTag(text: paper.subject) }
                GlassTag(text: String(format: "%.0f 分", q.score > 0 ? q.score : 5))
                let d = store.questionDifficulty(activeRef)
                if !d.isEmpty { GlassTag(text: StudyDifficulty.label(d), tone: .warn) }
                if store.isFavorite(activeRef) { GlassTag(text: "已收藏", tone: .ok) }
            }
            if let w = store.wrong.first(where: { QuestionRef.make($0.paperId, $0.question.id) == activeRef }) {
                Text("错 " + String(w.wrongCount) + " 次 · " + (w.mastered ? "已掌握" : "未掌握"))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    // MARK: - 题干

    private func questionCard(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MarkupText(raw: q.question, size: store.settings.fontSize, weight: .medium, imageHint: false)
                .fixedSize(horizontal: false, vertical: true)
            MarkupImages(raw: q.question)
            if !q.options.isEmpty {
                ForEach(Array(q.options.enumerated()), id: \.offset) { pair in
                    let letter = Grader.letters[min(pair.offset, Grader.letters.count - 1)]
                    HStack(alignment: .top, spacing: 8) {
                        Text(String(letter))
                            .font(.caption.weight(.bold))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(pal.fill))
                        MarkupText(raw: pair.element, size: store.settings.fontSize)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !q.tags.isEmpty {
                FlowRow(spacing: 6, lineSpacing: 6) {
                    ForEach(q.tags, id: \.self) { GlassTag(text: "#" + $0) }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    // MARK: - 答案与解析

    private func answerCard(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("答案与解析").font(.subheadline.weight(.semibold))
                Spacer()
                GlassSmallButton(title: showExplanation ? "收起" : "展开",
                                 icon: showExplanation ? "chevron.up" : "chevron.down") {
                    withAnimation(.easeInOut(duration: 0.2)) { showExplanation.toggle() }
                }
            }
            if showExplanation {
                Text("参考答案：" + Grader(store.settings.grading).displayAnswer(q))
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(pal.ok)
                if !q.explanation.isEmpty {
                    MarkupText(raw: q.explanation, size: store.settings.fontSize)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    // MARK: - 我的学习记录

    private func studyCard(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("我的学习记录").font(.subheadline.weight(.semibold))
            Text("个人难度（只表示自己的掌握感受，不影响原题）")
                .font(.caption).foregroundColor(.secondary)
            FlowRow(spacing: 6, lineSpacing: 6) {
                ForEach(["", "easy", "medium", "hard"], id: \.self) { d in
                    GlassChip(text: d.isEmpty ? "未设置" : StudyDifficulty.label(d),
                              on: store.questionDifficulty(activeRef) == d) {
                        store.setQuestionDifficulty(activeRef, d)
                    }
                }
            }
            Text("我的笔记（自动保存，不修改原始解析）")
                .font(.caption).foregroundColor(.secondary)
            TextEditor(text: $noteText)
                .font(.subheadline)
                .frame(minHeight: 88, maxHeight: 160)
                .scrollContentBackground(.hidden)
                .padding(8)
                .glassField(12)
                .onChange(of: noteText) { _, newValue in
                    guard noteLoadedFor == activeRef else { return }
                    scheduleNoteSave(newValue)
                }
            let st = store.userState(activeRef)
            if !st.updatedAt.isEmpty && (!st.note.isEmpty || !st.difficulty.isEmpty || st.isFavorite) {
                Text("最近修改：" + Clock.display(st.updatedAt))
                    .font(.caption2).foregroundColor(.secondary)
            }
            if !noteText.isEmpty {
                GlassSmallButton(title: "清空笔记", icon: "xmark.circle", destructive: true) {
                    confirmClearNote = true
                }
            }
            Divider().opacity(0.4)
            Text("专题夹（可同时加入多个）")
                .font(.caption).foregroundColor(.secondary)
            if store.activeCollections().isEmpty {
                Text("还没有专题，可在「题库 → 专题夹」新建")
                    .font(.caption2).foregroundColor(.secondary)
            } else {
                let containing = Set(store.collectionsContaining(activeRef).map(\.id))
                FlowRow(spacing: 6, lineSpacing: 6) {
                    ForEach(store.activeCollections()) { c in
                        let on = containing.contains(c.id)
                        GlassChip(text: (on ? "✓ " : "") + c.name, on: on) {
                            store.toggleQuestion(activeRef, inCollection: c.id)
                        }
                    }
                }
            }
            Divider().opacity(0.4)
            HStack(spacing: 10) {
                GlassSmallButton(title: "AI 讲解", icon: "sparkles") {
                    aiCtx = AIContext(question: q, userAnswer: "", label: "题目",
                                      answerText: Grader(store.settings.grading).displayAnswer(q),
                                      paperId: parsed?.paperId ?? "")
                    showAI = true
                }
                Spacer()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    // MARK: - 知识点与 AI 分析

    private var latestAnalysis: WrongAnswerAnalysis? {
        let r = activeRef
        return store.aiAnalyses.filter { store.resolveRef($0.questionRef) == r }
            .sorted { $0.updatedAt > $1.updatedAt }.first
    }

    private var knowledgeCard: some View {
        let linked = Set(store.knowledgePoints(for: activeRef).map { $0.id })
        let allPoints = store.activeKnowledgePoints()
        let q = knowledgeSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = q.isEmpty ? allPoints : allPoints.filter {
            $0.name.lowercased().contains(q) || $0.aliases.contains { $0.lowercased().contains(q) }
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("知识点").font(.subheadline.weight(.semibold))
                Spacer()
                GlassSmallButton(title: "用标签建议", icon: "tag") {
                    let n = store.linkTagsAsKnowledge(activeRef)
                    store.toast(n > 0 ? "已按标签新增/关联 " + String(n) + " 个知识点" : "没有可用的新标签建议")
                }
            }
            if allPoints.count > 6 {
                TextField("搜索知识点名称或别名", text: $knowledgeSearch)
                    .font(.caption).glassField(8)
            }
            if all.isEmpty {
                Text(allPoints.isEmpty ? "还没有知识点，可在「知识点管理」新建，或用标签建议自动创建" : "没有匹配的知识点")
                    .font(.caption2).foregroundColor(.secondary)
            } else {
                FlowRow(spacing: 6, lineSpacing: 6) {
                    ForEach(all) { kp in
                        let on = linked.contains(kp.id)
                        GlassChip(text: (on ? "✓ " : "") + kp.name, on: on) {
                            var ids = Array(linked)
                            if on { ids.removeAll { $0 == kp.id } } else { ids.append(kp.id) }
                            store.setKnowledgePoints(activeRef, ids: ids, source: "manual")
                        }
                    }
                }
            }
            NavigationLink {
                KnowledgeListView()
            } label: {
                Label("管理全部知识点", systemImage: "books.vertical").font(.caption)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).glassCard(14)
    }

    private func analysisSummary(_ a: WrongAnswerAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AI 错题分析").font(.subheadline.weight(.semibold))
                Spacer()
                GlassTag(text: AnalysisErrorType.label(a.effectiveErrorType), tone: .warn)
            }
            if store.questionChanged(analysis: a) {
                Text("题目已修改，分析基于旧快照").font(.caption2).foregroundColor(.orange)
            }
            if !a.analysis.reason.isEmpty {
                Text(a.analysis.reason).font(.caption).foregroundColor(.secondary).lineLimit(4)
            }
            if !a.analysis.memoryTip.isEmpty {
                Text("记忆技巧：" + a.analysis.memoryTip).font(.caption2).foregroundColor(.secondary).lineLimit(3)
            }
            Text("在错题详情可查看完整分析、修改错误类型或重新分析").font(.caption2).foregroundColor(.secondary)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).glassCard(14)
    }

    // MARK: - 复习

    private func lastReviewSummary(_ rs: ReviewState) -> String {
        let label = ReviewRating(rawValue: rs.lastRating)?.label ?? rs.lastRating
        let days = String(format: "%.0f", rs.intervalDays)
        return "上次评价：" + label + " · 当前间隔 " + days + " 天"
    }

    private func nextReviewSummary(_ rs: ReviewState) -> String {
        let base = "下次复习：" + Clock.display(rs.nextReviewAt)
        return ReviewScheduler.isDue(rs) ? base + "（已到期）" : base
    }

    private var reviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("间隔复习").font(.subheadline.weight(.semibold))
            if let rs = store.study.reviewStates[activeRef] {
                if rs.isNew {
                    Text("已加入复习队列，尚未评价；到期后会出现在今日复习。")
                        .font(.caption).foregroundColor(.secondary)
                } else {
                    Text(lastReviewSummary(rs))
                        .font(.caption).foregroundColor(.secondary)
                    Text(nextReviewSummary(rs))
                        .font(.caption).foregroundColor(ReviewScheduler.isDue(rs) ? pal.warn : .secondary)
                }
                HStack(spacing: 10) {
                    Spacer()
                    GlassSmallButton(title: "移出复习", icon: "minus.circle", destructive: true) {
                        store.removeFromReview(activeRef)
                    }
                }
            } else {
                Text("任何题目都可以加入复习，不要求先做错；删除错题不会影响复习状态。")
                    .font(.caption).foregroundColor(.secondary)
                GlassSmallButton(title: "加入复习", icon: "plus.circle") {
                    let added = store.addToReview(activeRef)
                    store.toast(added ? "已加入复习队列" : "已在复习队列中")
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }
}
