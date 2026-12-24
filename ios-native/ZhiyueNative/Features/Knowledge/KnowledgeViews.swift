import SwiftUI

struct KnowledgeListView: View {
    @Environment(AppStore.self) private var store
    @State private var editor: KnowledgeEditorTarget?
    @State private var pendingDelete: KnowledgePoint?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("知识点由你手动维护（可加别名）；题目详情里可手动关联、用标签建议或确认 AI 建议。学习报告按关联题目计算掌握度，样本少于 5 题显示数据不足。")
                    .font(.footnote).foregroundColor(.secondary).padding(.horizontal, 4)
                if store.activeKnowledgePoints().isEmpty {
                    GlassEmptyState(icon: "books.vertical", title: "还没有知识点",
                                    hint: "新建知识点后，在题目详情里把题目关联进来；也可以按标签批量建议",
                                    actionTitle: "新建知识点") { editor = KnowledgeEditorTarget() }
                } else {
                    ForEach(store.activeKnowledgePoints()) { kp in
                        NavigationLink { KnowledgeDetailView(kpId: kp.id) } label: { card(kp) }
                            .buttonStyle(GlassPressStyle(scale: 0.985))
                            .contextMenu {
                                Button { editor = KnowledgeEditorTarget(existing: kp) } label: {
                                    Label("编辑知识点", systemImage: "pencil")
                                }
                                Button(role: .destructive) { pendingDelete = kp } label: {
                                    Label("删除知识点", systemImage: "trash")
                                }
                            }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("知识点")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                GlassIconButton(system: "plus", inToolbar: true) { editor = KnowledgeEditorTarget() }
                    .accessibilityLabel("新建知识点")
            }
        }
        .sheet(item: $editor) { target in
            KnowledgeEditorSheet(store: store, existing: target.existing).environment(\.flowBG, false)
        }
        .alert("删除知识点？", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button("删除", role: .destructive) {
                if let kp = pendingDelete { store.deleteKnowledgePoint(kp.id) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("只标记删除并移除题目关联，不删除题目与历史答题记录。")
        }
    }

    private func card(_ kp: KnowledgePoint) -> some View {
        let linkCount = store.knowledge.links.values.filter { $0.knowledgePointIds.contains(kp.id) }.count
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(kp.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text(String(linkCount) + " 题").font(.caption2).foregroundColor(.secondary)
                Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
            }
            if !kp.aliases.isEmpty {
                Text("别名：" + kp.aliases.joined(separator: "、")).font(.caption2).foregroundColor(.secondary).lineLimit(1)
            }
            if !kp.description.isEmpty {
                Text(kp.description).font(.caption2).foregroundColor(.secondary).lineLimit(2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }
}

private struct KnowledgeEditorTarget: Identifiable {
    let id = UUID()
    var existing: KnowledgePoint? = nil
}

struct KnowledgeEditorSheet: View {
    let store: AppStore
    var existing: KnowledgePoint?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var desc = ""
    @State private var aliases = ""
    @State private var parentId = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("名称").font(.caption).foregroundColor(.secondary)
                        TextField("如：树与二叉树", text: $name).glassField(12)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("别名（用 ; 或逗号分隔）").font(.caption).foregroundColor(.secondary)
                        TextField("如：二叉树; 树结构", text: $aliases).glassField(12)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("说明（可选）").font(.caption).foregroundColor(.secondary)
                        TextField("这个知识点包含什么", text: $desc).glassField(12)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("父知识点（可选）").font(.caption).foregroundColor(.secondary)
                        Menu {
                            Button("无") { parentId = "" }
                            ForEach(store.activeKnowledgePoints().filter { $0.id != existing?.id }) { kp in
                                Button(kp.name) { parentId = kp.id }
                            }
                        } label: {
                            Text(parentName).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10).glassField(10)
                        }
                    }
                }
                .padding(16)
            }
            .pageBG()
            .navigationTitle(existing == nil ? "新建知识点" : "编辑知识点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") {
                        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !n.isEmpty else { return }
                        let aliasList = QuestionTextParser.splitList(aliases.replacingOccurrences(of: ",", with: ";"))
                        if let e = existing {
                            store.updateKnowledgePoint(e.id, name: n, parentId: parentId, aliases: aliasList, description: desc)
                        } else {
                            _ = store.addKnowledgePoint(name: n, parentId: parentId, aliases: aliasList, description: desc)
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
            if let e = existing {
                name = e.name; desc = e.description; parentId = e.parentId; aliases = e.aliases.joined(separator: "; ")
            }
        }
    }

    private var parentName: String {
        if parentId.isEmpty { return "无" }
        return store.activeKnowledgePoints().first { $0.id == parentId }?.name ?? "无"
    }
}

struct KnowledgeDetailView: View {
    let kpId: String
    @Environment(AppStore.self) private var store
    @State private var mastery: KnowledgeMastery?
    @State private var run: BuiltPractice?
    @State private var editor: KnowledgeEditorTarget?

    private var kp: KnowledgePoint? { store.activeKnowledgePoints().first { $0.id == kpId } }

    private var linkedRefs: [String] {
        let r = SmartPaperBuilder.resolveLinks(store.knowledge, merges: store.questionMerges)
        return r.filter { $0.value.contains(kpId) }.map { $0.key }.sorted()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let kp {
                    header(kp)
                    if let m = mastery { masteryCard(m) }
                    HStack {
                        Text("关联题目（" + String(linkedRefs.count) + "）").font(.footnote.weight(.semibold)).foregroundColor(.secondary)
                        Spacer()
                        GlassSmallButton(title: "练习关联题", icon: "play.fill", prominent: true, disabled: linkedRefs.isEmpty) {
                            practice()
                        }
                    }
                    if linkedRefs.isEmpty {
                        GlassEmptyState(icon: "link.badge.plus", title: "还没有关联题目",
                                        hint: "在题目详情页的知识点区域选择这个知识点，或使用标签建议")
                    } else {
                        ForEach(linkedRefs, id: \.self) { ref in
                            if let hit = store.question(for: ref) {
                                NavigationLink { QuestionDetailView(ref: ref) } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(Markup.plain(hit.question.question, imageHint: false))
                                            .font(.subheadline.weight(.medium)).lineLimit(2)
                                        Text(hit.paper.title + " · " + hit.question.type.short)
                                            .font(.caption2).foregroundColor(.secondary)
                                    }
                                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).glassCard(12)
                                }
                                .buttonStyle(GlassPressStyle(scale: 0.985))
                            }
                        }
                    }
                } else {
                    GlassEmptyState(icon: "books.vertical", title: "知识点已删除", hint: "返回上一页查看其他知识点")
                }
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle(kp?.name ?? "知识点")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let kp {
                ToolbarItem(placement: .navigationBarTrailing) {
                    GlassIconButton(system: "pencil", inToolbar: true) {
                        editor = KnowledgeEditorTarget(existing: kp)
                    }
                }
            }
        }
        .sheet(item: $editor) { target in
            KnowledgeEditorSheet(store: store, existing: target.existing).environment(\.flowBG, false)
        }
        .navigationDestination(item: $run) { r in
            QuizView(paper: r.paper, mode: r.mode, source: r.source)
        }
        .task(id: "\(store.studyRevision)|\(store.papersRevision)|\(store.recordsRevision)") {
            let rep = store.buildReport(period: "all")
            mastery = rep.mastery.first { $0.id == kpId }
        }
    }

    private func header(_ kp: KnowledgePoint) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(kp.name).font(.title3.bold())
                Spacer()
            }
            if !kp.aliases.isEmpty {
                Text("别名：" + kp.aliases.joined(separator: "、")).font(.caption).foregroundColor(.secondary)
            }
            if !kp.description.isEmpty {
                Text(kp.description).font(.footnote).foregroundColor(.secondary)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).glassCard(14)
    }

    private func masteryCard(_ m: KnowledgeMastery) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("掌握度 " + String(format: "%.0f%%", m.mastery * 100)).font(.headline)
                Spacer()
                GlassTag(text: statusLabel(m.status), tone: statusTone(m.status))
            }
            GlassProgressBar(value: m.mastery, total: 1)
            Text(masteryCaption(m))
                .font(.caption2).foregroundColor(.secondary)
            if m.sampleCount < 5 {
                Text("样本不足 5 道题，暂不判定掌握程度").font(.caption2).foregroundColor(.orange)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).glassCard(14)
    }

    private func masteryCaption(_ m: KnowledgeMastery) -> String {
        let acc = String(format: "%.0f%%", m.accuracy * 100)
        let review = String(format: "%.0f%%", m.reviewScore * 100)
        let coverage = String(format: "%.0f%%", m.coverage * 100)
        let risk = String(format: "%.0f%%", m.risk * 100)
        return "正确率 \(acc) · 复习表现 \(review) · 覆盖 \(coverage) · 样本 \(m.sampleCount) 题 · 遗忘风险 \(risk)"
    }

    private func statusLabel(_ s: String) -> String {
        switch s {
        case "mastered": return "已掌握"
        case "basic": return "基本掌握"
        case "needs_boost": return "需要加强"
        case "weak": return "薄弱"
        default: return "数据不足"
        }
    }

    private func statusTone(_ s: String) -> GlassTagTone {
        switch s {
        case "mastered": return .ok
        case "basic": return .primary
        case "needs_boost": return .warn
        case "weak": return .bad
        default: return .plain
        }
    }

    private func practice() {
        let set = Set(linkedRefs)
        let all = QuestionSearchEngine.build(papers: store.papers, study: store.study,
                                             wrong: store.wrong, records: store.records)
        let items = all.filter { set.contains($0.ref) }
        guard let built = PracticeBuilder.build(items: items, kind: "filtered",
                                                title: "知识点练习 · " + (kp?.name ?? "")) else {
            store.toast("没有可练习的关联题目")
            return
        }
        run = built
    }
}
