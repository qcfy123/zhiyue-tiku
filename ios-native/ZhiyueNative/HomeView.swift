import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject var store: Store
    @State private var showImport = false
    @State private var pendingDelete: Paper?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    statCard
                    if store.papers.isEmpty {
                        emptyCard
                    } else {
                        ForEach(store.papers) { paper in
                            NavigationLink {
                                PaperDetailView(paper: paper)
                            } label: {
                                paperCard(paper)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) {
                                    pendingDelete = paper
                                } label: {
                                    Label("删除这套试卷", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("智阅题库")
            .toolbar {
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
        }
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
            LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.95),
                                    Color(red: 0.45, green: 0.36, blue: 0.92)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                tagChip(String(paper.questions.count) + " 题")
                tagChip("满分 " + String(format: "%.0f", paper.totalScore))
                tagChip("建议 " + String(paper.duration) + " 分钟")
            }
            typeBar(paper)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                        .background(Color(.tertiarySystemFill))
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
            .background(Color.accentColor.opacity(0.12))
            .foregroundColor(.accentColor)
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
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                        Text(String(paperNow.questions.count) + " 题")
                        Text("满分 " + String(format: "%.0f", paperNow.totalScore))
                        Text("建议 " + String(paperNow.duration) + " 分钟")
                    }
                    .font(.footnote)
                    .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                Button {
                    startPractice = true
                } label: {
                    Label("开始练习（即时判分 + 解析）", systemImage: "pencil.and.outline")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    startExam = true
                } label: {
                    Label("开始考试（限时 + 交卷统一判分）", systemImage: "timer")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                VStack(alignment: .leading, spacing: 8) {
                    Text("题目预览").font(.headline)
                    ForEach(Array(paperNow.questions.enumerated()), id: \.element.id) { pair in
                        HStack(alignment: .top, spacing: 8) {
                            Text(String(pair.offset + 1))
                                .font(.caption.bold())
                                .frame(width: 20, height: 20)
                                .background(Color(.tertiarySystemFill))
                                .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(pair.element.question).font(.subheadline).lineLimit(2)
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
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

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
        .background(Color(.systemGroupedBackground))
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
