import SwiftUI

private let collectionColors = ["orange", "red", "blue", "green", "purple", "pink", "teal"]

func collectionColor(_ name: String) -> Color {
    switch name {
    case "red": return .red
    case "blue": return .blue
    case "green": return .green
    case "purple": return .purple
    case "pink": return .pink
    case "teal": return .teal
    default: return .orange
    }
}

private struct CollectionEditorTarget: Identifiable {
    let id = UUID()
    var existing: StudyCollection? = nil
}

/// 专题夹列表：新建 / 编辑 / 删除（墓碑）/ 进入详情练习。
struct CollectionsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal
    @State private var editor: CollectionEditorTarget?
    @State private var openCollection: StudyCollection?
    @State private var pendingDelete: StudyCollection?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("把重点题、易错题分到不同专题里，一题可同时属于多个专题；删除专题不会删除题目与笔记。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 4)
                if store.activeCollections().isEmpty {
                    GlassEmptyState(icon: "folder.badge.plus",
                                    title: "还没有专题",
                                    hint: "新建一个专题，把搜索到或做错的题收进来，随时整组练习",
                                    actionTitle: "新建专题") { editor = CollectionEditorTarget() }
                } else {
                    ForEach(store.activeCollections()) { c in
                        Button { openCollection = c } label: { collectionCard(c) }
                            .buttonStyle(GlassPressStyle(scale: 0.985))
                            .contextMenu {
                                Button { editor = CollectionEditorTarget(existing: c) } label: {
                                    Label("编辑专题", systemImage: "pencil")
                                }
                                Button(role: .destructive) { pendingDelete = c } label: {
                                    Label("删除专题", systemImage: "trash")
                                }
                            }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("专题夹")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                GlassIconButton(system: "plus", inToolbar: true) { editor = CollectionEditorTarget() }
                    .accessibilityLabel("新建专题")
            }
        }
        .sheet(item: $editor) { target in
            CollectionEditorSheet(store: store, existing: target.existing)
                .environment(\.flowBG, false)
        }
        .navigationDestination(item: $openCollection) { c in
            CollectionDetailView(collectionId: c.id)
        }
        .alert("删除专题？", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button("删除", role: .destructive) {
                if let c = pendingDelete { store.deleteCollection(c.id) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("只删除专题与成员关系，原始题目、收藏、笔记和复习状态都会保留。")
        }
    }

    private func collectionCard(_ c: StudyCollection) -> some View {
        let refs = Set(store.collectionRefs(c.id))
        let items = QuestionSearchEngine.build(papers: store.papers, study: store.study,
                                              wrong: store.wrong, records: store.records)
        let inside = items.filter { refs.contains($0.ref) }
        let done = inside.filter { $0.timesDone > 0 }
        let rate = done.isEmpty ? 0 : done.reduce(0.0) { $0 + $1.correctRate } / Double(done.count)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Circle().fill(collectionColor(c.color)).frame(width: 12, height: 12)
                Text(c.name).font(.headline)
                Spacer()
                Text(String(inside.count) + " 题")
                    .font(.caption).foregroundColor(.secondary)
                Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
            }
            if !c.description.isEmpty {
                Text(c.description).font(.caption).foregroundColor(.secondary).lineLimit(2)
            }
            Text("已做 " + String(done.count) + " 题 · 平均正确率 " + String(format: "%.0f%%", rate * 100))
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }
}

/// 新建 / 编辑专题弹窗。
struct CollectionEditorSheet: View {
    let store: AppStore
    var existing: StudyCollection?

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var desc = ""
    @State private var color = "orange"
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("专题名称").font(.caption).foregroundColor(.secondary)
                        TextField("如：考试重点", text: $name).glassField(12)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("说明（可选）").font(.caption).foregroundColor(.secondary)
                        TextField("这个专题收纳什么题", text: $desc).glassField(12)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("颜色").font(.caption).foregroundColor(.secondary)
                        FlowRow(spacing: 8, lineSpacing: 8) {
                            ForEach(collectionColors, id: \.self) { c in
                                Button { color = c } label: {
                                    Circle()
                                        .fill(collectionColor(c))
                                        .frame(width: 30, height: 30)
                                        .overlay {
                                            if color == c {
                                                Image(systemName: "checkmark")
                                                    .font(.caption.bold())
                                                    .foregroundColor(.white)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .pageBG()
            .navigationTitle(existing == nil ? "新建专题" : "编辑专题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") {
                        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !n.isEmpty else { return }
                        if let existing {
                            store.updateCollection(existing.id, name: n, description: desc, color: color)
                        } else {
                            store.createCollection(name: n, description: desc, color: color)
                        }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let existing {
                name = existing.name
                desc = existing.description
                color = existing.color
            }
        }
    }
}

/// 专题详情：统计、整组练习、成员列表、移除成员。
struct CollectionDetailView: View {
    let collectionId: String

    @Environment(AppStore.self) private var store
    @State private var navItem: QuestionSearchItem?
    @State private var run: BuiltPractice?
    @State private var editorTarget: CollectionEditorTarget?
    @State private var confirmDelete = false
    @State private var showSmart = false

    private var collection: StudyCollection? {
        store.activeCollections().first { $0.id == collectionId }
    }

    private var items: [QuestionSearchItem] {
        let refs = Set(store.collectionRefs(collectionId))
        guard !refs.isEmpty else { return [] }
        let all = QuestionSearchEngine.build(papers: store.papers, study: store.study,
                                             wrong: store.wrong, records: store.records)
        return all.filter { refs.contains($0.ref) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let c = collection {
                    header(c)
                    if items.isEmpty {
                        GlassEmptyState(icon: "tray",
                                        title: "专题里还没有题目",
                                        hint: "在搜索页或题目详情里长按 / 点专题胶囊，把题目加入这个专题")
                    } else {
                        ForEach(items) { item in row(item) }
                    }
                } else {
                    GlassEmptyState(icon: "folder.badge.minus", title: "专题已删除", hint: "返回上一页查看其他专题")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle(collection?.name ?? "专题")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let c = collection {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { showSmart = true } label: {
                            Label("智能组卷（本专题）", systemImage: "wand.and.stars")
                        }
                        Button { editorTarget = CollectionEditorTarget(existing: c) } label: {
                            Label("编辑专题", systemImage: "pencil")
                        }
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Label("删除专题", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .sheet(item: $editorTarget) { t in
            CollectionEditorSheet(store: store, existing: t.existing).environment(\.flowBG, false)
        }
        .alert("删除专题？", isPresented: $confirmDelete) {
            Button("删除", role: .destructive) {
                store.deleteCollection(collectionId)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除专题与成员关系，原始题目、收藏、笔记和复习状态都会保留。")
        }
        .navigationDestination(item: $navItem) { item in
            QuestionDetailView(ref: item.ref)
        }
        .navigationDestination(item: $run) { r in
            QuizView(paper: r.paper, mode: r.mode, source: r.source)
        }
        .navigationDestination(isPresented: $showSmart) {
            SmartPaperView(preset: "balanced", collectionId: collectionId, forceSource: "collection")
        }
    }

    private func header(_ c: StudyCollection) -> some View {
        let done = items.filter { $0.timesDone > 0 }
        let rate = done.isEmpty ? 0 : done.reduce(0.0) { $0 + $1.correctRate } / Double(done.count)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(collectionColor(c.color)).frame(width: 12, height: 12)
                Text(c.name).font(.headline)
                Spacer()
            }
            if !c.description.isEmpty {
                Text(c.description).font(.caption).foregroundColor(.secondary)
            }
            HStack(spacing: 0) {
                GlassStat(value: String(items.count), label: "题目")
                GlassStat(value: String(done.count), label: "已做")
                GlassStat(value: String(format: "%.0f%%", rate * 100), label: "平均正确率")
            }
            .padding(.vertical, 8)
            HStack(spacing: 10) {
                GlassSmallButton(title: "练习本专题", icon: "play.fill", prominent: true) {
                    if let built = PracticeBuilder.build(items: items, kind: "collection",
                                                         collectionId: collectionId,
                                                         title: "专题练习 · " + c.name, mode: "practice") {
                        run = built
                    } else {
                        store.toast("专题里还没有题目")
                    }
                }
                .disabled(items.isEmpty)
                Spacer()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    private func row(_ item: QuestionSearchItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Markup.plain(item.question.question, imageHint: false))
                .font(.subheadline.weight(.medium))
                .lineLimit(3)
            FlowRow(spacing: 5, lineSpacing: 5) {
                GlassTag(text: item.question.type.short, tone: .primary)
                if item.isFavorite { GlassTag(text: "已收藏", tone: .ok) }
                if item.hasWrong { GlassTag(text: "错 " + String(item.wrongCount), tone: .bad) }
            }
            Text(item.paperTitle + " · " + item.accuracyText)
                .font(.caption2).foregroundColor(.secondary).lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
        .contentShape(Rectangle())
        .onTapGesture { navItem = item }
        .contextMenu {
            Button {
                navItem = item
            } label: { Label("查看详情", systemImage: "doc.text.magnifyingglass") }
            Button {
                store.toggleFavorite(item.ref)
            } label: { Label(item.isFavorite ? "取消收藏" : "收藏", systemImage: item.isFavorite ? "star.slash" : "star") }
            Button(role: .destructive) {
                store.removeQuestion(item.ref, fromCollection: collectionId)
                store.toast("已从专题移除")
            } label: { Label("移出本专题", systemImage: "minus.circle") }
        }
    }
}
