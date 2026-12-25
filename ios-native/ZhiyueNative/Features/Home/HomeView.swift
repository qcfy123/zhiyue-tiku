import SwiftUI

/// 试卷属性小标签：科目 / 题数 / 满分 / 建议时长。首页卡片与详情页共用。
/// 数值由调用处给：首页用缓存好的派生数据，不在这里现算整套卷。
struct PaperTags: View {
    let subject: String
    let count: Int
    let totalScore: Double
    let duration: Int

    var body: some View {
        // 窄屏上一行放不下就换行，不再把标签挤掉。
        // 一排小标签各自垫玻璃会各采一次背景：套进容器合成一次渲染，滚动才不掉帧。
        // spacing 小于标签间距 6，相邻标签不会融成一块。
        GlassEffectContainer(spacing: 4) {
            FlowRow(spacing: 6, lineSpacing: 6) {
                if !subject.isEmpty { GlassTag(text: subject, tone: .primary) }
                GlassTag(text: String(count) + " 题")
                GlassTag(text: "满分 " + String(format: "%.0f", totalScore))
                GlassTag(text: "建议 " + String(duration) + " 分钟")
            }
        }
    }
}

struct LibraryView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        HomePage(store: store)
    }
}

/// 真正的首页。store 来自环境、只能在 body 里拿到，所以由这一层把 store 交给 ViewModel；
/// @State 只认首次的初始值，之后视图结构体重建也不会丢掉 ViewModel 里的筛选。
private struct HomePage: View {
    @State private var vm: HomeViewModel
    @Environment(\.pal) private var pal
    @State private var showImport = false
    /// 同一层级的弹窗统一路由，避免多个 .alert 互相覆盖（168）。
    @State private var activeAlert: HomeAlert?
    @State private var subjectText = ""
    /// 左滑行操作需要 List；行点击改用 Button + navigationDestination 跳转。
    @State private var navPaper: Paper?

    private enum HomeAlert: Identifiable {
        case delete(Paper)
        case subject(Paper)
        case clear(Paper)
        var id: String {
            switch self {
            case .delete(let p): return "delete-" + p.id
            case .subject(let p): return "subject-" + p.id
            case .clear(let p): return "clear-" + p.id
            }
        }
    }

    private var alertTitle: String {
        switch activeAlert {
        case .delete: return "删除这套试卷？"
        case .subject: return "设置科目"
        case .clear: return "清除这套试卷的作答进度？"
        case .none: return ""
        }
    }

    private var alertMessage: String {
        switch activeAlert {
        case .delete:
            return "将删除这套试卷及其保存的作答进度、拍照原图，并清理该卷题目的收藏、笔记、复习状态与知识点关联；历史答题记录与错题集保留，删除后不可恢复。"
        case .subject:
            return "科目用于试卷 / 错题 / 记录的分类筛选；留空表示清除科目。"
        case .clear:
            return "会同时清除该试卷的练习进度与考试进度（含已保存答案与手写记录）；历史答题记录、错题与笔记不受影响。"
        case .none:
            return ""
        }
    }

    @MainActor
    init(store: AppStore) {
        _vm = State(initialValue: HomeViewModel(store: store))
    }

    var body: some View {
        @Bindable var vm = vm
        NavigationStack {
            List {
                statCard.glassListRow()
                entryRow.glassListRow()
                if vm.papers.isEmpty {
                    GlassEmptyState(icon: "tray",
                                    title: "题库还是空的",
                                    hint: "点右上角导入 JSON / CSV，或直接载入内置示例题库",
                                    actionTitle: "载入示例题库") {
                        vm.loadSamples()
                    }
                    .glassListRow()
                } else {
                    if !vm.subjects.isEmpty {
                        SubjectChips(subjects: vm.subjects, selected: $vm.subjectFilter).glassListRow()
                    }
                    if vm.filteredPapers.isEmpty {
                        Text("该科目下暂无试卷，长按试卷卡片可设置科目")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .glassListRow()
                    }
                    ForEach(vm.filteredPapers) { paper in
                        Button { navPaper = paper } label: { paperCard(paper) }
                            .buttonStyle(.plain)
                            .glassListRow()
                            .contextMenu {
                                Button {
                                    subjectText = paper.subject
                                    activeAlert = .subject(paper)
                                } label: {
                                    Label("设置科目", systemImage: "tag")
                                }
                                Button(role: .destructive) {
                                    activeAlert = .delete(paper)
                                } label: {
                                    Label("删除这套试卷", systemImage: "trash")
                                }
                            }
                            // 有已保存作答进度的试卷才出现「清除作答」左滑按钮。
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if vm.hasAttempt(paper) {
                                    Button(role: .destructive) {
                                        activeAlert = .clear(paper)
                                    } label: {
                                        Label("清除作答", systemImage: "arrow.counterclockwise.circle")
                                    }
                                }
                            }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            // 标签栏浮在页面上：末尾垫出空位，最后一张试卷卡能滚到标签栏上面。
            .contentMargins(.bottom, TabBarMetrics.scrollClearance, for: .scrollContent)
            .pageBG()
            .navigationTitle("题库")
            .navigationDestination(item: $navPaper) { p in
                PaperDetailView(paper: p)
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    NavigationLink { AIHubView() } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "sparkles").font(.system(size: 14, weight: .semibold))
                            Text("AI").font(.system(size: 14, weight: .bold))
                        }
                        .foregroundStyle(LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                                        startPoint: .leading, endPoint: .trailing))
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    GlassIconButton(system: "square.and.arrow.down", inToolbar: true) { showImport = true }
                        .accessibilityLabel("导入题库")
                }
            }
            .sheet(isPresented: $showImport) {
                ImportView().environment(\.flowBG, false)
            }
            .alert(alertTitle, isPresented: Binding(get: { activeAlert != nil },
                                                    set: { if !$0 { activeAlert = nil } })) {
                switch activeAlert {
                case .delete(let p):
                    Button("删除", role: .destructive) {
                        vm.deletePaper(p)
                        activeAlert = nil
                    }
                    Button("取消", role: .cancel) { activeAlert = nil }
                case .subject(let p):
                    TextField("如：数学 / 语文 / 物理", text: $subjectText)
                    Button("保存") {
                        vm.setSubject(subjectText, for: p)
                        activeAlert = nil
                    }
                    Button("取消", role: .cancel) { activeAlert = nil }
                case .clear(let p):
                    Button("清除进度", role: .destructive) {
                        vm.clearAttempts(p)
                        activeAlert = nil
                    }
                    Button("取消", role: .cancel) { activeAlert = nil }
                case .none:
                    Button("取消", role: .cancel) { activeAlert = nil }
                }
            } message: {
                Text(alertMessage)
            }
        }
    }

    private var entryRow: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            NavigationLink { SearchView() } label: { entryCell("magnifyingglass", "搜索") }
                .buttonStyle(.plain)
            NavigationLink { SearchView(favoriteOnly: true, title: "收藏夹") } label: { entryCell("star", "收藏夹") }
                .buttonStyle(.plain)
            NavigationLink { CollectionsView() } label: { entryCell("folder", "专题夹") }
                .buttonStyle(.plain)
            NavigationLink { PracticeBuilderView() } label: { entryCell("slider.horizontal.3", "专项练习") }
                .buttonStyle(.plain)
            NavigationLink { SmartPaperView() } label: { entryCell("wand.and.stars", "智能组卷") }
                .buttonStyle(.plain)
            NavigationLink { DocumentImportView() } label: { entryCell("doc.badge.plus", "文档导入") }
                .buttonStyle(.plain)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glassCard(14)
    }

    private func entryCell(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(pal.primary)
            Text(title).font(.caption2.weight(.medium))
        }
        .frame(maxWidth: .infinity)
    }

    private var statCard: some View {
        GlassHero {
            VStack(alignment: .leading, spacing: 12) {
                Text("自动批改 · 离线可用")
                    .font(.headline)
                    .foregroundColor(.white)
                HStack(spacing: 0) {
                    GlassHeroStat(value: String(vm.papers.count), label: "试卷")
                    GlassHeroStat(value: String(vm.totalQuestions), label: "题目")
                    GlassHeroStat(value: String(vm.recordCount), label: "做题次数")
                    GlassHeroStat(value: String(format: "%.0f%%", vm.accuracy * 100), label: "平均正确率")
                    GlassHeroStat(value: String(vm.wrongCount), label: "错题")
                }
            }
        }
    }

    private func paperCard(_ paper: Paper) -> some View {
        let meta = vm.meta(for: paper)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(paper.title)
                    .font(.system(size: 16, weight: .semibold))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
            }
            if !paper.summary.isEmpty {
                Text(paper.summary)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            PaperTags(subject: paper.subject, count: meta.count, totalScore: meta.totalScore,
                      duration: paper.duration)
            typeBar(meta)
            if vm.hasAttempt(paper) {
                Label("有已保存的作答进度，进入后可继续作答", systemImage: "clock.arrow.circlepath")
                    .font(.caption2)
                    .foregroundColor(pal.warn)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(14)
    }

    private func typeBar(_ meta: HomeViewModel.PaperMeta) -> some View {
        // 同 PaperTags：题型标签一排最多 6 块玻璃，进容器合成一次渲染。
        GlassEffectContainer(spacing: 4) {
            FlowRow(spacing: 6, lineSpacing: 6) {
                ForEach(meta.types) { tc in
                    GlassTag(text: tc.type.short + " " + String(tc.count))
                }
            }
        }
    }
}

struct PaperDetailView: View {
    let paper: Paper
    @Environment(AppStore.self) private var store

    var body: some View {
        PaperDetailPage(paper: paper, store: store)
    }
}

/// 真正的详情页。store 来自环境、只能在 body 里拿到，由这一层把 store 交给 ViewModel；
/// @State 只认首次的初始值，之后视图结构体重建也不会换掉 ViewModel。
private struct PaperDetailPage: View {
    @State private var vm: PaperDetailViewModel
    @Environment(\.pal) private var pal
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var confirmDelete = false

    @MainActor
    init(paper: Paper, store: AppStore) {
        _vm = State(initialValue: PaperDetailViewModel(store: store, paper: paper))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if vm.isDeleted {
                    GlassNote(text: "这套试卷已在其他窗口删除，无法继续练习或考试。", tone: pal.warn)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(vm.paper.title).font(.title3.bold())
                    if !vm.paper.summary.isEmpty {
                        Text(vm.paper.summary).font(.subheadline).foregroundColor(.secondary)
                    }
                    PaperTags(subject: vm.paper.subject, count: vm.paper.questions.count,
                              totalScore: vm.paper.totalScore, duration: vm.paper.duration)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .glassCard(14)

                // 用 NavigationLink 而不是「按钮改状态 + navigationDestination」：
                // 推入由链接自己驱动，不依赖任何绑定，链路最短。
                if !vm.isDeleted {
                    NavigationLink {
                        QuizView(paper: vm.paper, mode: "practice")
                    } label: {
                        Label(vm.hasAttempt("practice") ? "继续练习（有已保存进度）" : "开始练习（即时判分 + 解析）",
                              systemImage: "pencil.and.outline")
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(GlassCTAStyle(prominent: true))

                    NavigationLink {
                        QuizView(paper: vm.paper, mode: "exam")
                    } label: {
                        Label(vm.hasAttempt("exam") ? "继续考试（有已保存进度）" : "开始考试（限时 + 交卷统一判分）",
                              systemImage: "timer")
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(GlassCTAStyle(prominent: false))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("题目预览").font(.headline)
                    // 懒加载：几百道题的卷子只渲染看得见的那些，题与题之间用一条淡线分开。
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(vm.paper.questions.enumerated()), id: \.element.id) { pair in
                            if pair.offset > 0 {
                                Rectangle()
                                    .fill(pal.line.opacity(0.6))
                                    .frame(height: 0.5)
                            }
                            HStack(alignment: .top, spacing: 8) {
                                Text(String(pair.offset + 1))
                                    .font(.caption.bold())
                                    .frame(width: 20, height: 20)
                                    .background(pal.fill)
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    MarkupText(raw: pair.element.question).font(.subheadline).lineLimit(2)
                                    Text(pair.element.type.short + " · " + String(format: "%.0f", pair.element.score) + " 分")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .glassCard(14)

                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("删除这套试卷", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(GlassDestructiveStyle())
            }
            .padding(16)
            // 底部标签栏浮在内容上面：详情页是推入的，NavigationStack 不传祖先的 safeAreaInset，
            // 不垫这一段，最后的「删除这套试卷」会一直躲在玻璃标签栏底下滚不出来。
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("试卷详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                GlassIconButton(system: "rectangle.on.rectangle", inToolbar: true) {
                    openWindow(value: WindowSession(route: "paper", paperId: vm.paper.id))
                }
                .accessibilityLabel("在新窗口打开")
            }
        }
        .alert("确认删除？", isPresented: $confirmDelete) {
            Button("删除", role: .destructive) {
                vm.deletePaper()
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
    }
}
