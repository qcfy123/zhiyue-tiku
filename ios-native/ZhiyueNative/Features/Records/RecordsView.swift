//
//  RecordsView.swift
//  智阅题库 · 做题记录
//
//  列表 + 左滑删除 + 成绩单弹窗；筛选与删除动作都在 RecordsViewModel 里。
//

import SwiftUI

struct ReportView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        RecordsContent(store: store)
    }
}

/// 记录主体。store 来自环境、只能在 body 里拿到，所以由这一层把 store 交给 ViewModel；
/// @State 只认首次的初始值，之后视图结构体重建也不会丢掉 ViewModel 里的筛选。
private struct RecordsContent: View {
    @State private var vm: RecordsViewModel
    /// 成绩单弹窗：纯呈现状态，留在视图里。
    @State private var detail: ExamRecord?

    @MainActor
    init(store: AppStore) {
        _vm = State(initialValue: RecordsViewModel(store: store))
    }

    var body: some View {
        @Bindable var vm = vm
        NavigationStack {
            Group {
                if !vm.hasRecords {
                    GlassEmptyState(icon: "chart.bar.doc.horizontal",
                                    title: "还没有做题记录",
                                    hint: "做完一套题交卷后，成绩会留在这里（最多保留 60 条）")
                        .padding(16)
                } else {
                    // 用 List 才能拿到左滑删除。
                    List {
                        overview.glassListRow()
                        masteryRow.glassListRow()
                        if !vm.subjectStats.isEmpty {
                            statsCard("科目正确率", list: Array(vm.subjectStats.prefix(6))).glassListRow()
                        }
                        if !vm.tagStats.isEmpty {
                            statsCard("知识点正确率", list: Array(vm.tagStats.prefix(8))).glassListRow()
                        }
                        if !vm.subjects.isEmpty {
                            SubjectChips(subjects: vm.subjects, selected: $vm.subjectFilter)
                                .glassListRow()
                        }
                        summary.glassListRow()
                        if vm.filtered.isEmpty {
                            Text("该科目下暂无记录")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .glassListRow()
                        }
                        ForEach(vm.filtered) { rec in
                            Button {
                                detail = rec
                            } label: {
                                row(rec)
                            }
                            .buttonStyle(GlassPressStyle(scale: 0.985))
                            .glassListRow()
                            // 左滑删除这条作答记录。
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    vm.delete(rec)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    // 标签栏浮在页面上：末尾垫出空位，最后一条能滚到标签栏上面。
                    .contentMargins(.bottom, TabBarMetrics.scrollClearance, for: .scrollContent)
                }
            }
            .pageBG()
            .navigationTitle("学习报告")
            .sheet(item: $detail) { rec in
                NavigationStack {
                    ResultView(record: rec, onDone: { detail = nil })
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                GlassIconButton(system: "xmark", inToolbar: true) { detail = nil }
                            }
                        }
                }
                .environment(\.flowBG, false)
            }
        }
    }

    private var overview: some View {
        HStack(spacing: 0) {
            GlassStat(value: String(vm.totalQuestions), label: "题目总数")
            GlassStat(value: String(vm.doneQuestionCount), label: "已做题数")
            GlassStat(value: String(vm.favoriteCount), label: "收藏")
            GlassStat(value: String(vm.reviewTotal), label: "复习中")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glassCard(14)
    }

    private var masteryRow: some View {
        HStack(spacing: 0) {
            GlassStat(value: String(vm.masteredWrong), label: "已掌握错题")
            GlassStat(value: String(vm.unmasteredWrong), label: "未掌握错题")
            GlassStat(value: String(vm.dueReview), label: "待复习")
            GlassStat(value: vm.avgText, label: "平均得分率")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glassCard(14)
    }

    private func statsCard(_ title: String, list: [RecordsViewModel.NamedRate]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.footnote.weight(.semibold)).foregroundColor(.secondary)
            ForEach(list) { s in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(s.name).font(.caption.weight(.medium)).lineLimit(1)
                        Spacer()
                        Text(String(s.correct) + "/" + String(s.total) + " · " + String(format: "%.0f%%", s.rate * 100))
                            .font(.caption2).foregroundColor(.secondary)
                    }
                    GlassProgressBar(value: Double(s.correct), total: Double(max(1, s.total)))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    private var summary: some View {
        HStack(spacing: 0) {
            GlassStat(value: String(vm.filtered.count), label: "记录")
            GlassStat(value: vm.avgText, label: "平均得分率")
            GlassStat(value: String(vm.wrongCount), label: "错题数")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glassCard(14)
    }

    private func row(_ rec: ExamRecord) -> some View {
        HStack(alignment: .center, spacing: 12) {
            GlassRing(pct: rec.fullScore > 0 ? rec.gotScore / rec.fullScore : 0)
            VStack(alignment: .leading, spacing: 4) {
                Text(rec.paperTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                FlowRow(spacing: 6, lineSpacing: 6) {
                    GlassTag(text: rec.mode == "exam" ? "考试" : "练习", tone: .primary)
                    if !rec.subject.isEmpty {
                        GlassTag(text: rec.subject)
                    }
                    Text(String(format: "%.1f/%.0f 分", rec.gotScore, rec.fullScore))
                        .font(.caption2).foregroundColor(.secondary)
                    Text("对 " + String(rec.correctCount) + " 错 " + String(rec.wrongCount))
                        .font(.caption2).foregroundColor(.secondary)
                }
                Text(Clock.display(rec.endAt) + " · 用时 " + Clock.mmss(rec.usedSec))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }
}
