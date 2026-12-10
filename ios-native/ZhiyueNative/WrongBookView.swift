import SwiftUI
import UIKit

struct WrongBookView: View {
    @EnvironmentObject var store: Store
    @State private var filter = 0
    @State private var detail: WrongItem?
    /// ① 科目筛选；"" = 全部。
    @State private var subjectFilter = ""
    /// ⑥② 多选模式：批量重做 / 批量出同类题。
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var genBusy = false
    @State private var redoPaper: Paper?

    private var items: [WrongItem] {
        var list = store.wrong
        if !subjectFilter.isEmpty { list = list.filter { $0.subject == subjectFilter } }
        switch filter {
        case 1: list = list.filter { !$0.mastered }
        case 2: list = list.filter { $0.mastered }
        default: break
        }
        return list
    }

    /// 错题里出现过的科目（并上试卷科目，保证新设科目也能筛）。
    private var subjects: [String] {
        sortedSubjects(store.wrong.map { $0.subject }, extra: store.allSubjects)
    }

    private var selectedQuestions: [Question] {
        items.filter { selected.contains($0.id) }.map { $0.question }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GlassSegmented(values: [0, 1, 2], label: { filterTitle($0) }, selection: $filter)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)

                if !subjects.isEmpty {
                    SubjectChips(subjects: subjects, selected: $subjectFilter, allTitle: "全部科目")
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }

                if items.isEmpty {
                    Spacer()
                    GlassEmptyState(icon: "checkmark.seal",
                                    title: "这里还是空的",
                                    hint: "答错的题会自动进错题集，可在设置里关闭自动收集")
                        .padding(.horizontal, 16)
                    Spacer()
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(items) { item in
                                Button {
                                    if selecting {
                                        if selected.contains(item.id) { selected.remove(item.id) }
                                        else { selected.insert(item.id) }
                                    } else {
                                        detail = item
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        if selecting {
                                            Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 20))
                                                .foregroundColor(selected.contains(item.id) ? store.pal.primary : .secondary.opacity(0.5))
                                        }
                                        row(item)
                                    }
                                }
                                .buttonStyle(GlassPressStyle(scale: 0.985))
                                .contextMenu {
                                    Button {
                                        store.toggleMastered(item)
                                    } label: {
                                        Label(item.mastered ? "标为未掌握" : "标为已掌握",
                                              systemImage: item.mastered ? "arrow.uturn.backward" : "checkmark")
                                    }
                                    Button(role: .destructive) {
                                        store.removeWrong(item)
                                    } label: {
                                        Label("从错题集移除", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                    }
                    if selecting { selectBar }
                }
            }
            .pageBG()
            .navigationTitle("错题集")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !store.wrong.isEmpty {
                        Button(selecting ? "取消" : "选择") {
                            selecting.toggle()
                            if !selecting { selected = [] }
                        }
                        .font(.footnote.weight(.semibold))
                        .glassPill()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            startRedo(selectedQuestions.isEmpty ? items.map { $0.question } : selectedQuestions)
                        } label: {
                            Label(selecting ? "重做选中题" : "重做当前列表", systemImage: "arrow.counterclockwise")
                        }
                        .disabled((selecting && selected.isEmpty) || items.isEmpty)
                        Button {
                            let n = store.clearMastered()
                            store.toast("已清理 " + String(n) + " 条已掌握")
                        } label: {
                            Label("清理已掌握", systemImage: "sparkles")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 15, weight: .semibold))
                            .glassPill()
                    }
                }
            }
            .sheet(item: $detail) { item in
                WrongDetailView(item: item)
                    .environment(\.flowBG, false)
            }
            .navigationDestination(isPresented: Binding(get: { redoPaper != nil },
                                                        set: { if !$0 { redoPaper = nil } })) {
                if let p = redoPaper {
                    QuizView(paper: p, mode: "practice")
                }
            }
        }
    }

    private func filterTitle(_ f: Int) -> String {
        switch f {
        case 1: return "未掌握 " + String(store.unmastered)
        case 2: return "已掌握 " + String(store.wrong.count - store.unmastered)
        default: return "全部 " + String(store.wrong.count)
        }
    }

    /// ⑥② 多选底栏：全选 / 批量 AI 同类题 / 重做。
    private var selectBar: some View {
        HStack(spacing: 10) {
            GlassSmallButton(title: selected.count == items.count && !items.isEmpty ? "取消全选" : "全选") {
                selected = selected.count == items.count ? Set<String>() : Set(items.map { $0.id })
            }
            Spacer(minLength: 4)
            Text("已选 " + String(selected.count) + " 题")
                .font(.caption)
                .foregroundColor(.secondary)
            GlassSmallButton(title: genBusy ? "生成中…" : "AI 同类题", icon: "wand.and.stars",
                             disabled: selected.isEmpty || genBusy) { batchGenerate(selectedQuestions) }
            GlassSmallButton(title: "重做", icon: "arrow.counterclockwise", prominent: true,
                             disabled: selected.isEmpty) { startRedo(selectedQuestions) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassBar(18)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    /// ⑥ 错题重做：选中错题组成临时试卷，练习模式重做（交卷照常计入记录）。
    private func startRedo(_ qs: [Question]) {
        guard !qs.isEmpty else { return }
        let p = Paper(title: "错题重做（" + String(qs.count) + " 题）",
                      subject: subjectFilter,
                      duration: max(5, qs.count * 2),
                      summary: "来自错题集的重做练习",
                      questions: qs)
        selecting = false
        selected = []
        redoPaper = p
    }

    /// ② 批量 AI 同类题：逐题生成后汇总进「AI 同类题」试卷。
    private func batchGenerate(_ qs: [Question]) {
        guard !genBusy, !qs.isEmpty else { return }
        genBusy = true
        Task { @MainActor in
            defer { genBusy = false }
            var made: [Question] = []
            var fail = 0
            for q in qs {
                do {
                    made.append(try await AIGen.generate(q, settings: store.settings))
                } catch {
                    fail += 1
                }
            }
            if !made.isEmpty {
                store.addSimilarQuestions(made, subject: subjectFilter)
                store.toast("已生成 " + String(made.count) + " 道同类题"
                            + (fail > 0 ? "（" + String(fail) + " 道失败）" : "")
                            + "，见试卷「AI 同类题」")
            } else {
                store.toast("同类题生成失败：请检查 设置 → AI 辅导 的 Key 与模型名")
            }
            selecting = false
            selected = []
        }
    }

    private func row(_ item: WrongItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            GlassRing(pct: item.full > 0 ? item.got / item.full : 0)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    GlassTag(text: item.question.type.short, tone: .primary)
                    GlassTag(text: "错 " + String(item.wrongCount) + " 次", tone: .bad)
                    if !item.subject.isEmpty {
                        GlassTag(text: item.subject)
                    }
                    if item.mastered {
                        GlassTag(text: "已掌握", tone: .ok)
                    }
                    Spacer(minLength: 0)
                }
                MarkupText(raw: item.question.question)
                    .font(.subheadline)
                    .foregroundColor(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    Text(item.paperTitle)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(String(Clock.display(item.lastAt).prefix(16)))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }
}

struct WrongDetailView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let item: WrongItem

    @State private var aiCtx: AIContext?
    @State private var genBusy = false
    @State private var startRedo = false

    private var answerText: String {
        Grader(store.settings.grading).displayAnswer(item.question)
    }

    /// ② 单题 AI 同类题：生成后追加进「AI 同类题」试卷。
    private func genSimilar() {
        guard !genBusy else { return }
        genBusy = true
        Task { @MainActor in
            defer { genBusy = false }
            do {
                let nq = try await AIGen.generate(item.question, settings: store.settings)
                store.addSimilarQuestions([nq], subject: item.subject)
                store.toast("已生成同类题，追加到试卷「AI 同类题」")
            } catch {
                store.toast("生成同类题失败：" + error.localizedDescription)
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 6) {
                        GlassTag(text: item.question.type.short, tone: .primary)
                        GlassTag(text: "错 " + String(item.wrongCount) + " 次", tone: .bad)
                        Spacer()
                    }
                    MarkupText(raw: item.question.question, size: store.settings.fontSize, weight: .medium, imageHint: false)
                        .fixedSize(horizontal: false, vertical: true)

                    MarkupImages(raw: item.question.question)

                    if !item.question.options.isEmpty {
                        VStack(spacing: 8) {
                            ForEach(Array(item.question.options.enumerated()), id: \.offset) { pair in
                                GlassOptionRow(letter: String(Grader.letters[pair.offset]), text: pair.element,
                                               fontSize: store.settings.fontSize) {}
                                    .disabled(true)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("正确答案").font(.caption).foregroundColor(.secondary)
                        MarkupText(raw: answerText).font(.subheadline.weight(.semibold)).foregroundColor(store.pal.ok)
                        Text("你的作答").font(.caption).foregroundColor(.secondary).padding(.top, 4)
                        MarkupText(raw: item.userAnswer.isEmpty ? "（未作答）" : item.userAnswer)
                            .font(.subheadline)
                            .foregroundColor(store.pal.bad)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(store.pal.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    if !item.question.explanation.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("解析").font(.caption).foregroundColor(.secondary)
                            MarkupText(raw: item.question.explanation)
                                .font(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(store.pal.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    HStack(spacing: 8) {
                        GlassSmallButton(title: store.settings.ai.model.isEmpty ? "AI 讲解（先在设置里配置）" : "AI 讲解",
                                         icon: "sparkles") {
                            aiCtx = AIContext(question: item.question,
                                              userAnswer: item.userAnswer,
                                              label: "错题",
                                              answerText: answerText)
                        }
                        GlassSmallButton(title: genBusy ? "生成中…" : "AI 同类题",
                                         icon: "wand.and.stars", disabled: genBusy) { genSimilar() }
                        GlassSmallButton(title: "重做本题", icon: "arrow.counterclockwise") { startRedo = true }
                    }

                    Text("来源：" + item.paperTitle)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .padding(16)
            }
            .pageBG()
            .navigationTitle("错题详情")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $aiCtx) { ctx in
                AITutorView(ctx: ctx, settings: store.settings)
                    .environment(\.flowBG, false)
            }
            .navigationDestination(isPresented: $startRedo) {
                QuizView(paper: Paper(title: "错题重做",
                                      subject: item.subject,
                                      duration: 5,
                                      summary: "单题重做",
                                      questions: [item.question]),
                         mode: "practice")
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    GlassIconButton(system: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    GlassIconButton(system: item.mastered ? "checkmark.circle.fill" : "checkmark.circle") {
                        store.toggleMastered(item)
                        let now = store.wrong.first { $0.id == item.id }
                        store.toast((now?.mastered ?? false) ? "已标为掌握" : "已标为未掌握")
                        dismiss()
                    }
                }
            }
        }
    }
}
