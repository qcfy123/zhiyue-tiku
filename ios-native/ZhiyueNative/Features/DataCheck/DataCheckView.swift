import SwiftUI

/// 题目去重与数据检查。
struct DataCheckView: View {
    @Environment(AppStore.self) private var store
    @State private var tab = 0
    @State private var report = DataCheckReport()
    @State private var duplicates: [DedupGroup] = []
    @State private var busy = false
    @State private var message = ""
    @State private var keepChoice: [String: String] = [:]
    @State private var hideFixed = true
    @State private var pendingMerge: DedupGroup?
    @State private var pendingDeleteFix = false
    @State private var checkTask: Task<Void, Never>?
    @State private var running = false

    var body: some View {
        VStack(spacing: 0) {
            GlassSegmented(values: [0, 1], label: { $0 == 0 ? "数据检查" : "题目去重" }, selection: $tab)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            if busy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在检查…").font(.footnote).foregroundColor(.secondary)
                    Spacer()
                    GlassSmallButton(title: "取消", icon: "stop.circle", destructive: true) {
                        checkTask?.cancel()
                        busy = false
                        message = "已取消检查"
                    }
                }.padding(.horizontal, 16).padding(.vertical, 8)
            }
            if !message.isEmpty {
                Text(message).font(.footnote).foregroundColor(.secondary)
                    .padding(.horizontal, 16).padding(.bottom, 6)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if tab == 0 { checkTab } else { dedupTab }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, TabBarMetrics.scrollClearance)
            }
        }
        .pageBG()
        .navigationTitle("数据检查与去重")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                GlassSmallButton(title: "重新检查", icon: "arrow.clockwise", disabled: busy) { Task { await runAll() } }
            }
        }
        .task { await runAll() }
        .onDisappear { checkTask?.cancel() }
        .confirmationDialog("合并这组重复题？", isPresented: Binding(get: { pendingMerge != nil }, set: { if !$0 { pendingMerge = nil } }),
                            titleVisibility: .visible) {
            Button("合并到保留题", role: .destructive) { doMerge() }
            Button("取消", role: .cancel) { pendingMerge = nil }
        } message: {
            Text("会把重复题的学习状态、专题、复习与知识点迁移到保留题，保留旧引用映射并从原试卷移除重复题。")
        }
        .confirmationDialog("自动清理引用不存在的学习数据？", isPresented: $pendingDeleteFix, titleVisibility: .visible) {
            Button("清理", role: .destructive) { fixAll() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只清理收藏/专题/知识点/复习状态中指向已删除题目的引用，不删除题目与历史答题记录。")
        }
    }

    private var checkTab: some View {
        Group {
            HStack(spacing: 8) {
                GlassTag(text: "错误 " + String(report.errorCount), tone: .bad)
                GlassTag(text: "警告 " + String(report.warningCount), tone: .warn)
                Spacer()
                if report.issues.contains(where: { $0.autoFixable }) {
                    GlassSmallButton(title: "一键修复可修复项", icon: "wand.and.stars") { pendingDeleteFix = true }
                }
            }
            if report.issues.isEmpty {
                GlassEmptyState(icon: "checkmark.seal", title: "没有发现问题", hint: "题库、学习数据与资源引用检查通过")
            } else {
                // 不再截断前 300 条（064），完整展示全部问题。
                ForEach(report.issues) { issue in
                    issueRow(issue)
                }
            }
        }
    }

    private func issueRow(_ issue: DataIssue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                GlassTag(text: issue.severity == "error" ? "错误" : "警告", tone: issue.severity == "error" ? .bad : .warn)
                Text(issue.code).font(.caption2).fontDesign(.monospaced).foregroundColor(.secondary)
                Spacer()
                if issue.autoFixable {
                    Button("修复") {
                        if store.applyDataFix(issue) {
                            message = "已修复：" + issue.message
                            Task { await runAll() }
                        } else {
                            message = "该项无法自动修复"
                        }
                    }
                    .font(.caption.weight(.semibold))
                }
            }
            Text(issue.message).font(.footnote)
            if !issue.paperTitle.isEmpty || !issue.questionRef.isEmpty {
                HStack(spacing: 6) {
                    Text(issue.paperTitle + (issue.questionRef.isEmpty ? "" : " · " + issue.questionRef))
                        .font(.caption2).foregroundColor(.secondary).lineLimit(1)
                    Spacer()
                    if !issue.questionRef.isEmpty {
                        NavigationLink("查看") { QuestionDetailView(ref: issue.questionRef) }
                            .font(.caption2)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(12)
    }

    private var dedupTab: some View {
        Group {
            if duplicates.isEmpty {
                GlassEmptyState(icon: "square.on.square", title: "没有发现重复题目",
                                hint: "按题干、选项、答案、题型归一化比较；相同题干不同答案不会自动合并")
            } else {
                Text("共 " + String(duplicates.count) + " 组候选。完全重复会并成一组；相似题需人工选择保留哪一道。")
                    .font(.caption).foregroundColor(.secondary)
                ForEach(duplicates) { g in
                    dedupCard(g)
                }
            }
        }
    }

    private func dedupCard(_ g: DedupGroup) -> some View {
        let choice = bindingKeep(g)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                GlassTag(text: levelLabel(g.level), tone: g.level == "exact" ? .bad : (g.level == "high" ? .warn : .primary))
                Text(String(format: "%.0f%%", g.similarity * 100)).font(.caption2).foregroundColor(.secondary)
                Spacer()
                Text(g.reason.joined(separator: " · ")).font(.caption2).foregroundColor(.secondary).lineLimit(1)
            }
            ForEach(g.items) { item in
                Button {
                    choice.wrappedValue = item.ref
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: choice.wrappedValue == item.ref ? "largecircle.fill.circle" : "circle")
                            .foregroundColor(choice.wrappedValue == item.ref ? .accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.questionPreview).font(.footnote.weight(.medium)).lineLimit(2)
                            Text(item.paperTitle + " · " + item.ref).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            HStack {
                Spacer()
                GlassSmallButton(title: "合并到选中题", icon: "arrow.triangle.merge", prominent: true,
                                 disabled: (choice.wrappedValue.isEmpty)) {
                    pendingMerge = g
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(12)
    }

    private func bindingKeep(_ g: DedupGroup) -> Binding<String> {
        Binding(get: {
            if let v = keepChoice[g.id], g.items.contains(where: { $0.ref == v }) { return v }
            return g.items.first?.ref ?? ""
        }, set: { keepChoice[g.id] = $0 })
    }

    private func levelLabel(_ level: String) -> String {
        switch level {
        case "exact": return "完全重复"
        case "high": return "高度相似"
        default: return "内容相关"
        }
    }

    private func runAll() async {
        guard !busy else { return }
        busy = true
        running = true
        checkTask?.cancel()
        let papers = store.papers
        checkTask = Task { @MainActor in
            let dup = await Task.detached(priority: .userInitiated) {
                if Task.isCancelled { return [DedupGroup]() }
                return DedupCheck.findDuplicates(papers: papers)
            }.value
            if Task.isCancelled { busy = false; running = false; return }
            let r = await store.runDataCheckAsync()
            if Task.isCancelled { busy = false; running = false; return }
            duplicates = dup
            report = r
            busy = false
            running = false
            message = "检查完成：发现 " + String(r.issues.count) + " 条问题 / " + String(dup.count) + " 组重复候选"
        }
    }

    private func doMerge() {
        guard let g = pendingMerge else { return }
        let keep = bindingKeep(g).wrappedValue
        let n = store.mergeDuplicateGroup(g, keepRef: keep)
        pendingMerge = nil
        message = n > 0 ? "已合并 " + String(n) + " 道重复题到 " + keep : "合并未执行"
        Task { await runAll() }
    }

    private func fixAll() {
        guard !running else { return }
        busy = true
        running = true
        let snapshotReport = report
        let list = snapshotReport.issues.filter { $0.autoFixable }
        Task { @MainActor in
            var fixed = 0
            var failed = 0
            for issue in list {
                if Task.isCancelled { break }
                if store.applyDataFix(issue) { fixed += 1 } else { failed += 1 }
                if fixed % 20 == 0 { await Task.yield() }
            }
            var msg = "自动修复 " + String(fixed) + " 项" + (failed > 0 ? "，另有 " + String(failed) + " 项需手动处理" : "")
            if Task.isCancelled { msg += "（已取消，剩余未处理）" }
            busy = false
            running = false
            message = msg
            await runAll()
        }
    }
}
