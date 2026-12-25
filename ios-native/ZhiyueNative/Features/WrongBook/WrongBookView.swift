//
//  WrongBookView.swift
//  智阅题库 · 错题集
//
//  视图只做排版与绑定：筛选、多选、重做、批量出同类题都在 WrongBookViewModel 里。
//

import SwiftUI

struct WrongBookView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        WrongBookContent(store: store)
    }
}

/// 错题集主体。store 来自环境、只能在 body 里拿到，所以由这一层把 store 交给 ViewModel；
/// @State 只认首次的初始值，之后视图结构体重建也不会丢掉 ViewModel 里的筛选与多选。
private struct WrongBookContent: View {
    @State private var vm: WrongBookViewModel
    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal
    /// 详情弹窗：纯呈现状态，留在视图里。
    @State private var detail: WrongItem?
    /// 批量删除的二次确认弹窗。
    @State private var confirmBatchDelete = false
    @State private var confirmClearMastered = false
    @State private var pendingRemove: WrongItem?
    @State private var showSmart = false

    @MainActor
    init(store: AppStore) {
        _vm = State(initialValue: WrongBookViewModel(store: store))
    }

    var body: some View {
        @Bindable var vm = vm
        VStack(spacing: 0) {
                GlassSegmented(values: [0, 1, 2], label: { vm.filterTitle($0) }, selection: $vm.filter)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)

                if !vm.subjects.isEmpty {
                    SubjectChips(subjects: vm.subjects, selected: $vm.subjectFilter, allTitle: "全部科目")
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }

                if vm.items.isEmpty {
                    Spacer()
                    GlassEmptyState(icon: "checkmark.seal",
                                    title: "这里还是空的",
                                    hint: "答错的题会自动进错题集，可在设置里关闭自动收集")
                        .padding(.horizontal, 16)
                    Spacer()
                } else {
                    ScrollView {
                        // 懒加载：错题集上限几千条，一次性全建出来会卡好几秒。
                        LazyVStack(spacing: 10) {
                            ForEach(vm.items) { item in
                                Button {
                                    if vm.selecting { vm.toggleSelection(item) } else { detail = item }
                                } label: {
                                    HStack(spacing: 10) {
                                        if vm.selecting {
                                            Image(systemName: vm.isSelected(item) ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 20))
                                                .foregroundColor(vm.isSelected(item) ? pal.primary : .secondary.opacity(0.5))
                                        }
                                        row(item)
                                    }
                                }
                                .buttonStyle(GlassPressStyle(scale: 0.985))
                                .contextMenu {
                                    Button {
                                        vm.toggleMastered(item)
                                    } label: {
                                        Label(item.mastered ? "标为未掌握" : "标为已掌握",
                                              systemImage: item.mastered ? "arrow.uturn.backward" : "checkmark")
                                    }
                                    .disabled(vm.batchBusy)
                                    Button(role: .destructive) {
                                        pendingRemove = item
                                    } label: {
                                        Label("从错题集移除", systemImage: "trash")
                                    }
                                    .disabled(vm.batchBusy)
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        // 标签栏浮在页面上：末尾垫出空位，最后一条错题能滚到标签栏上面。
                        .padding(.bottom, TabBarMetrics.scrollClearance)
                    }
                    if vm.selecting { selectBar }
                }
            }
            .pageBG()
            .confirmationDialog("删除选中的错题？",
                                isPresented: $confirmBatchDelete,
                                titleVisibility: .visible) {
                Button("删除 " + String(vm.selected.count) + " 条", role: .destructive) { vm.removeSelected() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后无法恢复，这些错题保存的照片也会一并清理。")
            }
            .confirmationDialog("从错题集移除这道题？", isPresented: Binding(get: { pendingRemove != nil },
                                                                   set: { if !$0 { pendingRemove = nil } }),
                                titleVisibility: .visible) {
                Button("移除", role: .destructive) {
                    if let item = pendingRemove { vm.remove(item) }
                    pendingRemove = nil
                }
                Button("取消", role: .cancel) { pendingRemove = nil }
            } message: {
                Text("只从错题集移除，不删除原题与历史记录；该题保存的照片在无其他引用时会一并清理。")
            }
            .confirmationDialog("清理全部已掌握错题？", isPresented: $confirmClearMastered, titleVisibility: .visible) {
                Button("清理", role: .destructive) { vm.clearMastered() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将删除所有已标记为掌握的错题记录，操作不可恢复。")
            }
            .navigationTitle("错题集")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if vm.hasWrong {
                        Button(vm.selecting ? "取消" : "选择") { vm.toggleSelecting() }
                            .font(.footnote.weight(.semibold))
                            .disabled(vm.batchBusy)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            showSmart = true
                        } label: {
                            Label("薄弱强化智能组卷", systemImage: "wand.and.stars")
                        }
                        Button {
                            vm.redoFromMenu()
                        } label: {
                            Label(vm.redoMenuTitle, systemImage: "arrow.counterclockwise")
                        }
                        .disabled(!vm.canRedoFromMenu)
                        Button {
                            confirmClearMastered = true
                        } label: {
                            Label("清理已掌握", systemImage: "sparkles")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 15, weight: .semibold))
                    }
                }
            }
            .sheet(item: $detail) { item in
                WrongDetailView(item: item)
                    .environment(\.flowBG, false)
            }
            .navigationDestination(item: $vm.redoRun) { run in
                QuizView(paper: run.paper, mode: run.mode, source: run.source)
            }
            .navigationDestination(isPresented: $showSmart) {
                SmartPaperView(preset: "weak")
            }
            .onChange(of: store.wrongRevision) { _, _ in vm.pruneSelection() }
    }

    /// 多选底栏：第一行全选与已选计数，第二行批量删除 / 批量 AI 同类题 / 重做。
    private var selectBar: some View {
        let genText: String = "正在生成同类题 " + String(vm.genDone) + "/" + String(vm.genTotal)
            + (vm.genFailed > 0 ? " · 失败 " + String(vm.genFailed) : "")
        let analysisText: String = "正在 AI 分析 " + String(vm.analysisDone) + "/" + String(vm.analysisTotal)
            + (vm.analysisFailed > 0 ? " · 失败 " + String(vm.analysisFailed) : "")
        let analysisButtonTitle: String = vm.analysisBusy
            ? "分析中 " + String(vm.analysisDone) + "/" + String(vm.analysisTotal)
            : "AI 分析"
        let genButtonTitle: String = vm.genBusy
            ? "生成中 " + String(vm.genDone) + "/" + String(vm.genTotal)
            : "AI 同类题"
        return VStack(spacing: 8) {
            if vm.genBusy {
                GlassProgressBar(value: Double(vm.genDone), total: Double(max(1, vm.genTotal)))
                Text(genText)
                    .font(.caption2).foregroundColor(.secondary)
            }
            if vm.analysisBusy {
                GlassProgressBar(value: Double(vm.analysisDone), total: Double(max(1, vm.analysisTotal)))
                Text(analysisText)
                    .font(.caption2).foregroundColor(.secondary)
            }
            HStack(spacing: 10) {
                GlassSmallButton(title: vm.selectAllTitle, disabled: vm.batchBusy) { vm.toggleSelectAll() }
                if vm.batchBusy {
                    GlassSmallButton(title: "取消任务", icon: "stop.circle", destructive: true) { vm.cancelBatch() }
                }
                Spacer(minLength: 4)
                Text("已选 " + String(vm.selected.count) + " 题")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            FlowRow(spacing: 8, lineSpacing: 8) {
                GlassSmallButton(title: "删除", icon: "trash", destructive: true,
                                 disabled: vm.selected.isEmpty || vm.genBusy || vm.analysisBusy) { confirmBatchDelete = true }
                GlassSmallButton(title: analysisButtonTitle,
                                 icon: "sparkles",
                                 disabled: vm.selected.isEmpty || vm.analysisBusy || vm.genBusy) { vm.batchAnalyze() }
                GlassSmallButton(title: genButtonTitle,
                                 icon: "wand.and.stars",
                                 disabled: vm.selected.isEmpty || vm.genBusy || vm.analysisBusy) { vm.batchGenerate() }
                GlassSmallButton(title: "重做", icon: "arrow.counterclockwise", prominent: true,
                                 disabled: vm.selected.isEmpty || vm.analysisBusy) { vm.redoSelected() }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassBar(18)
        .padding(.horizontal, 12)
        // 多选条在标签栏上方浮着：垫出标签栏高度 + 8 间隙，别叠到标签栏上。
        .padding(.bottom, TabBarMetrics.height + 8)
    }

    private func row(_ item: WrongItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            GlassRing(pct: item.full > 0 ? item.got / item.full : 0)
            VStack(alignment: .leading, spacing: 6) {
                FlowRow(spacing: 6, lineSpacing: 6) {
                    GlassTag(text: item.question.type.short, tone: .primary)
                    GlassTag(text: "错 " + String(item.wrongCount) + " 次", tone: .bad)
                    if !item.subject.isEmpty {
                        GlassTag(text: item.subject)
                    }
                    if item.mastered {
                        GlassTag(text: "已掌握", tone: .ok)
                    }
                }
                MarkupText(raw: item.question.question)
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
                    Text(String(Clock.display(item.lastAt).prefix(16)))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }
}
