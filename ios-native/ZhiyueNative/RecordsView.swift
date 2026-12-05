import SwiftUI
import UIKit

struct RecordsView: View {
    @EnvironmentObject var store: Store
    @State private var detail: ExamRecord?

    private var avg: Double {
        let list = store.records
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
                    ScrollView {
                        VStack(spacing: 10) {
                            summary
                            ForEach(store.records) { rec in
                                Button {
                                    detail = rec
                                } label: {
                                    row(rec)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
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

    private var summary: some View {
        HStack(spacing: 0) {
            vstack(String(store.records.count), "记录")
            vstack(String(format: "%.0f%%", avg * 100), "平均得分率")
            vstack(String(store.wrong.count), "错题数")
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                    .stroke(Color.accentColor.opacity(0.2), lineWidth: 5)
                    .frame(width: 46, height: 46)
                Text(String(format: "%.0f", rec.fullScore > 0 ? rec.gotScore / rec.fullScore * 100 : 0))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.accentColor)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(rec.paperTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                HStack(spacing: 8) {
                    Text(rec.mode == "exam" ? "考试" : "练习")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                        .foregroundColor(.accentColor)
                    Text(String(format: "%.1f/%.0f 分", rec.gotScore, rec.fullScore))
                        .font(.caption2).foregroundColor(.secondary)
                    Text("对 " + String(rec.correctCount) + " 错 " + String(rec.wrongCount))
                        .font(.caption2).foregroundColor(.secondary)
                }
                Text(rec.endAt + " · 用时 " + Clock.mmss(rec.usedSec))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
