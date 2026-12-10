import SwiftUI
import UIKit

/// 试卷属性小标签：科目 / 题数 / 满分 / 建议时长。首页卡片与详情页共用。
struct PaperTags: View {
    let paper: Paper

    var body: some View {
        HStack(spacing: 6) {
            if !paper.subject.isEmpty { GlassTag(text: paper.subject, tone: .primary) }
            GlassTag(text: String(paper.questions.count) + " 题")
            GlassTag(text: "满分 " + String(format: "%.0f", paper.totalScore))
            GlassTag(text: "建议 " + String(paper.duration) + " 分钟")
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var store: Store
    @State private var showImport = false
    @State private var pendingDelete: Paper?
    /// ① 试卷科目筛选；"" = 全部。
    @State private var subjectFilter = ""
    /// ① 正在设置科目的试卷。
    @State private var subjectEdit: Paper?
    @State private var subjectText = ""
    /// ② 左滑行操作需要 List；行点击改用 Button + navigationDestination 跳转。
    @State private var navPaper: Paper?

    var body: some View {
        NavigationStack {
            List {
                statCard.glassListRow()
                if store.papers.isEmpty {
                    GlassEmptyState(icon: "tray",
                                    title: "题库还是空的",
                                    hint: "点右上角导入 JSON / CSV，或直接载入内置示例题库",
                                    actionTitle: "载入示例题库") {
                        for p in SampleBank.papers() { store.addPaper(p) }
                        store.toast("已载入 2 套示例试卷")
                    }
                    .glassListRow()
                } else {
                    if !store.allSubjects.isEmpty { subjectChips.glassListRow() }
                    if filteredPapers.isEmpty {
                        Text("该科目下暂无试卷，长按试卷卡片可设置科目")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .glassListRow()
                    }
                    ForEach(filteredPapers) { paper in
                        Button { navPaper = paper } label: { paperCard(paper) }
                            .buttonStyle(.plain)
                            .glassListRow()
                            .contextMenu {
                                Button {
                                    subjectEdit = paper
                                    subjectText = paper.subject
                                } label: {
                                    Label("设置科目", systemImage: "tag")
                                }
                                Button(role: .destructive) {
                                    pendingDelete = paper
                                } label: {
                                    Label("删除这套试卷", systemImage: "trash")
                                }
                            }
                            // ② 有已保存作答进度的试卷才出现「清除作答」左滑按钮。
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if hasAttempt(paper) {
                                    Button(role: .destructive) {
                                        store.deleteAttempts(for: paper.id)
                                        store.toast("已清除「" + paper.title + "」保存的作答进度")
                                    } label: {
                                        Label("清除作答", systemImage: "arrow.counterclockwise.circle")
                                    }
                                }
                            }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .pageBG()
            .navigationTitle("智阅题库")
            .navigationDestination(isPresented: Binding(get: { navPaper != nil }, set: { if !$0 { navPaper = nil } })) {
                if let p = navPaper { PaperDetailView(paper: p) }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    NavigationLink { AIHubView() } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "sparkles").font(.system(size: 14, weight: .semibold))
                            Text("AI").font(.system(size: 14, weight: .bold))
                        }
                        .foregroundStyle(LinearGradient(colors: [store.pal.gradStart, store.pal.gradEnd],
                                                        startPoint: .leading, endPoint: .trailing))
                        .glassPill()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    GlassIconButton(system: "square.and.arrow.down") { showImport = true }
                }
            }
            .sheet(isPresented: $showImport) {
                ImportView().environment(\.flowBG, false)
            }
            .alert("删除这套试卷？", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
                Button("删除", role: .destructive) {
                    if let p = pendingDelete {
                        store.deletePaper(p.id)
                        store.toast("已删除：" + p.title)
                    }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("题库文件删除后不可恢复，错题集与记录不受影响。")
            }
            .alert("设置科目", isPresented: Binding(get: { subjectEdit != nil }, set: { if !$0 { subjectEdit = nil } })) {
                TextField("如：数学 / 语文 / 物理", text: $subjectText)
                Button("保存") {
                    if let p = subjectEdit {
                        let s = subjectText.trimmingCharacters(in: .whitespaces)
                        store.setPaperSubject(p.id, s)
                        store.toast(s.isEmpty ? "已清除「" + p.title + "」的科目" : "「" + p.title + "」科目已设为 " + s)
                    }
                    subjectEdit = nil
                }
                Button("取消", role: .cancel) { subjectEdit = nil }
            } message: {
                Text("科目用于试卷 / 错题 / 记录的分类筛选；留空表示清除科目。")
            }
        }
    }

    private var filteredPapers: [Paper] {
        subjectFilter.isEmpty ? store.papers : store.papers.filter { $0.subject == subjectFilter }
    }

    /// ② 这套卷子有没有保存过作答进度：决定左滑「清除作答」和卡片上的进度提示。
    private func hasAttempt(_ paper: Paper) -> Bool {
        store.attempt(paper.id, "practice") != nil || store.attempt(paper.id, "exam") != nil
    }

    /// ① 科目筛选 chips：全部 + 各科目。
    private var subjectChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                GlassChip(text: "全部", on: subjectFilter.isEmpty) { subjectFilter = "" }
                ForEach(store.allSubjects, id: \.self) { s in
                    GlassChip(text: s, on: subjectFilter == s) { subjectFilter = s }
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
        }
    }

    private var statCard: some View {
        GlassHero {
            VStack(alignment: .leading, spacing: 12) {
                Text("自动批改 · 离线可用")
                    .font(.headline)
                    .foregroundColor(.white)
                HStack(spacing: 0) {
                    GlassHeroStat(value: String(store.papers.count), label: "试卷")
                    GlassHeroStat(value: String(store.totalQuestions), label: "题目")
                    GlassHeroStat(value: String(store.records.count), label: "做题次数")
                    GlassHeroStat(value: String(format: "%.0f%%", store.accuracy * 100), label: "平均正确率")
                    GlassHeroStat(value: String(store.wrong.count), label: "错题")
                }
            }
        }
    }

    private func paperCard(_ paper: Paper) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(paper.title)
                    .font(.system(size: 16, weight: .semibold))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
            }
            if !paper.summary.isEmpty {
                Text(paper.summary)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            PaperTags(paper: paper)
            typeBar(paper)
            if hasAttempt(paper) {
                Label("有已保存的作答进度，进入后可继续作答", systemImage: "clock.arrow.circlepath")
                    .font(.caption2)
                    .foregroundColor(store.pal.warn)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    private func typeBar(_ paper: Paper) -> some View {
        var counts: [QType: Int] = [:]
        for q in paper.questions { counts[q.type, default: 0] += 1 }
        return HStack(spacing: 6) {
            ForEach(QType.allCases) { t in
                if let n = counts[t], n > 0 {
                    GlassTag(text: t.short + " " + String(n))
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct PaperDetailView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let paper: Paper
    @State private var startPractice = false
    @State private var startExam = false
    @State private var confirmDelete = false

    private var paperNow: Paper {
        store.papers.first(where: { $0.id == paper.id }) ?? paper
    }

    /// ② 有已保存进度时按钮改成「继续…」。
    private func hasAttempt(_ mode: String) -> Bool {
        store.attempt(paperNow.id, mode) != nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(paperNow.title).font(.title3.bold())
                    if !paperNow.summary.isEmpty {
                        Text(paperNow.summary).font(.subheadline).foregroundColor(.secondary)
                    }
                    PaperTags(paper: paperNow)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .glassCard(14)

                Button { startPractice = true } label: {
                    Label(hasAttempt("practice") ? "继续练习（有已保存进度）" : "开始练习（即时判分 + 解析）",
                          systemImage: "pencil.and.outline")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(GlassCTAStyle(prominent: true))

                Button { startExam = true } label: {
                    Label(hasAttempt("exam") ? "继续考试（有已保存进度）" : "开始考试（限时 + 交卷统一判分）",
                          systemImage: "timer")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(GlassCTAStyle(prominent: false))

                VStack(alignment: .leading, spacing: 8) {
                    Text("题目预览").font(.headline)
                    ForEach(Array(paperNow.questions.enumerated()), id: \.element.id) { pair in
                        HStack(alignment: .top, spacing: 8) {
                            Text(String(pair.offset + 1))
                                .font(.caption.bold())
                                .frame(width: 20, height: 20)
                                .background(store.pal.fill)
                                .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                MarkupText(raw: pair.element.question).font(.subheadline).lineLimit(2)
                                Text(pair.element.type.short + " · " + String(format: "%.0f", pair.element.score) + " 分")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .glassCard(14)

                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("删除这套试卷", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(GlassDestructiveStyle())
            }
            .padding(16)
        }
        .pageBG()
        .navigationTitle("试卷详情")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $startPractice) {
            QuizView(paper: paperNow, mode: "practice")
        }
        .navigationDestination(isPresented: $startExam) {
            QuizView(paper: paperNow, mode: "exam")
        }
        .alert("确认删除？", isPresented: $confirmDelete) {
            Button("删除", role: .destructive) {
                store.deletePaper(paperNow.id)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
    }
}
