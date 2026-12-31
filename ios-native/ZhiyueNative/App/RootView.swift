import SwiftUI

/// 启动读盘期间的全屏加载态：阻断一切输入，直到数据加载完成（F-001）。
struct LoadingGateView: View {
    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text("正在读取本地数据…")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("正在读取本地数据")
    }
}

/// 主界面：五个常驻标签页 + 玻璃标签栏 + Toast。
struct RootView: View {
    @Environment(AppStore.self) private var store
    @State private var tabs = TabState()
    /// 每个窗口自己的 SceneStorage 标签状态。
    @SceneStorage("zhiyue.window.tab") private var sceneTab: Int = 0
    /// 当前窗口唯一 ID：标签栏 / toast / 快捷键多窗口隔离。
    @State private var windowID = "win-" + UUID().uuidString
    @State private var isKeyWindow = true
    /// 已访问过的标签：未访问的标签延迟挂载，避免启动时同时构建 5 套页面（122）。
    @State private var visitedTabs: Set<Int> = [0]
    /// 互斥 sheet 路由：避免多个 .sheet 同时触发冲突（167）。
    @State private var activeSheet: RootSheet?
    @State private var commandOwner = "root-" + UUID().uuidString

    private enum RootSheet: String, Identifiable {
        case search, smart
        var id: String { rawValue }
    }

    private var tabBarHidden: Bool { store.tabBarHidden(for: windowID) }

    // ── 推入式滑动转场状态：旧页面向反方向滑出，新页面从标签所在方向滑入 ──
    /// 每个标签页内容的水平偏移（点）。转场结束后全部归零，非当前页靠 opacity 隐藏。
    @State private var offsets: [CGFloat] = [0, 0, 0, 0, 0]
    /// 正在滑出的那一页：转场期间保持可见，否则看不到它滑出去。
    @State private var leaving: Int? = nil
    @State private var switching = false
    @State private var pending: PendingSwitch?
    /// 每发起一次转场就加一：延时回调里用它判断自己是不是已经被更新的切换顶掉。
    @State private var switchToken = 0

    // ── Toast：页面朝它倾身 + 涟漪 ──
    @State private var lean = false
    @State private var rippleScale: CGFloat = 0.4
    @State private var rippleAlpha: Double = 0

    private struct PendingSwitch {
        var to: Int
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // 根背景铺满整屏：页面转场缩小、标签栏底下露出的都是它
            ScreenBackdrop {
                // 性能模式：背景只画静止光斑，不再每秒 30 帧重绘。
                FlowBackground(enabled: store.settings.flowBackground,
                               reduceMotion: store.settings.reduceMotion || store.settings.performanceMode)
            }

            tabContent

            // 数据加载完成前全屏阻断操作（F-001）：避免加载期间的编辑随后被 applyLoaded 覆盖
            if store.isLoading {
                LoadingGateView()
                    .zIndex(10)
            }

            if !tabBarHidden {
                GlassTabBar(tabs: tabs,
                            reduceMotion: store.settings.reduceMotion,
                            onTap: { i in switchTab(to: i, duringDrag: false) },
                            onCross: { i in switchTab(to: i, duringDrag: true) },
                            onDragEnd: { flushPending() })
            }

            ripple
            if isKeyWindow { toast }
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
        .onChange(of: store.toastSeq) { _, _ in
            guard store.toastMsg != nil, isKeyWindow,
                  !store.settings.reduceMotion, !store.settings.performanceMode else { return }
            fireRipple()
            lean = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { lean = false }
        }
        .onAppear {
            KeyboardCommandCenter.shared.activateWindow(windowID)
            setupCommands()
            if (0...4).contains(sceneTab), sceneTab != tabs.tab {
                tabs.tab = sceneTab
                tabs.lensCenter = CGFloat(sceneTab)
                visitedTabs.insert(sceneTab)
            }
            visitedTabs.insert(tabs.tab)
            if let route = DeepLinkCenter.shared.consume() { handleDeepLink(route) }
        }
        .onDisappear {
            KeyboardCommandCenter.shared.clear(owner: commandOwner)
        }
        .onReceive(NotificationCenter.default.publisher(for: .zhiyueDeepLink)) { note in
            // 只让第一个窗口消费 pendingRoute 并清空，避免多个 RootView 广播式同时跳转（117 / 126）。
            if note.object as? String != nil, let route = DeepLinkCenter.shared.consume() {
                handleDeepLink(route)
            }
        }
        .sheet(item: $activeSheet) { sheet in
            sheetContent(sheet)
        }
    }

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

    private func setupCommands() {
        let center = KeyboardCommandCenter.shared
        let owner = commandOwner
        center.set(.search, owner: owner, window: windowID) { activeSheet = .search }
        center.set(.newPractice, owner: owner, window: windowID) { activeSheet = .smart }
        center.set(.tabHome, owner: owner, window: windowID) { switchTab(to: 0, duringDrag: false) }
        center.set(.tabLibrary, owner: owner, window: windowID) { switchTab(to: 1, duringDrag: false) }
        center.set(.tabReview, owner: owner, window: windowID) { switchTab(to: 2, duringDrag: false) }
        center.set(.tabReport, owner: owner, window: windowID) { switchTab(to: 3, duringDrag: false) }
        center.set(.escape, owner: owner, window: windowID) {
            if activeSheet != nil { activeSheet = nil }
            else { DeepLinkCenter.shared.pendingRoute = nil }
        }
    }

    private func handleDeepLink(_ route: String) {
        switch route {
        case "home": switchTab(to: 0, duringDrag: false)
        case "library", "papers": switchTab(to: 1, duringDrag: false)
        case "review", "wrong": switchTab(to: 2, duringDrag: false)
        case "report": switchTab(to: 3, duringDrag: false)
        case "settings", "plan", "exam", "exams": switchTab(to: 4, duringDrag: false)
        case "search": activeSheet = .search
        case "smart": activeSheet = .smart
        default: break
        }
    }

    /// 四个主界面常驻（隐藏但保活），NavigationStack 状态不丢。
    /// 标签栏收起时（练习 / 考试页）不再响应左右滑切换：
    /// 这时切到别的标签会看不到标签栏，反而更乱。
    ///
    /// 底部空位不用 safeAreaInset 给：NavigationStack 里的滚动视图收不到祖先的 safeAreaInset
    /// （实测设置页滚到底，版本行仍躲在标签栏底下），所以各页滚动内容自己按
    /// `TabBarMetrics.scrollClearance` 垫空位。
    @ViewBuilder
    private var tabContent: some View {
        ZStack {
            if visitedTabs.contains(0) { tabView(0) { HomeView() } }
            if visitedTabs.contains(1) { tabView(1) { LibraryView() } }
            if visitedTabs.contains(2) { tabView(2) { ReviewHomeView() } }
            if visitedTabs.contains(3) { tabView(3) { ReportView() } }
            if visitedTabs.contains(4) { tabView(4) { SettingsView() } }
        }
        .scaleEffect(lean ? 0.988 : 1)
        .offset(y: lean ? -6 : 0)
        .contentShape(Rectangle())
        // 关掉左右滑必须用手势掩码，不能用 if/else 换分支：两个分支类型不同
        // （base vs base.gesture(...)），切换时 SwiftUI 会销毁旧分支重建新分支，
        // 整棵标签页子树连同四个 NavigationStack 一起没了，导航栈清空——
        // 练习页一 onAppear 就被弹回首页，看起来就是「点不进练习」。
        .gesture(contentSwipe, including: tabBarHidden ? GestureMask.none : GestureMask.all)
    }

    @ViewBuilder
    private func tabView<V: View>(_ i: Int, @ViewBuilder _ v: () -> V) -> some View {
        v()
            .environment(\.flowBG, store.settings.flowBackground)
            .environment(\.flowPaused, tabs.tab != i || store.settings.reduceMotion || store.settings.performanceMode)
            .offset(x: offsets[i])
            // 正在滑出的那一页转场期间也要可见，否则看不到它滑出去
            .opacity(tabs.tab == i || leaving == i ? 1 : 0)
            .allowsHitTesting(tabs.tab == i)
            .accessibilityHidden(tabs.tab != i && leaving != i)
            .zIndex(tabs.tab == i ? 1 : 0)
    }

    /// 推入式滑动：旧页面向反方向滑出，新页面从标签所在方向滑入。
    /// 点右边标签 → 新页从右进、旧页往左出；点左边标签则反向。
    /// 拖动中一次可以连切多个：转场进行时把新目标存进 pending，结束后立刻接着切。
    private func switchTab(to newTab: Int, duringDrag: Bool) {
        guard (0...4).contains(newTab) else { return }
        let cur = tabs.tab
        if newTab == cur { return }

        visitedTabs.insert(newTab)
        if store.settings.reduceMotion {
            // 减弱动画：直接换内容，不做滑动
            switchToken += 1
            pending = nil
            switching = false
            leaving = nil
            offsets = [0, 0, 0, 0, 0]
            tabs.tab = newTab
            sceneTab = newTab
            return
        }

        if switching {
            pending = PendingSwitch(to: newTab)
            return
        }

        switching = true
        switchToken += 1
        let token = switchToken
        let dir: CGFloat = newTab > cur ? 1 : -1
        let w = WindowMetrics.size.width
        // 拖动时按滑动速度压缩转场时长：滑得越快，切得越快
        let f = duringDrag ? speedFactor(tabs.dragSpeed) : 1

        // 先无动画把新页面摆到入口位置，并让旧页面保持可见（否则看不到它滑出去）
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            offsets[newTab] = dir * w
            leaving = cur
        }
        tabs.tab = newTab
        sceneTab = newTab

        DispatchQueue.main.async {
            guard switchToken == token else { return }
            withAnimation(.spring(response: 0.42 * f, dampingFraction: 0.88)) {
                offsets[cur] = -dir * w
                offsets[newTab] = 0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 * f) {
                guard switchToken == token else { return }
                // 旧页面已滑出屏幕：全部归零并隐藏，等它下次作为新页面进来时再摆位
                var t2 = Transaction()
                t2.disablesAnimations = true
                withTransaction(t2) {
                    offsets = [0, 0, 0, 0, 0]
                    leaving = nil
                }
                switching = false
                flushPending()
            }
        }
    }

    /// 拖动速度（点 / 秒）→ 转场时长系数：0 速为 1，越快越接近 0.35（下限）。
    private func speedFactor(_ v: CGFloat) -> Double {
        guard v > 0 else { return 1 }
        let f = 1 / (1 + Double(v) / 900)
        return min(1, max(0.35, f))
    }

    private func flushPending() {
        guard let p = pending else { return }
        pending = nil
        if p.to != tabs.tab { switchTab(to: p.to, duringDrag: true) }
    }

    /// 主内容区左右滑：右滑回上一 tab，左滑去下一 tab。
    /// 只在屏幕左右边缘起手才切换，避免和题目 / 图片 / 胶囊区的内部横向滚动冲突（118）。
    private var contentSwipe: some Gesture {
        DragGesture(minimumDistance: 60)
            .onEnded { v in
                let w = v.translation.width
                let h = v.translation.height
                let nearEdge = v.startLocation.x <= 28 || v.startLocation.x >= WindowMetrics.size.width - 28
                guard nearEdge, abs(w) >= 120, abs(w) > abs(h) * 1.5 else { return }
                if w < 0 {
                    switchTab(to: tabs.tab + 1, duringDrag: false)
                } else {
                    switchTab(to: tabs.tab - 1, duringDrag: false)
                }
            }
    }

    // MARK: - Toast 与涟漪

    private var ripple: some View {
        Circle()
            .stroke(Color.white.opacity(0.5), lineWidth: 1)
            .frame(width: 20, height: 20)
            .scaleEffect(rippleScale)
            .opacity(rippleAlpha)
            .padding(.bottom, tabBarHidden ? 24 : 108)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var toast: some View {
        if let msg = store.toastMsg {
            Text(msg)
                .font(.footnote)
                .foregroundStyle(.primary)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .glassEffect(.regular, in: Capsule())
                .padding(.bottom, tabBarHidden ? 24 : 108)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    /// 涟漪从 Toast 位置扩散开：先无动画落到「小而半透明」，下一拍再放大淡出。
    private func fireRipple() {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            rippleScale = 0.4
            rippleAlpha = 0.55
        }
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.6)) {
                rippleScale = 9
                rippleAlpha = 0
            }
        }
    }
}
