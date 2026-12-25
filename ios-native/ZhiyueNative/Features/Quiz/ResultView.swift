//
//  ResultView.swift
//  智阅题库 · 成绩单
//
//  得分卡 + 统计卡 + 逐题明细（每题可发起 AI 讲解、AI 出同类题）+ 再练一次 / 返回。
//  视图只排版与绑定：记录反查、讲解上下文与出题动作都在 ResultViewModel 里。
//

import PencilKit
import SwiftUI

struct ResultView: View {
    @Environment(AppStore.self) private var store

    let record: ExamRecord
    var onDone: () -> Void
    var onRetry: (() -> Void)? = nil

    var body: some View {
        // store 只能从环境里取，视图的 init 拿不到，所以套一层把 ViewModel 交给 @State 托管。
        ResultContent(store: store, record: record, onDone: onDone, onRetry: onRetry)
            // 换一份记录（再练一次重新交卷）就要换一套状态。
            .id(record.id)
    }
}

/// 成绩单主体：持有 ResultViewModel，只负责摆放与绑定。
private struct ResultContent: View {
    @Environment(\.pal) private var pal
    @State private var vm: ResultViewModel
    @State private var analysisReq: WrongAnalysisRequest?
    @State private var showHandwriting = false
    @Environment(\.scenePhase) private var scenePhase
    var onDone: () -> Void
    var onRetry: (() -> Void)?

    @MainActor
    init(store: AppStore, record: ExamRecord, onDone: @escaping () -> Void, onRetry: (() -> Void)?) {
        _vm = State(initialValue: ResultViewModel(store: store, record: record))
        self.onDone = onDone
        self.onRetry = onRetry
    }

    /// 记录只读不写：反查题目、发起讲解、出同类题都走 vm。
    private var record: ExamRecord { vm.record }

    /// AI 讲解弹窗的绑定：讲解上下文归 vm 管。
    private var aiSheet: Binding<AIContext?> {
        Binding(get: { vm.aiContext }, set: { vm.aiContext = $0 })
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                scoreCard
                statCard
                if record.handwritingAnswer != nil || record.handwritingDraft != nil {
                    handwritingCard
                }
                detailCard
                actions
            }
            .padding(16)
        }
        .pageBG()
        .onDisappear { vm.cancelAll() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { vm.cancelAll() }
        }
        .sheet(isPresented: $showHandwriting) {
            HandwritingReviewSheet(record: record)
        }
        .navigationTitle("成绩单")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: aiSheet) { ctx in
            AITutorView(ctx: ctx, settings: vm.settings)
                .environment(\.flowBG, false)
        }
        .sheet(item: $analysisReq) { req in
            WrongAnalysisSheet(request: req)
                .environment(\.flowBG, false)
        }
    }

    // MARK: 得分卡 / 统计卡

    private var scoreCard: some View {
        GlassHero {
            VStack(spacing: 8) {
                Text(record.paperTitle)
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.9))
                    .multilineTextAlignment(.center)
                Text(String(format: "%.1f", record.gotScore) + " / " + String(format: "%.0f", record.fullScore))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                Text(String(format: "得分率 %.0f%%", vm.pct * 100))
                    .font(.footnote)
                    .foregroundColor(.white.opacity(0.85))
                if record.pending > 0 {
                    Text(String(record.pending) + " 题待人工批阅")
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .glassEffect(.clear.tint(Color.white.opacity(0.22)), in: Capsule())
                        .foregroundColor(.white)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var statCard: some View {
        HStack(spacing: 0) {
            GlassStat(value: String(record.correctCount), label: "正确")
            GlassStat(value: String(record.wrongCount), label: "错误")
            GlassStat(value: String(record.pending), label: "待批")
            GlassStat(value: Clock.mmss(record.usedSec), label: "用时")
            GlassStat(value: record.mode == "exam" ? "考试" : "练习", label: "模式")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glassCard(14)
    }

    // MARK: 逐题明细

    private var detailCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("逐题明细").font(.headline)
            // 懒加载：一套卷几百道题时只渲染看得见的那些。
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(Array(record.items.enumerated()), id: \.element.id) { pair in
                    itemRow(pair.offset, pair.element)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassCard(14)
    }

    private func itemRow(_ i: Int, _ it: RecordItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Text(String(i + 1))
                    .font(.caption.bold())
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(pal.fill))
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
                    .foregroundColor(it.correct == true ? pal.ok
                                     : (it.correct == false ? pal.bad : pal.warn))
                    .font(.footnote)
                aiButtons(i, it)
            }
            // 拍照作答留下的照片。
            if !it.photos.isEmpty {
                PhotoStrip(names: it.photos)
                    .padding(.leading, 32)
            }
        }
        .padding(.vertical, 3)
    }

    /// 每题 AI 入口：① 讲解 ② 出同类题 ③ 错题分析错因。并排的玻璃按钮套一层容器，静止时融成一块。
    private func aiButtons(_ i: Int, _ it: RecordItem) -> some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 6) {
                GlassIconButton(system: "sparkles") {
                    vm.askAI(it, index: i)
                }
                .accessibilityLabel("AI 讲解")
                GlassIconButton(system: "wand.and.stars", busy: vm.genBusyIds.contains(it.id)) {
                    vm.genSimilar(it)
                }
                .disabled(vm.genBusyIds.contains(it.id))
                .accessibilityLabel("AI 同类题")
                if it.correct == false {
                    GlassIconButton(system: "lightbulb") {
                        analysisReq = makeAnalysisRequest(i, it)
                    }
                    .accessibilityLabel("AI 分析错因")
                }
            }
        }
    }

    private func makeAnalysisRequest(_ i: Int, _ it: RecordItem) -> WrongAnalysisRequest {
        let ref: String
        if let refs = record.source?.questionRefs, i < refs.count {
            ref = refs[i]
        } else {
            ref = QuestionRef.make(record.paperId, it.id)
        }
        let q = Question(id: it.id, type: it.type, question: it.question, options: it.options,
                         answer: it.answer, score: it.full, explanation: it.explanation)
        return WrongAnalysisRequest(ref: ref, question: q, userAnswer: it.userAnswer, attemptId: record.id)
    }

    private var handwritingCard: some View {
        Button {
            showHandwriting = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "pencil.and.outline").foregroundColor(pal.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("手写答题记录").font(.subheadline.weight(.semibold))
                    Text(record.handwritingAnswer != nil ? "已随本次交卷保存，可点开回看" : "已随本次交卷保存草稿")
                        .font(.caption2).foregroundColor(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(14)
        }
        .buttonStyle(GlassPressStyle(scale: 0.985))
    }

    // MARK: 底部按钮

    private var actions: some View {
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
}

/// 手写答题回看：按交卷时保存的 PKDrawing 数据渲染缩略图。
private struct HandwritingReviewSheet: View {
    let record: ExamRecord
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pal) private var pal

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let d = record.handwritingAnswer, let img = render(d) {
                        Text("答题画布").font(.footnote.weight(.semibold)).foregroundColor(.secondary)
                        Image(uiImage: img).resizable().scaledToFit()
                            .frame(maxWidth: .infinity)
                            .background(pal.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    if let d = record.handwritingDraft, let img = render(d) {
                        Text("草稿画布").font(.footnote.weight(.semibold)).foregroundColor(.secondary)
                        Image(uiImage: img).resizable().scaledToFit()
                            .frame(maxWidth: .infinity)
                            .background(pal.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(16)
            }
            .pageBG()
            .navigationTitle("手写答题记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func render(_ data: Data) -> UIImage? {
        guard let drawing = try? PKDrawing(data: data) else { return nil }
        let b = drawing.bounds.isEmpty ? CGRect(x: 0, y: 0, width: 800, height: 600) : drawing.bounds.insetBy(dx: -20, dy: -20)
        return drawing.image(from: b, scale: 1)
    }
}
