import SwiftUI
import UIKit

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

    private var rowInsets: EdgeInsets { EdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16) }

    var body: some View {
        NavigationStack {
            List {
                statCard
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(rowInsets)
                if store.papers.isEmpty {
                    emptyCard
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .listRowInsets(rowInsets)
                } else {
                    if !store.allSubjects.isEmpty {
                        subjectChips
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .listRowInsets(rowInsets)
                    }
                    if filteredPapers.isEmpty {
                        Text("该科目下暂无试卷，长按试卷卡片可设置科目")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .listRowInsets(rowInsets)
                    }
                    ForEach(filteredPapers) { paper in
                        Button {
                            navPaper = paper
                        } label: {
                            paperCard(paper)
                        }
                        .buttonStyle(.plain)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .listRowInsets(rowInsets)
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
                            if store.attempt(paper.id, "practice") != nil || store.attempt(paper.id, "exam") != nil {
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
                if let p = navPaper {
                    PaperDetailView(paper: p)
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    NavigationLink {
                        AIHubView()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 14, weight: .semibold))
                            Text("AI")
                                .font(.system(size: 14, weight: .bold))
                        }
                        .foregroundStyle(
                            LinearGradient(colors: [store.pal.gradStart, store.pal.gradEnd],
                                           startPoint: .leading, endPoint: .trailing)
                        )
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showImport = true
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                }
            }
            .sheet(isPresented: $showImport) {
                ImportView()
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

    /// ① 科目筛选 chips：全部 + 各科目。
    private var subjectChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                subjectChip("全部", on: subjectFilter.isEmpty) { subjectFilter = "" }
                ForEach(store.allSubjects, id: \.self) { s in
                    subjectChip(s, on: subjectFilter == s) { subjectFilter = s }
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
        }
    }

    private func subjectChip(_ t: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t)
                .font(.system(size: 12, weight: on ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(on ? AnyShapeStyle(LinearGradient(colors: [store.pal.gradStart, store.pal.gradEnd], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(.ultraThinMaterial)))
                .overlay { Capsule().strokeBorder(Color.white.opacity(on ? 0.4 : 0.18), lineWidth: 1) }
                .shadow(color: on ? store.pal.primary.opacity(0.4) : .clear, radius: 6, y: 2)
                .foregroundColor(on ? .white : .secondary)
        }
        .buttonStyle(GlassPressStyle(scale: 0.92))
    }

    private var statCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("自动批改 · 离线可用")
                .font(.headline)
                .foregroundColor(.white)
            HStack(spacing: 0) {
                statItem(String(store.papers.count), "试卷")
                statItem(String(store.totalQuestions), "题目")
                statItem(String(store.records.count), "做题次数")
                statItem(String(format: "%.0f%%", store.accuracy * 100), "平均正确率")
                statItem(String(store.wrong.count), "错题")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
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

    private func statItem(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 17, weight: .bold)).foregroundColor(.white)
            Text(label).font(.system(size: 11)).foregroundColor(.white.opacity(0.8))
        }
        .frame(maxWidth: .infinity)
    }

    private func paperCard(_ paper: Paper) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(paper.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)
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
            HStack(spacing: 10) {
                if !paper.subject.isEmpty { tagChip(paper.subject) }
                tagChip(String(paper.questions.count) + " 题")
                tagChip("满分 " + String(format: "%.0f", paper.totalScore))
                tagChip("建议 " + String(paper.duration) + " 分钟")
            }
            typeBar(paper)
            if store.attempt(paper.id, "practice") != nil || store.attempt(paper.id, "exam") != nil {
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
                    Text(t.short + " " + String(n))
                        .font(.system(size: 11))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(store.pal.fill)
                        .foregroundColor(.secondary)
                        .clipShape(Capsule())
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func tagChip(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(store.pal.primary.opacity(0.12))
            .foregroundColor(store.pal.primary)
            .clipShape(Capsule())
    }

    private var emptyCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray").font(.system(size: 40)).foregroundColor(.secondary)
            Text("题库还是空的").font(.headline)
            Text("点右上角导入 JSON / CSV，或直接载入内置示例题库")
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button("载入示例题库") {
                for p in SampleBank.papers() { store.addPaper(p) }
                store.toast("已载入 2 套示例试卷")
            }
            .buttonStyle(GlassCTAStyle(prominent: true))
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glassCard(14)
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(paperNow.title).font(.title3.bold())
                    if !paperNow.summary.isEmpty {
                        Text(paperNow.summary).font(.subheadline).foregroundColor(.secondary)
                    }
                    HStack(spacing: 10) {
                        if !paperNow.subject.isEmpty {
                            Text(paperNow.subject)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(store.pal.primary.opacity(0.14)))
                                .foregroundColor(store.pal.primary)
                        }
                        Text(String(paperNow.questions.count) + " 题")
                        Text("满分 " + String(format: "%.0f", paperNow.totalScore))
                        Text("建议 " + String(paperNow.duration) + " 分钟")
                    }
                    .font(.footnote)
                    .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .glassCard(14)

                Button {
                    startPractice = true
                } label: {
                    Label(store.attempt(paperNow.id, "practice") != nil
                          ? "继续练习（有已保存进度）"
                          : "开始练习（即时判分 + 解析）",
                          systemImage: "pencil.and.outline")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(GlassCTAStyle(prominent: true))

                Button {
                    startExam = true
                } label: {
                    Label(store.attempt(paperNow.id, "exam") != nil
                          ? "继续考试（有已保存进度）"
                          : "开始考试（限时 + 交卷统一判分）",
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

                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("删除这套试卷", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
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
