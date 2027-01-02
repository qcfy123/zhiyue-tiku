import SwiftUI

/// 启动读盘期间的全屏加载态：阻断一切输入，直到数据加载完成（F-001）。
struct LoadingGateView: View {
    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                Text("正在读取本地数据…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("正在读取本地数据")
    }
}

/// 1.7.0 五入口信息架构：首页 / 题库 / 学习 / AI / 我的。
enum ZYTab: Int, CaseIterable, Identifiable {
    case home, library, study, ai, profile

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .home: return "首页"
        case .library: return "题库"
        case .study: return "学习"
        case .ai: return "AI"
        case .profile: return "我的"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .library: return "books.vertical.fill"
        case .study: return "checklist"
        case .ai: return "sparkles"
        case .profile: return "person.fill"
        }
    }

    var iconOutline: String {
        switch self {
        case .home: return "house"
        case .library: return "books.vertical"
        case .study: return "checklist"
        case .ai: return "sparkles"
        case .profile: return "person"
        }
    }
}

/// 主界面（1.7.0 重写）：
/// - iPhone 紧凑宽度：自绘底部导航条（实色纸面 + 细线，不再使用玻璃材质），每个标签独立导航栈并保活。
/// - iPad 常规宽度：NavigationSplitView 侧边栏 + 内容区，不强行拉伸手机布局。
/// - 多窗口各自维护标签与导航状态；数据加载完成前全屏阻断。
struct RootView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.horizontalSizeClass) private var hSize
    @SceneStorage("zhiyue.window.tab") private var sceneTab: Int = 0
    @State private var tab: ZYTab = .home
    @State private var windowID = "win-" + UUID().uuidString
    @State private var isKeyWindow = true
    /// 已访问过的标签才挂载，避免启动时同时构建五棵页面树。
    @State private var visitedTabs: Set<Int> = [0]
    @State private var activeSheet: RootSheet?
    @State private var commandOwner = "root-" + UUID().uuidString

    private enum RootSheet: String, Identifiable {
        case search, smart
        var id: String { rawValue }
    }

    private var tabBarHidden: Bool { store.tabBarHidden(for: windowID) }
    private var useSplit: Bool { hSize == .regular }

    var body: some View {
        Group {
            if useSplit { splitLayout } else { compactLayout }
        }
        .environment(\.windowID, windowID)
        .environment(\.performanceMode, store.settings.performanceMode)
        .background {
            WindowAccessor { window, key in
                _ = window
                isKeyWindow = key
                if key { KeyboardCommandCenter.shared.activateWindow(windowID) }
            }
            .frame(width: 1, height: 1)
        }
        .onAppear {
            KeyboardCommandCenter.shared.activateWindow(windowID)
            setupCommands()
            if (0...4).contains(sceneTab), let t = ZYTab(rawValue: sceneTab), t != tab {
                tab = t
                visitedTabs.insert(sceneTab)
            }
            visitedTabs.insert(tab.rawValue)
            if let route = DeepLinkCenter.shared.consume() { handleDeepLink(route) }
        }
        .onDisappear {
            KeyboardCommandCenter.shared.clear(owner: commandOwner)
        }
        .onReceive(NotificationCenter.default.publisher(for: .zhiyueDeepLink)) { note in
            if note.object as? String != nil, let route = DeepLinkCenter.shared.consume() {
                handleDeepLink(route)
            }
        }
        .sheet(item: $activeSheet) { sheet in
            sheetContent(sheet)
        }
    }

    // MARK: - 紧凑布局（iPhone）

    private var compactLayout: some View {
        ZStack(alignment: .bottom) {
            tabContent
            if store.isLoading {
                LoadingGateView().zIndex(10)
            }
            if !tabBarHidden {
                ZYTabBar(selected: tab, reduceMotion: store.settings.reduceMotion) { t in
                    selectTab(t)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if isKeyWindow { toast }
        }
    }

    // MARK: - 分栏布局（iPad / 宽屏）

    private var splitLayout: some View {
        NavigationSplitView {
            List(selection: Binding(get: { Optional(tab) }, set: { if let v = $0 { selectTab(v) } })) {
                Section("智阅题库") {
                    ForEach(ZYTab.allCases) { t in
                        Label(t.title, systemImage: t == tab ? t.icon : t.iconOutline)
                            .tag(t)
                            .frame(minHeight: 40)
                            .accessibilityLabel(t.title)
                    }
                }
                Section {
                    Button {
                        activeSheet = .search
                    } label: {
                        Label("搜索题库", systemImage: "magnifyingglass")
                            .frame(minHeight: 40)
                    }
                    Button {
                        activeSheet = .smart
                    } label: {
                        Label("智能组卷", systemImage: "wand.and.stars")
                            .frame(minHeight: 40)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("知阅")
        } detail: {
            ZStack {
                tabContent
                if store.isLoading { LoadingGateView().zIndex(10) }
                if isKeyWindow { toast }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    // MARK: - 标签内容（五棵树各自保活）

    @ViewBuilder
    private var tabContent: some View {
        ZStack {
            if visitedTabs.contains(0) { tabView(0) { TodayDashboardView() } }
            if visitedTabs.contains(1) { tabView(1) { LibraryHomeView() } }
            if visitedTabs.contains(2) { tabView(2) { StudyHomeView() } }
            if visitedTabs.contains(3) { tabView(3) { AITabView() } }
            if visitedTabs.contains(4) { tabView(4) { ProfileHomeView() } }
        }
    }

    @ViewBuilder
    private func tabView<V: View>(_ i: Int, @ViewBuilder _ v: () -> V) -> some View {
        v()
            // 1.7.0 起统一走平面纸墨底色，关闭旧玻璃流动背景。
            .environment(\.flowBG, false)
            .environment(\.flowPaused, true)
            .opacity(tab.rawValue == i ? 1 : 0)
            .allowsHitTesting(tab.rawValue == i)
            .accessibilityHidden(tab.rawValue != i)
            .zIndex(tab.rawValue == i ? 1 : 0)
    }

    private func selectTab(_ t: ZYTab) {
        guard t != tab else { return }
        visitedTabs.insert(t.rawValue)
        if store.settings.reduceMotion {
            tab = t
        } else {
            withAnimation(.easeOut(duration: 0.18)) { tab = t }
        }
        sceneTab = t.rawValue
    }

    // MARK: - 弹层

    @ViewBuilder
    private func sheetContent(_ sheet: RootSheet) -> some View {
        switch sheet {
        case .search:
            NavigationStack {
                SearchView()
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("关闭") { activeSheet = nil }
                        }
                    }
            }
            .environment(\.flowBG, false)
        case .smart:
            NavigationStack {
                SmartPaperView()
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("关闭") { activeSheet = nil }
                        }
                    }
            }
            .environment(\.flowBG, false)
        }
    }

    // MARK: - 快捷键与深链

    private func setupCommands() {
        let center = KeyboardCommandCenter.shared
        let owner = commandOwner
        center.set(.search, owner: owner, window: windowID) { activeSheet = .search }
        center.set(.newPractice, owner: owner, window: windowID) { activeSheet = .smart }
        center.set(.tabHome, owner: owner, window: windowID) { selectTab(.home) }
        center.set(.tabLibrary, owner: owner, window: windowID) { selectTab(.library) }
        center.set(.tabReview, owner: owner, window: windowID) { selectTab(.study) }
        center.set(.tabReport, owner: owner, window: windowID) { selectTab(.study) }
        center.set(.escape, owner: owner, window: windowID) {
            if activeSheet != nil { activeSheet = nil }
            else { DeepLinkCenter.shared.pendingRoute = nil }
        }
    }

    private func handleDeepLink(_ route: String) {
        switch route {
        case "home": selectTab(.home)
        case "library", "papers": selectTab(.library)
        case "review", "wrong", "report", "study": selectTab(.study)
        case "ai": selectTab(.ai)
        case "settings", "plan", "exam", "exams": selectTab(.profile)
        case "search": activeSheet = .search
        case "smart": activeSheet = .smart
        default: break
        }
    }

    // MARK: - Toast

    @ViewBuilder
    private var toast: some View {
        if let msg = store.toastMsg {
            Text(msg)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                )
                .padding(.horizontal, 20)
                .padding(.bottom, useSplit || tabBarHidden ? 24 : 92)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .allowsHitTesting(false)
                .accessibilityAddTraits(.isStaticText)
        }
    }
}

/// 自绘底部导航条：实色纸面 + 顶部细线，选中项用主题色实底图标块 + 加粗文字（图标形状与文字双重提示）。
private struct ZYTabBar: View {
    @Environment(\.pal) private var pal
    var selected: ZYTab
    var reduceMotion: Bool
    var onSelect: (ZYTab) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ZYTab.allCases) { t in
                let on = t == selected
                Button {
                    if reduceMotion { onSelect(t) }
                    else { withAnimation(.easeOut(duration: 0.16)) { onSelect(t) } }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: on ? t.icon : t.iconOutline)
                            .font(.system(size: 19, weight: on ? .semibold : .regular))
                            .frame(height: 24)
                        Text(t.title)
                            .font(.system(.caption2, design: .rounded).weight(on ? .bold : .medium))
                    }
                    .foregroundStyle(on ? pal.primary : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(t.title + (on ? "，已选中" : ""))
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .background(alignment: .bottom) {
            Rectangle()
                .fill(pal.surface)
                .overlay(alignment: .top) {
                    Rectangle().fill(pal.line).frame(height: 0.6)
                }
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

/// AI 标签根：AIHubView 自身不建导航栈，这里补一层让标题栏与推入页正常。
struct AITabView: View {
    var body: some View {
        NavigationStack {
            AIHubView()
                .navigationTitle("AI 学习")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}
