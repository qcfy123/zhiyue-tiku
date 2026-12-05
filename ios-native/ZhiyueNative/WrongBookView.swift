import SwiftUI
import UIKit

struct WrongBookView: View {
    @EnvironmentObject var store: Store
    @State private var filter = 0
    @State private var detail: WrongItem?

    private var items: [WrongItem] {
        switch filter {
        case 1: return store.wrong.filter { !$0.mastered }
        case 2: return store.wrong.filter { $0.mastered }
        default: return store.wrong
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("筛选", selection: $filter) {
                    Text("全部 " + String(store.wrong.count)).tag(0)
                    Text("未掌握 " + String(store.unmastered)).tag(1)
                    Text("已掌握 " + String(store.wrong.count - store.unmastered)).tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if items.isEmpty {
                    Spacer()
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.seal").font(.system(size: 40)).foregroundColor(.secondary)
                        Text("这里还是空的").font(.headline)
                        Text("答错的题会自动进错题集，可在设置里关闭自动收集")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(30)
                    Spacer()
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(items) { item in
                                Button {
                                    detail = item
                                } label: {
                                    row(item)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        store.toggleMastered(item)
                                    } label: {
                                        Label(item.mastered ? "标为未掌握" : "标为已掌握",
                                              systemImage: item.mastered ? "arrow.uturn.backward" : "checkmark")
                                    }
                                    Button(role: .destructive) {
                                        store.removeWrong(item)
                                    } label: {
                                        Label("从错题集移除", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("错题集")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            let n = store.clearMastered()
                            store.toast("已清理 " + String(n) + " 条已掌握")
                        } label: {
                            Label("清理已掌握", systemImage: "sparkles")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(item: $detail) { item in
                WrongDetailView(item: item)
            }
        }
    }

    private func row(_ item: WrongItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Chip(text: item.question.type.short)
                Chip(text: "错 " + String(item.wrongCount) + " 次")
                if item.mastered {
                    Text("已掌握")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.green.opacity(0.16)))
                        .foregroundColor(.green)
                }
                Spacer(minLength: 0)
            }
            Text(item.question.question)
                .font(.subheadline)
                .foregroundColor(.primary)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
            HStack(spacing: 8) {
                Text(item.paperTitle)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(item.lastAt)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct WrongDetailView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let item: WrongItem

    @State private var aiCtx: AIContext?

    private var answerText: String {
        Grader(store.settings.grading).displayAnswer(item.question)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 6) {
                        Chip(text: item.question.type.short)
                        Chip(text: "错 " + String(item.wrongCount) + " 次")
                        Spacer()
                    }
                    Text(item.question.question)
                        .font(.system(size: store.settings.fontSize, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)

                    if !item.question.options.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(item.question.options.enumerated()), id: \.offset) { pair in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(String(Grader.letters[pair.offset]))
                                        .font(.caption.bold())
                                        .frame(width: 20, height: 20)
                                        .background(Circle().fill(Color(.tertiarySystemFill)))
                                    Text(pair.element).font(.subheadline)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("正确答案").font(.caption).foregroundColor(.secondary)
                        Text(answerText).font(.subheadline.weight(.semibold)).foregroundColor(.green)
                        Text("你的作答").font(.caption).foregroundColor(.secondary).padding(.top, 4)
                        Text(item.userAnswer.isEmpty ? "（未作答）" : item.userAnswer)
                            .font(.subheadline)
                            .foregroundColor(.red)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    if !item.question.explanation.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("解析").font(.caption).foregroundColor(.secondary)
                            Text(item.question.explanation)
                                .font(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Button {
                        aiCtx = AIContext(question: item.question,
                                          userAnswer: item.userAnswer,
                                          label: "错题",
                                          answerText: answerText)
                    } label: {
                        Label(store.settings.ai.model.isEmpty ? "AI 讲解（先在设置里配置）" : "AI 讲解",
                              systemImage: "sparkles")
                            .font(.footnote)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Text("来源：" + item.paperTitle)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("错题详情")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $aiCtx) { ctx in
                AITutorView(ctx: ctx, settings: store.settings)
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        store.toggleMastered(item)
                        let now = store.wrong.first { $0.id == item.id }
                        store.toast((now?.mastered ?? false) ? "已标为掌握" : "已标为未掌握")
                        dismiss()
                    } label: {
                        Image(systemName: item.mastered ? "checkmark.circle.fill" : "checkmark.circle")
                    }
                }
            }
        }
    }
}
