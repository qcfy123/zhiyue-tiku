//
//  WrongDetailView.swift
//  智阅题库 · 错题详情
//
//  只读 item + 排版；讲解、出同类题、掌握状态都交给 WrongDetailViewModel。
//

import SwiftUI

struct WrongDetailView: View {
    @Environment(AppStore.self) private var store
    let item: WrongItem

    var body: some View {
        WrongDetailContent(item: item, store: store)
    }
}

/// 详情主体。store 来自环境、只能在 body 里拿到，所以由这一层把 store 交给 ViewModel。
private struct WrongDetailContent: View {
    @State private var vm: WrongDetailViewModel
    @Environment(\.pal) private var pal
    @Environment(\.dismiss) private var dismiss
    /// AI 讲解弹窗 / 单题重做的推入：纯呈现状态，留在视图里。
    @State private var aiCtx: AIContext?
    @State private var startRedo = false

    @MainActor
    init(item: WrongItem, store: AppStore) {
        _vm = State(initialValue: WrongDetailViewModel(item: item, store: store))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 6) {
                        GlassTag(text: vm.item.question.type.short, tone: .primary)
                        GlassTag(text: "错 " + String(vm.item.wrongCount) + " 次", tone: .bad)
                        Spacer()
                    }
                    MarkupText(raw: vm.item.question.question, size: vm.fontSize, weight: .medium, imageHint: false)
                        .fixedSize(horizontal: false, vertical: true)

                    MarkupImages(raw: vm.item.question.question)

                    if !vm.item.question.options.isEmpty {
                        VStack(spacing: 8) {
                            ForEach(Array(vm.item.question.options.enumerated()), id: \.offset) { pair in
                                // 选项超过 26 个时夹住下标，避免越界崩溃。
                                GlassOptionRow(letter: String(Grader.letters[min(pair.offset, Grader.letters.count - 1)]),
                                               text: pair.element,
                                               fontSize: vm.fontSize) {}
                                    .disabled(true)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("正确答案").font(.caption).foregroundColor(.secondary)
                        MarkupText(raw: vm.answerText).font(.subheadline.weight(.semibold)).foregroundColor(pal.ok)
                        Text("你的作答").font(.caption).foregroundColor(.secondary).padding(.top, 4)
                        MarkupText(raw: vm.item.userAnswer.isEmpty ? "（未作答）" : vm.item.userAnswer)
                            .font(.subheadline)
                            .foregroundColor(pal.bad)
                        // 拍照作答留下的照片。
                        if !vm.item.photos.isEmpty {
                            PhotoStrip(names: vm.item.photos)
                                .padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .glassCard(12)

                    if !vm.item.question.explanation.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("解析").font(.caption).foregroundColor(.secondary)
                            MarkupText(raw: vm.item.question.explanation)
                                .font(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .glassCard(12)
                    }

                    // 三个按钮在窄屏上一行放不下：换成可换行排布，不再被挤掉。
                    FlowRow(spacing: 8, lineSpacing: 8) {
                        GlassSmallButton(title: vm.aiTitle, icon: "sparkles") {
                            aiCtx = vm.makeAIContext()
                        }
                        GlassSmallButton(title: vm.genBusy ? "生成中…" : "AI 同类题",
                                         icon: "wand.and.stars", disabled: vm.genBusy) { vm.genSimilar() }
                        GlassSmallButton(title: "重做本题", icon: "arrow.counterclockwise") { startRedo = true }
                    }

                    Text("来源：" + vm.item.paperTitle)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .padding(16)
            }
            .pageBG()
            .navigationTitle("错题详情")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $aiCtx) { ctx in
                AITutorView(ctx: ctx, settings: vm.settings)
                    .environment(\.flowBG, false)
            }
            .navigationDestination(isPresented: $startRedo) {
                QuizView(paper: vm.redoPaper, mode: "practice", source: vm.redoSource)
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    GlassIconButton(system: "xmark", inToolbar: true) { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    GlassIconButton(system: vm.item.mastered ? "checkmark.circle.fill" : "checkmark.circle",
                                    inToolbar: true) {
                        vm.toggleMastered()
                        dismiss()
                    }
                }
            }
        }
    }
}
