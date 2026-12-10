import SwiftUI
import UIKit

struct RecordsView: View {
    @EnvironmentObject var store: Store
    @State private var detail: ExamRecord?
    /// ① 记录科目筛选；"" = 全部。
    @State private var subjectFilter = ""

    private var subjects: [String] {
        sortedSubjects(store.records.map { $0.subject })
    }

    private var filtered: [ExamRecord] {
        subjectFilter.isEmpty ? store.records : store.records.filter { $0.subject == subjectFilter }
    }

    private var avg: Double {
        let list = filtered
        guard !list.isEmpty else { return 0 }
        let sum = list.reduce(0.0) { $0 + ($1.fullScore > 0 ? $1.gotScore / $1.fullScore : 0) }
        return sum / Double(list.count)
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.records.isEmpty {
                    GlassEmptyState(icon: "chart.bar.doc.horizontal",
                                    title: "还没有做题记录",
                                    hint: "做完一套题交卷后，成绩会留在这里（最多保留 60 条）")
                        .padding(16)
                } else {
                    // ③ 转 List 以获得左滑删除。
                    List {
                        if !subjects.isEmpty {
                            SubjectChips(subjects: subjects, selected: $subjectFilter)
                                .glassListRow()
                        }
                        summary.glassListRow()
                        if filtered.isEmpty {
                            Text("该科目下暂无记录")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .glassListRow()
                        }
                        ForEach(filtered) { rec in
                            Button {
                                detail = rec
                            } label: {
                                row(rec)
                            }
                            .buttonStyle(GlassPressStyle(scale: 0.985))
                            .glassListRow()
                            // ③ 左滑删除这条作答记录。
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    store.deleteRecord(rec.id)
                                    store.toast("已删除该条作答记录")
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .pageBG()
            .navigationTitle("做题记录")
            .sheet(item: $detail) { rec in
                NavigationStack {
                    ResultView(record: rec, onDone: { detail = nil })
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                GlassIconButton(system: "xmark") { detail = nil }
                            }
                        }
                }
                .environment(\.flowBG, false)
            }
        }
    }

    private var summary: some View {
        HStack(spacing: 0) {
            GlassStat(value: String(filtered.count), label: "记录")
            GlassStat(value: String(format: "%.0f%%", avg * 100), label: "平均得分率")
            GlassStat(value: String(store.wrong.count), label: "错题数")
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
                HStack(spacing: 6) {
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
