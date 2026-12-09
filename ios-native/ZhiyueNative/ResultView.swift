import SwiftUI
import UIKit

struct ResultView: View {
    @EnvironmentObject var store: Store

    let record: ExamRecord
    var onDone: () -> Void
    var onRetry: (() -> Void)? = nil

    @State private var aiCtx: AIContext?
    @State private var genBusyId = ""

    private var pct: Double {
        record.fullScore > 0 ? record.gotScore / record.fullScore : 0
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                scoreCard
                statCard
                VStack(alignment: .leading, spacing: 10) {
                    Text("逐题明细").font(.headline)
                    ForEach(Array(record.items.enumerated()), id: \.element.id) { pair in
                        itemRow(pair.offset, pair.element)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .glassCard(14)

                VStack(spacing: 10) {
                    if let retry = onRetry {
                        Button {
                            retry()
                        } label: {
                            Label("再练一次", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(GlassCTAStyle(prominent: false))
                    }
                    Button {
                        onDone()
                    } label: {
                        Text("返回").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(GlassCTAStyle(prominent: true))
                }
            }
            .padding(16)
        }
        .pageBG()
        .navigationTitle("成绩单")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $aiCtx) { ctx in
            AITutorView(ctx: ctx, settings: store.settings)
        }
    }

    /// 记录里带了交卷时的选项 / 答案快照就优先用快照；没有（旧记录）才回题库反查。
    private func lookup(_ it: RecordItem) -> Question {
        if !it.options.isEmpty || !it.answer.isEmpty || !it.explanation.isEmpty {
            return Question(id: it.id,
                            type: it.type,
                            question: it.question,
                            options: it.options,
                            answer: it.answer.isEmpty ? it.answerDisplay : it.answer,
                            score: it.full,
                            explanation: it.explanation)
        }
        if let p = store.papers.first(where: { $0.id == record.paperId }),
           let q = p.questions.first(where: { $0.id == it.id }) { return q }
        for p in store.papers {
            if let q = p.questions.first(where: { $0.id == it.id }) { return q }
        }
        return Question(id: it.id,
                        type: it.type,
                        question: it.question,
                        options: [],
                        answer: it.answerDisplay,
                        score: it.full,
                        explanation: "")
    }

    private var scoreCard: some View {
        VStack(spacing: 8) {
            Text(record.paperTitle)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.9))
                .multilineTextAlignment(.center)
            Text(String(format: "%.1f", record.gotScore) + " / " + String(format: "%.0f", record.fullScore))
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundColor(.white)
            Text(String(format: "得分率 %.0f%%", pct * 100))
                .font(.footnote)
                .foregroundColor(.white.opacity(0.85))
            if record.pending > 0 {
                Text(String(record.pending) + " 题待人工批阅")
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.22)))
                    .foregroundColor(.white)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(colors: [store.pal.gradStart, store.pal.gradEnd],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(0.45), Color.white.opacity(0.05), Color.white.opacity(0.18)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.14), .clear],
                                     startPoint: .top, endPoint: .center))
        }
        .shadow(color: store.pal.gradEnd.opacity(0.35), radius: 14, y: 6)
    }

    private var statCard: some View {
        HStack(spacing: 0) {
            cell("正确", String(record.correctCount))
            cell("错误", String(record.wrongCount))
            cell("待批", String(record.pending))
            cell("用时", Clock.mmss(record.usedSec))
            cell("模式", record.mode == "exam" ? "考试" : "练习")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glassCard(14)
    }

    private func cell(_ label: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 16, weight: .bold))
            Text(label).font(.system(size: 11)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func itemRow(_ i: Int, _ it: RecordItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(String(i + 1))
                .font(.caption.bold())
                .frame(width: 22, height: 22)
                .background(Circle().fill(store.pal.fill))
            VStack(alignment: .leading, spacing: 3) {
                MarkupText(raw: it.question).font(.subheadline).lineLimit(2)
                HStack(spacing: 6) {
                    Text(it.type.short).font(.caption2).foregroundColor(.secondary)
                    Text(String(format: "%.1f/%.0f", it.got, it.full))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    if !it.note.isEmpty {
                        Text(it.note).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            Image(systemName: it.correct == true ? "checkmark.circle.fill"
                            : (it.correct == false ? "xmark.circle.fill" : "questionmark.circle"))
                .foregroundColor(it.correct == true ? .green : (it.correct == false ? .red : .orange))
                .font(.footnote)
            Button {
                aiCtx = AIContext(question: lookup(it),
                                  userAnswer: it.userAnswer,
                                  label: "第 " + String(i + 1) + " 题",
                                  answerText: it.answerDisplay)
            } label: {
                Image(systemName: "sparkles").font(.footnote)
            }
            .buttonStyle(.borderless)
            Button {
                genSimilar(lookup(it))
            } label: {
                if genBusyId == it.id {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "wand.and.stars").font(.footnote)
                }
            }
            .buttonStyle(.borderless)
            .disabled(genBusyId == it.id)
        }
        .padding(.vertical, 3)
    }

    /// ② AI 同类题（成绩单逐题行）。
    private func genSimilar(_ q: Question) {
        guard genBusyId.isEmpty else { return }
        genBusyId = q.id
        Task { @MainActor in
            defer { genBusyId = "" }
            do {
                let nq = try await AIGen.generate(q, settings: store.settings)
                store.addSimilarQuestions([nq], subject: record.subject)
                store.toast("已生成同类题，追加到试卷「AI 同类题」")
            } catch {
                store.toast("生成同类题失败：" + error.localizedDescription)
            }
        }
    }
}
