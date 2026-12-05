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
    @State private var aiCtx: AIContext?
    @State private var aiBusy = Set<String>()
    @State private var aiOverrides: [String: GradeResult] = [:]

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
                    }
            }
        }
        .onAppear(perform: prepare)
        .onReceive(tick) { _ in onTick() }
        .sheet(isPresented: $showNav) { navSheet }
        .alert("确认交卷？", isPresented: $showSubmitAlert) {
            Button("交卷") { doSubmit() }
            Button("继续作答", role: .cancel) {}
        } message: {
            Text("还有 " + String(unansweredCount) + " 题未作答。")
        }
    }

    // MARK: 主体

    private var quizBody: some View {
        VStack(spacing: 0) {
            header
            if !session.isEmpty {
                ProgressView(value: Double(min(index + 1, session.count)), total: Double(session.count))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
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
            Button(isPractice ? "完成" : "交卷") { requestSubmit() }
                .font(.footnote.bold())
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .paneBG()
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                if index > 0 { index -= 1 }
            } label: {
                Label("上一题", systemImage: "chevron.left")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(index == 0)

            Button {
                if index + 1 < session.count { index += 1 }
            } label: {
                Label("下一题", systemImage: "chevron.right")
                    .labelStyle(.titleAndIcon)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(index + 1 >= session.count)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .paneBG()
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
                        optionRow(q, letter: Grader.letters[pair.offset], text: pair.element,
                                  chosen: chosenLetters(q).contains(Grader.letters[pair.offset]))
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
                                .textFieldStyle(.roundedBorder)
                                .disabled(revealed.contains(q.id))
                        }
                    }
                }
            case .shortAnswer:
                TextEditor(text: binding(q))
                    .frame(minHeight: 120)
                    .padding(6)
                    .background(store.pal.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .disabled(revealed.contains(q.id))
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
        }
        .padding(16)
        .paneBG()
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func needsConfirm(_ q: Question) -> Bool {
        if q.type == .multi || q.type == .fill || q.type == .shortAnswer { return true }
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
        .buttonStyle(.bordered)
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
            if let r = await AIGrade.review(q, userAnswer: ua, local: local, settings: store.settings) {
                aiOverrides[q.id] = r
            }
            aiBusy.remove(q.id)
        }
    }

    /// 本地判分；本题已由 AI 复核过就用 AI 的结果。
    private func effectResult(_ q: Question) -> GradeResult {
        if let r = aiOverrides[q.id] { return r }
        return Grader(store.settings.grading).grade(q, answers[q.id] ?? "")
    }

    private func optionRow(_ q: Question, letter: Character, text: String, chosen: Bool) -> some View {
        Button {
            choose(q, letter)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(String(letter))
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(chosen ? store.pal.primary : store.pal.fill))
                    .foregroundColor(chosen ? .white : .primary)
                MarkupText(raw: text, size: store.settings.fontSize)
                    .foregroundColor(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(chosen ? store.pal.primary.opacity(0.12) : store.pal.surface2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(chosen ? store.pal.primary : Color(.separator), lineWidth: 1)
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
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(store.pal.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(cellColor(pair.element, current: pair.offset == index))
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
        guard result == nil else { return }
        elapsed += 1
        if !isPractice && remaining == 0 && store.settings.exam.autoSubmitOnTimeout {
            doSubmit()
        }
    }

    private func prepare() {
        guard session.isEmpty else { return }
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
        startAt = Date()
        session = QuizView.buildSession(paper, practice: isPractice, settings: store.settings)
    }

    private func requestSubmit() {
        if !isPractice && store.settings.exam.confirmSubmit {
            showSubmitAlert = true
        } else {
            doSubmit()
        }
    }

    private func doSubmit() {
        guard result == nil else { return }
        var p = paper
        p.questions = session
        let qs = session
        let ans = answers
        let sec = elapsed
        Task { @MainActor in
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
            for q in qs {
                let ua = ans[q.id] ?? ""
                let local = Grader(store.settings.grading).grade(q, ua)
                guard AIGrade.eligible(q, local, settings: store.settings) else { continue }
                if let r = await AIGrade.review(q, userAnswer: ua, local: local, settings: store.settings) {
                    overrides[q.id] = r
                }
            }
            let rec = store.submit(paper: p, mode: mode, answers: ans,
                                   startAt: startAt, usedSec: sec, overrides: overrides)
            aiOverrides.merge(overrides) { a, _ in a }
            result = rec
            store.toast(isPractice ? "练习完成，得分 " + String(format: "%.1f", rec.gotScore) : "已交卷")
        }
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
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color(.tertiarySystemFill))
            .foregroundColor(.secondary)
            .clipShape(Capsule())
    }
}
