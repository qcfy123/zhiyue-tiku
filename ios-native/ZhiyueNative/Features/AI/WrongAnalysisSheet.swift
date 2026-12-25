import SwiftUI

struct WrongAnalysisRequest: Identifiable {
    let id = UUID()
    let ref: String
    let question: Question
    let userAnswer: String
    let attemptId: String
}

/// 成绩单等处的 AI 错因分析快捷弹窗。
struct WrongAnalysisSheet: View {
    let request: WrongAnalysisRequest
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var analysis: WrongAnswerAnalysis?
    @State private var loading = false
    @State private var error = ""
    @State private var confirm = false
    @State private var analysisTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("你的作答").font(.caption).foregroundColor(.secondary)
                        Text(request.userAnswer.isEmpty ? "（未作答）" : request.userAnswer).font(.subheadline)
                        Text("正确答案：" + Grader(store.settings.grading).displayAnswer(request.question))
                            .font(.caption).foregroundColor(.secondary)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).glassCard(12)
                    if loading {
                        HStack(spacing: 8) { ProgressView(); Text("AI 正在分析错因…").font(.footnote).foregroundColor(.secondary) }
                            .padding(12).glassCard(12)
                    }
                    if !error.isEmpty {
                        Text("⚠️ " + error).font(.caption).foregroundColor(.orange)
                    }
                    if let a = analysis {
                        resultCard(a)
                    } else if !loading {
                        GlassSmallButton(title: "AI 分析错因", icon: "sparkles", prominent: true) { confirm = true }
                        Text("将把题目、标准答案与你的作答发送到已配置的 AI 接口；AI 不会修改标准答案，结果只保存在本机。")
                            .font(.caption2).foregroundColor(.secondary)
                    }
                }
                .padding(16)
            }
            .pageBG()
            .navigationTitle("AI 错因分析")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") {
                        analysisTask?.cancel()
                        dismiss()
                    }
                }
            }
            .onAppear {
                let current = store.question(for: request.ref)?.question ?? request.question
                analysis = store.findAnalysis(questionRef: request.ref, question: current,
                                              userAnswer: request.userAnswer)
            }
            .onDisappear { analysisTask?.cancel() }
            .confirmationDialog("开始 AI 分析？", isPresented: $confirm, titleVisibility: .visible) {
                Button("开始分析") { analyze(false) }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func resultCard(_ a: WrongAnswerAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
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
            if !a.analysis.reason.isEmpty { field("错在哪里", a.analysis.reason) }
            if !a.analysis.correctExplanation.isEmpty { field("正确思路", a.analysis.correctExplanation) }
            if !a.analysis.memoryTip.isEmpty { field("记忆技巧", a.analysis.memoryTip) }
            if !a.analysis.knowledgePoint.isEmpty {
                Text("建议知识点：" + a.analysis.knowledgePoint).font(.caption)
            }
            HStack(spacing: 8) {
                let inReview = store.study.reviewStates[store.resolveRef(request.ref)] != nil
                GlassSmallButton(title: inReview ? "已在复习" : "加入复习", icon: "arrow.triangle.2.circlepath", disabled: inReview) {
                    _ = store.addToReview(request.ref)
                    store.toast("已加入间隔复习")
                }
                GlassSmallButton(title: loading ? "分析中…" : "重新分析", icon: "arrow.clockwise",
                                 disabled: loading) { analyze(true) }
                Spacer()
            }
            .padding(.top, 4)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).glassCard(14)
    }

    private func field(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundColor(.secondary)
            Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func analyze(_ force: Bool) {
        guard !loading else { return }
        loading = true
        error = ""
        analysisTask?.cancel()
        let ref = request.ref
        let ua = request.userAnswer
        let aid = request.attemptId
        analysisTask = Task { @MainActor in
            let res = await store.analyzeWrong(questionRef: ref, userAnswer: ua,
                                               attemptId: aid, force: force)
            guard !Task.isCancelled else { return }
            loading = false
            switch res {
            case .success(let a): analysis = a
            case .failure(let e): error = e
            }
        }
    }
}
