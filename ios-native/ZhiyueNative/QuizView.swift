import SwiftUI
import UIKit
import Combine

struct QuizView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss

    let paper: Paper
    let mode: String

    @State private var session: [Question] = []
    @State private var answers: [String: String] = [:]
    @State private var index = 0
    @State private var flagged = Set<String>()
    @State private var revealed = Set<String>()
    @State private var elapsed = 0
    @State private var total = 0
    @State private var startAt = Date()
    @State private var showNav = false
    @State private var showSubmitAlert = false
    @State private var result: ExamRecord?
    /// 交卷进行中（AI 复核可能耗时很久），期间禁止重复交卷。
    @State private var submitting = false
    /// 交卷时手动跳过剩余的 AI 复核（只在 submitting 期间可点）。
    @State private var skipAI = false
    @State private var aiCtx: AIContext?
    @State private var aiBusy = Set<String>()
    @State private var aiOverrides: [String: GradeResult] = [:]
    @State private var genBusy = false
    /// ① 进入时发现有保存进度 → 弹窗问继续作答还是重新开始。
    @State private var showResumeAlert = false
    @State private var resumeAttempt: Attempt?
    /// ⑧ iPad 手写区：草稿 / 答题两块独立画布。
    @StateObject private var hand = HandwritingModel()

    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var isPractice: Bool { mode == "practice" }
    private var cfgNav: Bool { isPractice ? store.settings.practice.showNav : store.settings.exam.showNav }
    private var remaining: Int { max(0, total - elapsed) }

    var body: some View {
        Group {
            if let rec = result {
                ResultView(record: rec, onDone: { dismiss() }, onRetry: { restart() })
            } else {
                quizBody
                    .sheet(item: $aiCtx) { ctx in
                        AITutorView(ctx: ctx, settings: store.settings)
                            .environment(\.flowBG, false)
                    }
            }
        }
        .onAppear {
            // 练习/考试页要整屏：把根视图的标签栏收起来，底部只留自己的「上一题/下一题」
            store.tabBarHidden = true
            prepare()
        }
        .onReceive(tick) { _ in onTick() }
        .sheet(isPresented: $showNav) { navSheet }
        .alert("确认交卷？", isPresented: $showSubmitAlert) {
            Button("交卷") { doSubmit() }
            Button("继续作答", role: .cancel) {}
        } message: {
            Text("还有 " + String(unansweredCount) + " 题未作答。")
        }
        .alert("发现未完成的作答", isPresented: $showResumeAlert) {
            Button("继续作答") {
                if let a = resumeAttempt { restoreAttempt(a) }
                resumeAttempt = nil
            }
            Button("重新开始", role: .destructive) {
                store.deleteAttempt(Store.attemptId(paper.id, mode))
                resumeAttempt = nil
                prepareFresh()
            }
            Button("返回", role: .cancel) {
                resumeAttempt = nil
                dismiss()
            }
        } message: {
            Text("这套卷子上次保存过作答进度：可以继续作答，或清除进度重新开始。")
        }
        .onDisappear {
            store.tabBarHidden = false
            if result == nil && !submitting && !session.isEmpty { saveProgress(quiet: true) }
        }
    }

    // MARK: 主体

    private var quizBody: some View {
        VStack(spacing: 0) {
            header
            if !session.isEmpty {
                GlassProgressBar(value: Double(min(index + 1, session.count)), total: Double(session.count))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            ScrollView {
                VStack(spacing: 12) {
                    if index < session.count {
                        questionCard(session[index])
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
            footer
        }
        .pageBG()
        .navigationTitle(isPractice ? "练习模式" : "考试模式")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Label(isPractice ? "即时判分" : "限时 " + String(max(1, total / 60)) + " 分钟",
                  systemImage: isPractice ? "bolt" : "timer")
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            Text(isPractice ? Clock.mmss(elapsed) : Clock.mmss(remaining))
                .font(.system(.footnote, design: .monospaced))
                .foregroundColor(!isPractice && remaining <= 60 ? .red : .primary)
            if cfgNav {
                Button { showNav = true } label: {
                    Image(systemName: "square.grid.3x3")
                }
                .font(.footnote)
            }
            Button {
                saveProgress()
            } label: {
                Label("保存", systemImage: "square.and.arrow.down")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            if submitting {
                Button("跳过 AI") { skipAI = true }
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(skipAI)
            }
            Button(submitting ? "交卷中…" : (isPractice ? "完成" : "交卷")) { requestSubmit() }
                .font(.footnote.bold())
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(submitting)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassBar(16)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                if index > 0 { index -= 1 }
            } label: {
                Label("上一题", systemImage: "chevron.left")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(GlassCTAStyle(prominent: false))
            .disabled(index == 0)

            Button {
                if index + 1 < session.count { index += 1 }
            } label: {
                Label("下一题", systemImage: "chevron.right")
                    .labelStyle(.titleAndIcon)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(GlassCTAStyle(prominent: true))
            .disabled(index + 1 >= session.count)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassBar(18)
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    // MARK: 题卡

    private func questionCard(_ q: Question) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("第 " + String(index + 1) + " 题")
                    .font(.subheadline.bold())
                    .foregroundColor(store.pal.primary)
                Chip(text: q.type.short)
                Chip(text: String(format: "%.0f 分", q.score > 0 ? q.score : 5))
                Spacer(minLength: 4)
                Button {
                    if flagged.contains(q.id) { flagged.remove(q.id) } else { flagged.insert(q.id) }
                } label: {
                    Label(flagged.contains(q.id) ? "已标记" : "标记",
                          systemImage: flagged.contains(q.id) ? "flag.fill" : "flag")
                        .font(.caption)
                }
                .foregroundColor(flagged.contains(q.id) ? .orange : .secondary)
            }

            MarkupText(raw: q.question, size: store.settings.fontSize, weight: .medium, imageHint: false)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            MarkupImages(raw: q.question)

            switch q.type {
            case .single, .multi:
                VStack(spacing: 8) {
                    ForEach(Array(q.options.enumerated()), id: \.offset) { pair in
                        let letter = Grader.letters[min(pair.offset, Grader.letters.count - 1)]
                        optionRow(q, letter: letter, text: pair.element,
                                  chosen: chosenLetters(q).contains(letter))
                    }
                }

            case .judge:
                VStack(spacing: 8) {
                    optionRow(q, letter: "A", text: "正确", chosen: (answers[q.id] ?? "") == "true")
                    optionRow(q, letter: "B", text: "错误", chosen: (answers[q.id] ?? "") == "false")
                }
            case .fill:
                VStack(spacing: 8) {
                    ForEach(0..<blankCount(q), id: \.self) { i in
                        HStack(spacing: 8) {
                            Text("第 " + String(i + 1) + " 空")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .frame(width: 52, alignment: .leading)
                            TextField("填空", text: blankBinding(q, i))
                                .glassField(10)
                                .disabled(revealed.contains(q.id))
                        }
                    }
                }
            case .shortAnswer:
                TextEditor(text: binding(q))
                    .frame(minHeight: 120)
                    .scrollContentBackground(.hidden)
                    .glassField(10)
                    .disabled(revealed.contains(q.id))
            case .programming:
                CodeAnswerView(code: binding(q), locked: revealed.contains(q.id),
                               stdinText: q.options.first ?? "")
            }

            if isPractice && !revealed.contains(q.id) && needsConfirm(q) {
                confirmButton(q)
            }

            if revealed.contains(q.id) {
                if aiBusy.contains(q.id) {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("🤖 AI 正在复核本题…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                feedbackCard(q)
            }

            if isPad {
                handwritingSection
            }
        }
        .padding(16)
        .glassCard(14)
    }

    private func needsConfirm(_ q: Question) -> Bool {
        if q.type == .multi || q.type == .fill || q.type == .shortAnswer || q.type == .programming { return true }
        return !store.settings.practice.instantFeedback
    }

    private func confirmButton(_ q: Question) -> some View {
        Button {
            revealed.insert(q.id)
            runAIReview(q)
        } label: {
            Label("确认本题并看解析", systemImage: "checkmark.circle")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(GlassCTAStyle(prominent: false))
        .disabled(aiBusy.contains(q.id))
    }

    /// 练习态「确认本题」后：先亮本地判分，再让 AI 复核这一题，结论覆盖到判分卡并随交卷落库。
    private func runAIReview(_ q: Question) {
        let ua = answers[q.id] ?? ""
        let local = Grader(store.settings.grading).grade(q, ua)
        guard AIGrade.eligible(q, local, settings: store.settings) else { return }
        aiBusy.insert(q.id)
        Task { @MainActor in
            // 错题统一在交卷时按 overrides 收集，练习中不重复计数。
            let out = await AIGrade.reviewVerbose(q, userAnswer: ua, local: local, settings: store.settings)
            if let r = out.result {
                aiOverrides[q.id] = r
            } else if let e = out.error {
                store.toast(e)   // ⑤ 失败原因透出，不再静默
            }
            aiBusy.remove(q.id)
        }
    }

    /// 本地判分；本题已由 AI 复核过就用 AI 的结果。
    private func effectResult(_ q: Question) -> GradeResult {
        if let r = aiOverrides[q.id] { return r }
        return Grader(store.settings.grading).grade(q, answers[q.id] ?? "")
    }

    /// ⑤ 填空/大题没开 AI 复核时给一句引导，不再静默失效。
    private func aiHint(_ q: Question) -> String? {
        if q.type == .fill && !store.settings.grading.aiFill {
            return "填空 AI 复核未开启：设置 → 判分 打开后，语义对但写法不同的答案也能救回。"
        }
        if q.type == .shortAnswer && !store.settings.grading.aiShort {
            return "大题 AI 复核未开启：设置 → 判分 打开后按要点给分。"
        }
        return nil
    }

    /// ② AI 出同类题：生成一道同考点同题型的新题，追加进「AI 同类题」试卷。
    private func genSimilar(_ q: Question) {
        guard !genBusy else { return }
        genBusy = true
        Task { @MainActor in
            defer { genBusy = false }
            do {
                let nq = try await AIGen.generate(q, settings: store.settings)
                store.addSimilarQuestions([nq], subject: paper.subject)
                store.toast("已生成同类题，追加到试卷「AI 同类题」")
            } catch {
                store.toast("生成同类题失败：" + error.localizedDescription)
            }
        }
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// ⑧ iPad 手写区：草稿 / 答题双页切换，笔迹互不清除，可平移缩放。
    private var handwritingSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Picker("手写页", selection: $hand.page) {
                    ForEach(HandwritingModel.Page.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 170)
                Text("双指拖动平移 · 捏合缩放")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Spacer()
                Button {
                    hand.clearCurrent()
                } label: {
                    Label("清空本页", systemImage: "trash")
                        .font(.caption)
                }
                .foregroundColor(.secondary)
            }
            // ④ 工具行：钢笔 / 橡皮切换 + 粗细滑杆。
            HStack(spacing: 10) {
                hwToolButton(.pen, icon: "pencil", label: "钢笔")
                hwToolButton(.eraser, icon: "eraser", label: "橡皮")
                Slider(value: hwWidthBinding, in: 2...40, step: 1)
                    .frame(maxWidth: 200)
                Text(String(format: "%.0f", hwWidthBinding.wrappedValue))
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(width: 26, alignment: .leading)
                Spacer()
            }
            HandwritingCanvas(model: hand, page: hand.page)
                .frame(minHeight: 320)
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(store.pal.line, lineWidth: 1)
                )
        }
    }

    /// ④ 笔 / 橡皮切换按钮：选中高亮主题色。
    private func hwToolButton(_ t: HandwritingModel.Tool, icon: String, label: String) -> some View {
        GlassChip(text: label, on: hand.tool == t) { hand.tool = t }
    }

    /// ④ 粗细滑杆作用于当前工具：橡皮宽度或笔尖宽度。
    private var hwWidthBinding: Binding<Double> {
        Binding(get: { hand.tool == .eraser ? hand.eraserWidth : hand.penWidth },
                set: { if hand.tool == .eraser { hand.eraserWidth = $0 } else { hand.penWidth = $0 } })
    }

    /// 看解析后这个选项的批改态：0 中性 / 1 是正确答案 / 2 选错了。
    private func optionState(_ q: Question, letter: Character, chosen: Bool) -> Int {
        guard revealed.contains(q.id) else { return 0 }
        let ans = q.answer.uppercased()
        let isRight: Bool
        if q.type == .judge {
            isRight = ans == (letter == "A" ? "TRUE" : "FALSE")
        } else {
            isRight = ans.contains(letter)
        }
        if isRight { return 1 }
        return chosen ? 2 : 0
    }

    private func optionRow(_ q: Question, letter: Character, text: String, chosen: Bool) -> some View {
        let st = optionState(q, letter: letter, chosen: chosen)
        let marked = chosen || st != 0
        let accent: Color = st == 1 ? store.pal.ok : (st == 2 ? store.pal.bad : store.pal.primary)
        let badgeColors: [Color] = st == 1 ? [store.pal.ok, store.pal.ok]
            : (st == 2 ? [store.pal.bad, store.pal.bad] : [store.pal.gradStart, store.pal.gradEnd])
        let fillColor: Color = chosen ? store.pal.primary.opacity(0.12)
            : (st == 1 ? store.pal.ok.opacity(0.10)
               : (st == 2 ? store.pal.bad.opacity(0.10) : store.pal.surface2))
        return Button {
            choose(q, letter)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(String(letter))
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(marked
                                              ? AnyShapeStyle(LinearGradient(colors: badgeColors,
                                                                             startPoint: .top, endPoint: .bottom))
                                              : AnyShapeStyle(store.pal.fill)))
                    .shadow(color: marked ? accent.opacity(0.45) : Color.clear, radius: 5, y: 2)
                    .foregroundColor(marked ? .white : .primary)
                MarkupText(raw: text, size: store.settings.fontSize)
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(fillColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(marked ? accent : Color(.separator), lineWidth: marked ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(revealed.contains(q.id) || result != nil)
    }

    private func feedbackCard(_ q: Question) -> some View {
        let r = effectResult(q)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: r.needManual ? "person.crop.circle.badge.questionmark"
                                              : (r.correct == true ? "checkmark.circle.fill" : "xmark.circle.fill"))
                    .foregroundColor(r.needManual ? .orange : (r.correct == true ? .green : .red))
                Text(r.needManual ? "待人工批阅"
                                  : (r.correct == true ? "回答正确" : (r.partial ? "部分得分" : "回答错误")))
                    .font(.subheadline.bold())
                Spacer()
                if !r.needManual {
                    Text(String(format: "%.1f / %.1f 分", r.got, r.full))
                        .font(.footnote.bold())
                        .foregroundColor(.secondary)
                }
            }
            if !r.note.isEmpty {
                Text(r.note).font(.footnote).foregroundColor(.secondary)
            }
            HStack(alignment: .top, spacing: 6) {
                Text("正确答案").font(.caption).foregroundColor(.secondary)
                MarkupText(raw: r.answerDisplay).font(.footnote.weight(.semibold))
            }
            HStack(alignment: .top, spacing: 6) {
                Text("你的作答").font(.caption).foregroundColor(.secondary)
                MarkupText(raw: r.userDisplay).font(.footnote)
            }
            if store.settings.practice.showExplanation && !q.explanation.isEmpty {
                Divider()
                Text("解析").font(.caption).foregroundColor(.secondary)
                MarkupText(raw: q.explanation)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !r.matched.isEmpty {
                Text("命中关键词：" + r.matched.joined(separator: "、"))
                    .font(.caption2)
                    .foregroundColor(.green)
            }
            if let hint = aiHint(q) {
                Label(hint, systemImage: "lightbulb")
                    .font(.caption2)
                    .foregroundColor(store.pal.warn)
            }
            HStack(spacing: 8) {
                Button {
                    aiCtx = AIContext(question: q,
                                      userAnswer: answers[q.id] ?? "",
                                      label: "第 " + String(index + 1) + " 题",
                                      answerText: r.answerDisplay)
                } label: {
                    Label(store.settings.ai.model.isEmpty ? "AI 讲解（先在设置里配置）" : "AI 讲解",
                          systemImage: "sparkles")
                        .font(.footnote)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    genSimilar(q)
                } label: {
                    Label(genBusy ? "生成中…" : "AI 同类题", systemImage: "wand.and.stars")
                        .font(.footnote)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(genBusy)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(store.pal.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(store.pal.line, lineWidth: 1)
        }
    }

    // MARK: 题号抽屉

    private var navSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                    ForEach(Array(session.enumerated()), id: \.element.id) { pair in
                        Button {
                            index = pair.offset
                            showNav = false
                        } label: {
                            Text(String(pair.offset + 1))
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 48, height: 40)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(cellColor(pair.element, current: pair.offset == index))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(pair.offset == index ? Color.white.opacity(0.5) : Color.clear,
                                                      lineWidth: 1)
                                )
                                .foregroundColor(cellText(pair.element, current: pair.offset == index))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .navigationTitle("题号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { showNav = false }
                }
            }
            .environment(\.flowBG, false)
        }
    }

    private func cellColor(_ q: Question, current: Bool) -> Color {
        if current { return store.pal.primary }
        if flagged.contains(q.id) { return .orange.opacity(0.25) }
        if answered(q) { return store.pal.primary.opacity(0.16) }
        return store.pal.fill
    }

    private func cellText(_ q: Question, current: Bool) -> Color {
        current ? .white : .primary
    }

    // MARK: 状态与动作

    private var unansweredCount: Int {
        session.filter { !answered($0) }.count
    }

    private func answered(_ q: Question) -> Bool {
        let v = answers[q.id] ?? ""
        if q.type == .fill {
            return v.components(separatedBy: "||").contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }
        return !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func chosenLetters(_ q: Question) -> Set<Character> {
        Set((answers[q.id] ?? "").filter { $0.isLetter })
    }

    private func binding(_ q: Question) -> Binding<String> {
        Binding(get: { answers[q.id] ?? "" }, set: { answers[q.id] = $0 })
    }

    private func blankCount(_ q: Question) -> Int {
        max(1, q.answer.components(separatedBy: "||").count)
    }

    private func blankBinding(_ q: Question, _ i: Int) -> Binding<String> {
        Binding(
            get: {
                let parts = (answers[q.id] ?? "").components(separatedBy: "||")
                return i < parts.count ? parts[i] : ""
            },
            set: { v in
                var parts = (answers[q.id] ?? "").components(separatedBy: "||")
                while parts.count <= i { parts.append("") }
                parts[i] = v
                answers[q.id] = parts.joined(separator: "||")
            }
        )
    }

    private func choose(_ q: Question, _ letter: Character) {
        guard !revealed.contains(q.id) else { return }
        switch q.type {
        case .single:
            answers[q.id] = String(letter)
            if isPractice && store.settings.practice.instantFeedback { revealed.insert(q.id) }
        case .multi:
            var cur = chosenLetters(q)
            if cur.contains(letter) { cur.remove(letter) } else { cur.insert(letter) }
            answers[q.id] = String(cur.sorted())
        case .judge:
            answers[q.id] = (letter == "A") ? "true" : "false"
            if isPractice && store.settings.practice.instantFeedback { revealed.insert(q.id) }
        default:
            break
        }
    }

    private func onTick() {
        guard result == nil, !submitting else { return }
        elapsed += 1
        if !isPractice && remaining == 0 && store.settings.exam.autoSubmitOnTimeout {
            doSubmit()
        }
    }

    private func prepare() {
        guard session.isEmpty else { return }
        // ① 有保存过的进度先弹窗询问，不再默默恢复。
        if let a = store.attempt(paper.id, mode), attemptIsValid(a) {
            resumeAttempt = a
            showResumeAlert = true
            return
        }
        prepareFresh()
    }

    /// 进度与当前卷题目是否对得上（题目增删过则视为失效）。
    private func attemptIsValid(_ a: Attempt) -> Bool {
        !paper.questions.isEmpty && restoredOrder(a).count == paper.questions.count
    }

    /// ⑨ 按保存时的题目顺序还原（乱序卷保持同一顺序）。
    private func restoredOrder(_ a: Attempt) -> [Question] {
        let byId = Dictionary(paper.questions.map { ($0.id, $0) },
                              uniquingKeysWith: { first, _ in first })
        return a.order.compactMap { byId[$0] }
    }

    private func restoreAttempt(_ a: Attempt) {
        let restored = restoredOrder(a)
        session = restored
        answers = a.answers
        flagged = a.flagged
        revealed = a.revealed
        index = min(max(0, a.index), max(0, restored.count - 1))
        elapsed = a.elapsed
        total = a.total
        startAt = a.startAt
        aiOverrides = a.aiOverrides
        hand.restore(draft: a.draft, answer: a.answerSheet)
        store.toast("已恢复上次保存的进度，可继续作答")
    }

    private func prepareFresh() {
        startAt = Date()
        session = QuizView.buildSession(paper, practice: isPractice, settings: store.settings)
        let mins = isPractice ? max(1, paper.duration)
                              : max(1, store.settings.exam.duration > 0 ? store.settings.exam.duration : paper.duration)
        total = mins * 60
        elapsed = 0
    }

    private func restart() {
        result = nil
        answers = [:]
        revealed = []
        flagged = []
        index = 0
        elapsed = 0
        aiOverrides = [:]
        hand.reset()
        store.deleteAttempt(Store.attemptId(paper.id, mode))
        startAt = Date()
        session = QuizView.buildSession(paper, practice: isPractice, settings: store.settings)
    }

    private func requestSubmit() {
        guard result == nil, !submitting else { return }
        if !isPractice && store.settings.exam.confirmSubmit {
            showSubmitAlert = true
        } else {
            doSubmit()
        }
    }

    private func doSubmit() {
        guard result == nil, !submitting else { return }
        submitting = true
        skipAI = false
        var p = paper
        p.questions = session
        let qs = session
        let ans = answers
        let sec = elapsed
        Task { @MainActor in
            defer { submitting = false }
            // 交卷前先把「填空 / 大题」交给 AI 复核，结论以 override 形式一次性并入判分。
            var overrides: [String: GradeResult] = [:]
            var pending = 0
            for q in qs {
                let ua = ans[q.id] ?? ""
                let local = Grader(store.settings.grading).grade(q, ua)
                if AIGrade.eligible(q, local, settings: store.settings) { pending += 1 }
            }
            if pending > 0 {
                store.toast("🤖 AI 正在复核 " + String(pending) + " 道主观题…")
            }
            var firstError: String?
            for q in qs {
                if skipAI { break }
                let ua = ans[q.id] ?? ""
                let local = Grader(store.settings.grading).grade(q, ua)
                guard AIGrade.eligible(q, local, settings: store.settings) else { continue }
                let out = await AIGrade.reviewVerbose(q, userAnswer: ua, local: local, settings: store.settings)
                if let r = out.result {
                    overrides[q.id] = r
                } else if firstError == nil {
                    firstError = out.error
                }
            }
            if let e = firstError { store.toast(e) }
            let rec = store.submit(paper: p, mode: mode, answers: ans,
                                   startAt: startAt, usedSec: sec, overrides: overrides)
            aiOverrides.merge(overrides) { a, _ in a }
            result = rec
            store.toast(isPractice ? "练习完成，得分 " + String(format: "%.1f", rec.gotScore) : "已交卷")
        }
    }

    /// ⑨ 保存当前作答进度（含手写画布），退出后可继续作答。
    private func saveProgress(quiet: Bool = false) {
        guard result == nil, !submitting, !session.isEmpty else { return }
        let a = Attempt(id: Store.attemptId(paper.id, mode),
                        paperId: paper.id, paperTitle: paper.title, mode: mode,
                        index: index, answers: answers, flagged: flagged, revealed: revealed,
                        elapsed: elapsed, total: total, startAt: startAt, aiOverrides: aiOverrides,
                        order: session.map { $0.id },
                        draft: hand.draftData, answerSheet: hand.answerData,
                        savedAt: Date())
        store.saveAttempt(a)
        if !quiet { store.toast("进度已保存，可从试卷列表继续作答") }
    }

    // MARK: 组卷（乱序 + 选项重排并同步重映射答案）

    static func buildSession(_ paper: Paper, practice: Bool, settings: Settings) -> [Question] {
        var qs = paper.questions
        let shuffleQ = practice ? settings.practice.shuffleQuestions : settings.exam.shuffleQuestions
        let shuffleO = practice ? settings.practice.shuffleOptions : settings.exam.shuffleOptions
        if shuffleQ { qs.shuffle() }
        if shuffleO {
            qs = qs.map { q -> Question in
                guard q.type == .single || q.type == .multi, q.options.count > 1 else { return q }
                let n = q.options.count
                var order = Array(0..<n)
                order.shuffle()
                var out = q
                out.options = order.map { q.options[$0] }
                out.answer = remapAnswer(q.answer, order: order)
                return out
            }
        }
        return qs
    }

    static func remapAnswer(_ answer: String, order: [Int]) -> String {
        var mapped: [Character] = []
        for ch in answer.uppercased() {
            guard let oldIdx = Grader.letters.firstIndex(of: ch) else { continue }
            guard let newIdx = order.firstIndex(of: oldIdx), newIdx < Grader.letters.count else { continue }
            mapped.append(Grader.letters[newIdx])
        }
        return String(Set(mapped).sorted())
    }
}

struct Chip: View {
    var text: String
    var body: some View {
        GlassTag(text: text)
    }
}
