import SwiftUI

// MARK: - 复习首页（底部标签「复习」）

struct ReviewHomeView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ReviewHomePage(store: store)
    }
}

private struct ReviewHomePage: View {
    @State private var vm: ReviewViewModel
    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal
    @State private var showHistory = false
    @State private var showPlan = false

    @MainActor
    init(store: AppStore) {
        _vm = State(initialValue: ReviewViewModel(store: store))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    dueCard
                    planCard
                    entriesGrid
                    if !vm.upcomingCards.isEmpty { upcomingSection }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, TabBarMetrics.scrollClearance)
            }
            .pageBG()
            .navigationTitle("复习")
            .navigationDestination(item: $vm.run) { run in
                ReviewSessionView(refs: run.refs, title: run.title)
            }
            .navigationDestination(isPresented: $showHistory) { ReviewHistoryView() }
            .navigationDestination(isPresented: $showPlan) { DailyPlanView() }
        }
    }

    private var dueCard: some View {
        let snap = vm.snapshot
        return GlassHero {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("今日复习").font(.headline).foregroundColor(.white)
                    Spacer()
                    if vm.overdueCount > 0 {
                        Text("逾期 " + String(vm.overdueCount) + " 题")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.22)))
                    }
                }
                HStack(spacing: 0) {
                    GlassHeroStat(value: String(vm.dueCount), label: "待复习")
                    GlassHeroStat(value: String(snap.record.reviewedCount), label: "今日已复习")
                    GlassHeroStat(value: String(snap.streakDays), label: "连续天数")
                }
                if vm.dueCount == 0 {
                    Text(vm.hasAnyReview ? "今天的到期复习已完成，可以提前看看已排期的题。" : "还没有复习计划：答错的题可练，任一题目也能加入复习。")
                        .font(.caption).foregroundColor(.white.opacity(0.85))
                } else {
                    GlassProgressBar(value: Double(snap.record.reviewedCount),
                                     total: Double(max(1, snap.record.reviewedCount + vm.dueCount)))
                        .padding(.top, 2)
                }
                HStack(spacing: 10) {
                    GlassSmallButton(title: "开始今日复习", icon: "play.fill", prominent: true) { vm.startDue() }
                        .disabled(vm.dueCount == 0)
                    GlassSmallButton(title: "复习历史", icon: "clock.arrow.circlepath") { showHistory = true }
                }
            }
        }
    }

    private var planCard: some View {
        let snap = vm.snapshot
        let doneText = String(snap.completedCount) + " / " + String(max(snap.target, snap.totalTasks))
        return Button { showPlan = true } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("每日学习计划", systemImage: "target").font(.subheadline.weight(.semibold))
                    Spacer()
                    if let days = snap.examDaysLeft {
                        Text(days >= 0 ? "距考试 " + String(days) + " 天" : "考试日期已过")
                            .font(.caption).foregroundColor(pal.primary)
                    }
                    Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
                }
                FlowRow(spacing: 6, lineSpacing: 6) {
                    GlassTag(text: "目标 " + String(snap.target) + " 题")
                    GlassTag(text: "待复习 " + String(snap.dueRefs.count), tone: .warn)
                    GlassTag(text: "新题 " + String(snap.newRefs.count), tone: .primary)
                    if !snap.isStudyDay { GlassTag(text: "今日休息日") }
                }
                Text("今日已完成 " + doneText + " 题")
                    .font(.caption2).foregroundColor(.secondary)
                GlassProgressBar(value: Double(snap.completedCount), total: Double(max(1, snap.target)))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(14)
        }
        .buttonStyle(GlassPressStyle(scale: 0.985))
    }

    private var entriesGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            NavigationLink { WrongBookView() } label: {
                entryCard(icon: "exclamationmark.bubble", title: "错题集", subtitle: String(store.wrong.count) + " 条")
            }
            .buttonStyle(GlassPressStyle(scale: 0.98))
            NavigationLink { PracticeBuilderView() } label: {
                entryCard(icon: "slider.horizontal.3", title: "专项练习", subtitle: "按条件组卷")
            }
            .buttonStyle(GlassPressStyle(scale: 0.98))
            NavigationLink { SearchView(favoriteOnly: true, title: "收藏练习") } label: {
                entryCard(icon: "star", title: "收藏练习", subtitle: "永久收藏的题")
            }
            .buttonStyle(GlassPressStyle(scale: 0.98))
            NavigationLink { CollectionsView() } label: {
                entryCard(icon: "folder", title: "专题夹", subtitle: String(store.activeCollections().count) + " 个专题")
            }
            .buttonStyle(GlassPressStyle(scale: 0.98))
        }
    }

    private func entryCard(icon: String, title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(pal.primary)
            Text(title).font(.subheadline.weight(.semibold))
            Text(subtitle).font(.caption2).foregroundColor(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    private var upcomingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("已排期复习").font(.footnote.weight(.semibold)).foregroundColor(.secondary).padding(.leading, 4)
            ForEach(vm.upcomingCards.prefix(8)) { card in
                NavigationLink { QuestionDetailView(ref: card.ref) } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Markup.plain(card.question.question, imageHint: false))
                                .font(.subheadline.weight(.medium))
                                .lineLimit(2)
                            Text(card.paperTitle + " · " + (ReviewScheduler.isDue(card.state) ? "已到期" : "下次 " + Clock.display(card.state.nextReviewAt)))
                                .font(.caption2).foregroundColor(.secondary)
                        }
                        Spacer(minLength: 0)
                        GlassTag(text: "间隔 " + String(format: "%.0f", card.state.intervalDays) + " 天")
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(14)
                }
                .buttonStyle(GlassPressStyle(scale: 0.985))
            }
        }
    }
}

// MARK: - 复习会话

struct ReviewSessionView: View {
    let refs: [String]
    let title: String

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pal) private var pal
    @State private var queue: [ReviewCardItem] = []
    @State private var resolved = false
    @State private var index = 0
    @State private var revealed = false
    @State private var selected = Set<String>()
    @State private var doneCount = 0
    @State private var skippedCount = 0
    @State private var rated = false
    @State private var finished = false

    private var current: ReviewCardItem? { index < queue.count ? queue[index] : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if finished || current == nil {
                    completionCard
                } else if let card = current {
                    progressHeader(card)
                    questionCard(card)
                    if revealed {
                        answerCard(card)
                        ratingCard(card)
                    } else {
                        revealButton(card)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { resolveQueue() }
    }

    private func resolveQueue() {
        guard !resolved else { return }
        resolved = true
        var map: [String: (Paper, Question)] = [:]
        for p in store.papers {
            for q in p.questions { map[QuestionRef.make(p.id, q.id)] = (p, q) }
        }
        queue = refs.compactMap { ref in
            guard let pair = map[ref] else { return nil }
            let st = store.study.reviewStates[ref] ?? ReviewScheduler.freshState(questionRef: ref)
            return ReviewCardItem(ref: ref, paperId: pair.0.id, paperTitle: pair.0.title,
                                  question: pair.1, state: st, overdue: ReviewScheduler.isOverdue(st))
        }
        if queue.isEmpty { finished = true }
    }

    private var completionTitle: String {
        doneCount > 0 || skippedCount > 0 ? "本次复习完成" : "没有可复习的题目"
    }

    private var completionDetail: String {
        if doneCount > 0 || skippedCount > 0 {
            var s = "共评价 " + String(doneCount) + " 道题"
            if skippedCount > 0 { s += "，跳过 " + String(skippedCount) + " 道题" }
            s += "，新的复习时间已按评价排好。"
            return s
        }
        return "到期题目可能在另一台设备上已复习，或原试卷已删除。"
    }

    private var completionCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 42))
                .foregroundColor(pal.ok)
            Text(completionTitle).font(.headline)
            Text(completionDetail)
                .font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
            Button("完成") { dismiss() }
                .buttonStyle(GlassCTAStyle(prominent: true))
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glassCard(16)
    }

    private func progressHeader(_ card: ReviewCardItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("第 " + String(index + 1) + " / " + String(queue.count) + " 题")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if card.overdue { GlassTag(text: "已逾期", tone: .warn) }
                GlassSmallButton(title: "跳过", icon: "forward") { skip() }
            }
            GlassProgressBar(value: Double(index), total: Double(max(1, queue.count)))
            Text(card.paperTitle).font(.caption).foregroundColor(.secondary).lineLimit(1)
        }
    }

    private func questionCard(_ card: ReviewCardItem) -> some View {
        let q = card.question
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                GlassTag(text: q.type.short, tone: .primary)
                Text("先主动回忆，再点下方按钮查看答案；选项可点选自测。")
                    .font(.caption2).foregroundColor(.secondary)
            }
            MarkupText(raw: q.question, size: store.settings.fontSize, weight: .medium, imageHint: false)
                .fixedSize(horizontal: false, vertical: true)
            MarkupImages(raw: q.question)
            optionsView(q)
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

    @ViewBuilder
    private func optionsView(_ q: Question) -> some View {
        switch q.type {
        case .single, .multi:
            VStack(spacing: 8) {
                ForEach(Array(q.options.enumerated()), id: \.offset) { pair in
                    let letter = String(Grader.letters[min(pair.offset, Grader.letters.count - 1)])
                    GlassOptionRow(letter: letter, text: pair.element, chosen: selected.contains(letter),
                                   fontSize: store.settings.fontSize) {
                        choose(letter, multi: q.type == .multi)
                    }
                    .disabled(revealed)
                }
            }
        case .judge:
            VStack(spacing: 8) {
                GlassOptionRow(letter: "A", text: "正确", chosen: selected.contains("A"),
                               fontSize: store.settings.fontSize) { choose("A", multi: false) }
                    .disabled(revealed)
                GlassOptionRow(letter: "B", text: "错误", chosen: selected.contains("B"),
                               fontSize: store.settings.fontSize) { choose("B", multi: false) }
                    .disabled(revealed)
            }
        default:
            Text("填空题 / 简答题：先在草稿或心里作答，再查看参考答案。")
                .font(.caption).foregroundColor(.secondary)
        }
    }

    private func choose(_ letter: String, multi: Bool) {
        // 答案揭晓后锁定选项，避免事后改答案污染复习记录（048 / A22）。
        guard !revealed, !rated else { return }
        if multi {
            if selected.contains(letter) { selected.remove(letter) } else { selected.insert(letter) }
        } else {
            selected = [letter]
        }
    }

    private func revealButton(_ card: ReviewCardItem) -> some View {
        GlassSmallButton(title: "显示答案与解析", icon: "eye", prominent: true) {
            withAnimation(.easeInOut(duration: 0.2)) { revealed = true }
        }
        .frame(maxWidth: .infinity)
    }

    private func answerCard(_ card: ReviewCardItem) -> some View {
        let q = card.question
        return VStack(alignment: .leading, spacing: 10) {
            Text("参考答案").font(.subheadline.weight(.semibold))
            Text(Grader(store.settings.grading).displayAnswer(q))
                .font(.subheadline.weight(.semibold))
                .foregroundColor(pal.ok)
            if !q.explanation.isEmpty {
                Text("解析").font(.caption.weight(.semibold)).foregroundColor(.secondary)
                MarkupText(raw: q.explanation, size: store.settings.fontSize)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    private func ratingCard(_ card: ReviewCardItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("这次记得怎么样？").font(.subheadline.weight(.semibold))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(ReviewRating.allCases, id: \.self) { r in
                    Button { rate(card, r) } label: {
                        VStack(spacing: 3) {
                            Text(r.label).font(.subheadline.weight(.semibold))
                            Text(ratingHint(r)).font(.caption2).foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundColor(.primary)
                        .glassEffect(.regular.tint(ratingColor(r).opacity(0.18)),
                                     in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(GlassPressStyle(scale: 0.97))
                    .disabled(rated)
                }
            }
            Text("评价只影响这道题的下次复习时间，不会修改原题或错题集。")
                .font(.caption2).foregroundColor(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    private func ratingColor(_ r: ReviewRating) -> Color {
        switch r {
        case .again: return pal.bad
        case .hard: return pal.warn
        case .good: return pal.primary
        case .easy: return pal.ok
        }
    }

    private func ratingHint(_ r: ReviewRating) -> String {
        switch r {
        case .again: return "完全不会，10 分钟后再来"
        case .hard: return "很困难，间隔小幅增长"
        case .good: return "基本记得，正常延长"
        case .easy: return "非常熟悉，大幅延长"
        }
    }

    private func rate(_ card: ReviewCardItem, _ r: ReviewRating) {
        guard !rated else { return }
        rated = true
        let q = card.question
        var correct: Bool? = nil
        if !selected.isEmpty, q.type == .single || q.type == .multi || q.type == .judge {
            let ua = selected.sorted().joined()
            correct = Grader(store.settings.grading).grade(q, ua).correct
        }
        store.reviewQuestion(card.ref, rating: r, answerCorrect: correct)
        doneCount += 1
        advance()
    }

    private func skip() {
        skippedCount += 1
        advance()
    }

    private func advance() {
        if index + 1 < queue.count {
            index += 1
            revealed = false
            rated = false
            selected = []
        } else {
            finished = true
        }
    }
}

// MARK: - 复习历史

struct ReviewHistoryView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ReviewHistoryPage(store: store)
    }
}

private struct ReviewHistoryPage: View {
    @State private var vm: ReviewViewModel
    @Environment(\.pal) private var pal

    @MainActor
    init(store: AppStore) {
        _vm = State(initialValue: ReviewViewModel(store: store))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        GlassChip(text: "全部", on: vm.historyFilterRating.isEmpty) { vm.historyFilterRating = "" }
                        ForEach(ReviewRating.allCases, id: \.self) { r in
                            GlassChip(text: r.label, on: vm.historyFilterRating == r.rawValue) {
                                vm.historyFilterRating = r.rawValue
                            }
                        }
                    }
                }
                if vm.historyEvents.isEmpty {
                    GlassEmptyState(icon: "clock.arrow.circlepath",
                                    title: "还没有复习记录",
                                    hint: "在「复习」里完成一次评价后，这里会留下每次的间隔变化")
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(vm.historyEvents) { e in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 8) {
                                    Text(vm.questionLabel(for: e.questionRef))
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(2)
                                    Spacer(minLength: 0)
                                    GlassTag(text: ReviewRating(rawValue: e.rating)?.label ?? e.rating,
                                             tone: e.rating == "again" ? .bad : (e.rating == "hard" ? .warn : (e.rating == "easy" ? .ok : .primary)))
                                }
                                Text(vm.paperTitle(for: e.questionRef) + " · " + Clock.display(e.reviewedAt))
                                    .font(.caption2).foregroundColor(.secondary)
                                Text("间隔 " + String(format: "%.0f", e.prevIntervalDays) + " 天 → "
                                     + String(format: "%.0f", e.newIntervalDays) + " 天 · 阶段 "
                                     + String(e.prevStage) + " → " + String(e.newStage))
                                    .font(.caption2).foregroundColor(.secondary)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassCard(14)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("复习历史")
        .navigationBarTitleDisplayMode(.inline)
    }
}
