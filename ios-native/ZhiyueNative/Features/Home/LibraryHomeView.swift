import SwiftUI

/// 题库入口（1.7.0）：统一搜索、科目筛选、试卷管理、收藏 / 专题 / 练习 / 组卷 / 导入入口。
struct LibraryHomeView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        LibraryHomePage(store: store)
    }
}

private struct LibraryHomePage: View {
    @State private var vm: HomeViewModel
    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal
    @State private var showImport = false
    @State private var navPaper: Paper?
    @State private var activeAlert: LibAlert?
    @State private var subjectText = ""

    private enum LibAlert: Identifiable {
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

    @MainActor
    init(store: AppStore) {
        _vm = State(initialValue: HomeViewModel(store: store))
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

    var body: some View {
        @Bindable var vm = vm
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    searchEntry
                    entryGrid
                    if vm.papers.isEmpty {
                        ZYEmptyState(icon: "tray",
                                     title: "题库还是空的",
                                     hint: "导入 JSON / CSV / PDF / Word / Excel 题库，或先载入内置示例题库。",
                                     actionTitle: "载入示例题库") {
                            vm.loadSamples()
                        }
                    } else {
                        if !vm.subjects.isEmpty { subjectBar }
                        if vm.filteredPapers.isEmpty {
                            Text("该科目下暂无试卷，可在试卷卡片的菜单里重新设置科目。")
                                .font(.footnote).foregroundStyle(.secondary)
                                .padding(.vertical, 20).frame(maxWidth: .infinity)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("试卷").font(ZY.sectionTitle)
                                    Text(String(vm.filteredPapers.count) + " 套")
                                        .font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                }
                                ForEach(vm.filteredPapers) { paper in
                                    paperCard(paper)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, ZY.pad)
                .padding(.top, 10)
                .padding(.bottom, TabBarMetrics.scrollClearance)
            }
            .zyScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("题库").font(.system(.headline, design: .serif).weight(.semibold))
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showImport = true } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .accessibilityLabel("导入题库")
                }
            }
            .navigationDestination(item: $navPaper) { p in
                PaperDetailView(paper: p)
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

    // MARK: - 页头 / 搜索

    private var headerSubtitle: String {
        let papersPart = String(vm.papers.count) + " 套试卷"
        let questionsPart = String(vm.totalQuestions) + " 题"
        let accuracyPart = "平均正确率 " + String(format: "%.0f%%", vm.accuracy * 100)
        return papersPart + " · " + questionsPart + " · " + accuracyPart
    }

    private var header: some View {
        ZYPageHeader(title: "题库", subtitle: headerSubtitle)
    }

    private var searchEntry: some View {
        NavigationLink {
            SearchView()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text("搜索题干 / 选项 / 答案 / 解析 / 标签 / 笔记")
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                ZYPill(text: "高级筛选", tone: .accent)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .frame(maxWidth: .infinity)
            .zyCard(radius: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("搜索题库")
    }

    // MARK: - 功能入口

    private var entryGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)], spacing: 10) {
            NavigationLink { SearchView(favoriteOnly: true, title: "收藏夹") } label: {
                entryTile("star", "收藏夹")
            }.buttonStyle(.plain)
            NavigationLink { CollectionsView() } label: {
                entryTile("folder", "专题夹")
            }.buttonStyle(.plain)
            NavigationLink { PracticeBuilderView() } label: {
                entryTile("slider.horizontal.3", "专项练习")
            }.buttonStyle(.plain)
            NavigationLink { SmartPaperView() } label: {
                entryTile("wand.and.stars", "智能组卷")
            }.buttonStyle(.plain)
            NavigationLink { DocumentImportView() } label: {
                entryTile("doc.badge.plus", "文档导入")
            }.buttonStyle(.plain)
            Button { showImport = true } label: {
                entryTile("square.and.arrow.down", "导入题库")
            }.buttonStyle(.plain)
        }
        .padding(10)
        .zyCard()
    }

    private func entryTile(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(pal.primary)
                .frame(height: 24)
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 58)
        .background(pal.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }

    // MARK: - 科目筛选

    private var subjectBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                subjectChip("全部", selected: vm.subjectFilter.isEmpty) { vm.subjectFilter = "" }
                ForEach(vm.subjects, id: \.self) { s in
                    subjectChip(s, selected: vm.subjectFilter == s) {
                        vm.subjectFilter = vm.subjectFilter == s ? "" : s
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func subjectChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .bold : .regular))
                .foregroundStyle(selected ? Color.white : .primary)
                .padding(.horizontal, 13)
                .frame(minHeight: 38)
                .background(
                    Capsule().fill(selected ? pal.primary : pal.surface)
                )
                .overlay(Capsule().strokeBorder(selected ? Color.clear : pal.line, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 试卷卡片

    private func paperCard(_ paper: Paper) -> some View {
        let meta = vm.meta(for: paper)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                Button { navPaper = paper } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(paper.title)
                            .font(.system(.headline, design: .serif).weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                        if !paper.summary.isEmpty {
                            Text(paper.summary).font(.footnote).foregroundStyle(.secondary)
                                .lineLimit(2).multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Menu {
                    Button {
                        subjectText = paper.subject
                        activeAlert = .subject(paper)
                    } label: {
                        Label("设置科目", systemImage: "tag")
                    }
                    if vm.hasAttempt(paper) {
                        Button(role: .destructive) {
                            activeAlert = .clear(paper)
                        } label: {
                            Label("清除作答进度", systemImage: "arrow.counterclockwise.circle")
                        }
                    }
                    Button(role: .destructive) {
                        activeAlert = .delete(paper)
                    } label: {
                        Label("删除这套试卷", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("试卷操作")
            }
            Button { navPaper = paper } label: {
                VStack(alignment: .leading, spacing: 8) {
                    FlowRow(spacing: 6, lineSpacing: 6) {
                        if !paper.subject.isEmpty { ZYPill(text: paper.subject, tone: .accent) }
                        ZYPill(text: String(meta.count) + " 题")
                        ZYPill(text: "满分 " + String(format: "%.0f", meta.totalScore))
                        ZYPill(text: "建议 " + String(paper.duration) + " 分钟")
                        ForEach(meta.types) { tc in
                            ZYPill(text: tc.type.short + " " + String(tc.count))
                        }
                    }
                    if vm.hasAttempt(paper) {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.arrow.circlepath").font(.caption2)
                            Text("有已保存的作答进度，进入后可继续作答").font(.caption2)
                        }
                        .foregroundStyle(pal.warn)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .zyCard()
        .contextMenu {
            Button {
                subjectText = paper.subject
                activeAlert = .subject(paper)
            } label: { Label("设置科目", systemImage: "tag") }
            if vm.hasAttempt(paper) {
                Button(role: .destructive) {
                    activeAlert = .clear(paper)
                } label: { Label("清除作答进度", systemImage: "arrow.counterclockwise.circle") }
            }
            Button(role: .destructive) {
                activeAlert = .delete(paper)
            } label: { Label("删除这套试卷", systemImage: "trash") }
        }
    }
}
