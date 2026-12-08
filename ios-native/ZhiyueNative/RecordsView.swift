import SwiftUI
import UIKit

struct RecordsView: View {
    @EnvironmentObject var store: Store
    @State private var detail: ExamRecord?
    /// ① 记录科目筛选；"" = 全部。
    @State private var subjectFilter = ""

    private var subjects: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for r in store.records where !r.subject.isEmpty && seen.insert(r.subject).inserted {
            out.append(r.subject)
        }
        return out.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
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
                    VStack(spacing: 8) {
                        Image(systemName: "chart.bar.doc.horizontal").font(.system(size: 40)).foregroundColor(.secondary)
                        Text("还没有做题记录").font(.headline)
                        Text("做完一套题交卷后，成绩会留在这里（最多保留 60 条）")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(30)
                } else {
                    // ③ 转 List 以获得左滑删除。
                    List {
                        if !subjects.isEmpty {
                            subjectChips
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        }
                        summary
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        if filtered.isEmpty {
                            Text("该科目下暂无记录")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                        }
                        ForEach(filtered) { rec in
                            Button {
                                detail = rec
                            } label: {
                                row(rec)
                            }
                            .buttonStyle(.plain)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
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
                                Button("关闭") { detail = nil }
                            }
                        }
                }
            }
        }
    }

    /// ① 科目筛选 chips。
    private var subjectChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                subjectChip("全部", on: subjectFilter.isEmpty) { subjectFilter = "" }
                ForEach(subjects, id: \.self) { s in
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

    private var summary: some View {
        HStack(spacing: 0) {
            vstack(String(filtered.count), "记录")
            vstack(String(format: "%.0f%%", avg * 100), "平均得分率")
            vstack(String(store.wrong.count), "错题数")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glassCard(14)
    }

    private func vstack(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 17, weight: .bold))
            Text(label).font(.system(size: 11)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ rec: ExamRecord) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Circle()
                    .stroke(store.pal.primary.opacity(0.2), lineWidth: 5)
                    .frame(width: 46, height: 46)
                Text(String(format: "%.0f", rec.fullScore > 0 ? rec.gotScore / rec.fullScore * 100 : 0))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(store.pal.primary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(rec.paperTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                HStack(spacing: 8) {
                    Text(rec.mode == "exam" ? "考试" : "练习")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(store.pal.primary.opacity(0.12)))
                        .foregroundColor(store.pal.primary)
                    if !rec.subject.isEmpty {
                        Text(rec.subject)
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(store.pal.fill))
                            .foregroundColor(.secondary)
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
