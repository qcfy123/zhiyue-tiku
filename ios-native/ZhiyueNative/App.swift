import SwiftUI
import UIKit

@main
struct ZhiyueNativeApp: App {
    @StateObject private var store = Store()
    /// ⑫ 启动界面（书翻页动画），约 2 秒后自动淡出。
    @State private var showSplash = true

    init() {
        // 导航栏背景整体透明：顶端由自己画的液态玻璃条接管，
        // 免得系统那层白底盖在玻璃条上面（toolbarBackground(.hidden) 之外的第二道保险）。
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView()
                    .environmentObject(store)
                    .environment(\.pal, store.pal)
                    .tint(store.pal.primary)
                    .preferredColorScheme(store.settings.theme == "auto" ? nil : (store.pal.dark ? .dark : .light))
                if showSplash {
                    SplashView()
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
            .animation(.easeOut(duration: 0.45), value: showSplash)
            .task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                showSplash = false
            }
        }
    }
}

// MARK: - 标签栏与主界面共用状态

/// 选中项 + 镜头位置。用引用类型而不是把 Int 传进 GlassTabBar：
/// 手势回调可能拿着旧的结构体副本，读 @Published / @State 永远是最新值，读普通存储属性不是。
final class TabState: ObservableObject {
    /// 当前选中的标签。
    @Published var tab: Int = 0
    /// 镜头中心，单位是「标签序号」：0 = 第 1 个标签正中，3 = 第 4 个标签正中。
    @Published var lensCenter: CGFloat = 0
    /// 正在长按拖动（镜头跟手，不走弹性动画）。
    @Published var dragging = false
    /// 镜头长出动画。
    @Published var lensScale: CGFloat = 1
    @Published var lensOpacity: Double = 1
    /// 拖动中镜头最近一次落在的标签，用来判断是否越界。
    var lastIndex: Int = -1
    /// 拖动速度（点 / 秒，已做平滑）：滑得越快，转场越短。
    var dragSpeed: CGFloat = 0
    /// 上一次移动采样的位置与时刻，用来算速度。
    var lastX: CGFloat = 0
    var lastTime: TimeInterval = 0
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @StateObject private var tabs = TabState()
    // ── 两阶段缩放转场状态：内容先向锚点缩小，再从锚点放大 ──
    @State private var contentScale: CGFloat = 1
    @State private var contentOpacity: Double = 1
    @State private var anchor: UnitPoint = .center
    @State private var switching = false
    @State private var pending: PendingSwitch?
    /// 每发起一次转场就加一：延时回调里用它判断自己是不是已经被更新的切换顶掉。
    @State private var switchToken = 0
    // ── Toast：页面朝它倾身 + 涟漪 ──
    @State private var lean = false
    @State private var rippleScale: CGFloat = 0.4
    @State private var rippleAlpha: Double = 0
    /// 屏幕顶部安全区高度（状态栏），量出来给顶端玻璃条算高度。
    @State private var topInset: CGFloat = 0

    private struct PendingSwitch {
        var to: Int
        var origin: UnitPoint
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            FlowBackground(enabled: store.settings.flowBackground,
                           reduceMotion: store.settings.reduceMotion)
                .ignoresSafeArea()

            // 四个主界面常驻（隐藏但保活），NavigationStack 状态不丢
            ZStack {
                tabView(0) { HomeView() }
                tabView(1) { WrongBookView() }
                tabView(2) { RecordsView() }
                tabView(3) { SettingsView() }
            }
            // 用安全区而不是 padding：内容照旧让开标签栏，但页面自己的流动背景能铺到屏幕底
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 76) }
            .scaleEffect(lean ? 0.988 : contentScale, anchor: anchor)
            .offset(y: lean ? -6 : 0)
            .opacity(contentOpacity)
            .contentShape(Rectangle())
            .gesture(contentSwipe)

            GlassTabBar(tabs: tabs,
                        reduceMotion: store.settings.reduceMotion,
                        onTap: { i in
                            switchTab(to: i, origin: tabAnchor(i), duringDrag: false, animated: false)
                        },
                        onCross: { i in
                            switchTab(to: i, origin: nil, duringDrag: true, animated: true)
                        },
                        onDragEnd: { flushPending() })

            ripple
            toast
        }
        .environment(\.topSafeInset, topInset)
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { topInset = max(RootView.windowTopInset(), g.safeAreaInsets.top) }
                    .onChange(of: g.safeAreaInsets.top) { _, v in
                        topInset = max(RootView.windowTopInset(), v)
                    }
            }
        }
        .onChange(of: store.toastMsg) { _, msg in
            guard msg != nil, !store.settings.reduceMotion else { return }
            fireRipple()
            lean = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { lean = false }
        }
    }

    @ViewBuilder
    private func tabView<V: View>(_ i: Int, @ViewBuilder _ v: () -> V) -> some View {
        v()
            .environment(\.flowBG, store.settings.flowBackground)
            .environment(\.flowPaused, tabs.tab != i || store.settings.reduceMotion)
            .opacity(tabs.tab == i ? 1 : 0)
            .allowsHitTesting(tabs.tab == i)
            .zIndex(tabs.tab == i ? 1 : 0)
    }

    /// 当前窗口的顶部安全区高度（状态栏）。在视图出现时读，此时窗口已经就绪。
    static func windowTopInset() -> CGFloat {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            if let w = scene.keyWindow ?? scene.windows.first {
                return w.safeAreaInsets.top
            }
        }
        return 0
    }

    /// 两阶段转场：缩到锚点 → 换内容 → 从锚点弹回。iOS 无 withAnimation completion，用延时串联。
    /// 拖动中一次可以连切多个：转场进行时把新目标存进 pending，结束后立刻接着切。
    /// animated=false（单击标签）时直接换内容，不做缩放，避免内容从底部「弹出来」。
    private func switchTab(to newTab: Int, origin: UnitPoint?, duringDrag: Bool, animated: Bool = true) {
        guard (0...3).contains(newTab) else { return }
        let cur = tabs.tab
        if newTab == cur && pending == nil { return }
        let dir = newTab > cur ? 1 : -1
        // 拖动 / 内容区滑动：朝滑动方向的中点缩（往右切 → 右中点，往左切 → 左中点）
        let org = origin ?? (dir > 0 ? UnitPoint(x: 1, y: 0.5) : UnitPoint(x: 0, y: 0.5))
        if !animated {
            // 单击：作废正在进行的转场，立刻换内容
            switchToken += 1
            pending = nil
            switching = false
            contentScale = 1
            contentOpacity = 1
            tabs.tab = newTab
            return
        }
        if switching {
            pending = PendingSwitch(to: newTab, origin: org)
            return
        }
        if store.settings.reduceMotion {
            tabs.tab = newTab
            return
        }
        switching = true
        switchToken += 1
        let token = switchToken
        anchor = org
        // 拖动时按滑动速度压缩转场时长：滑得越快，切得越快
        let f = duringDrag ? speedFactor(tabs.dragSpeed) : 1
        withAnimation(.easeIn(duration: 0.22 * f)) {
            contentScale = 0.05
            contentOpacity = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.225 * f) {
            guard switchToken == token else { return }
            tabs.tab = newTab
            DispatchQueue.main.async {
                guard switchToken == token else { return }
                withAnimation(.spring(response: 0.44 * f, dampingFraction: 0.78)) {
                    contentScale = 1
                    contentOpacity = 1
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.43 * f) {
                    guard switchToken == token else { return }
                    switching = false
                    flushPending()
                }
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
        if p.to != tabs.tab { switchTab(to: p.to, origin: p.origin, duringDrag: true, animated: true) }
    }

    /// 单击标签：锚点用该标签在屏幕上的位置（水平=标签中心，垂直=靠底部）。
    private func tabAnchor(_ i: Int) -> UnitPoint {
        UnitPoint(x: (CGFloat(i) + 0.5) / 4, y: 0.92)
    }

    /// 主内容区左右滑：右滑回上一 tab（锚=右侧中间），左滑去下一 tab（锚=左侧中间）
    private var contentSwipe: some Gesture {
        DragGesture(minimumDistance: 60)
            .onEnded { v in
                let w = v.translation.width
                let h = v.translation.height
                guard abs(w) >= 120, abs(w) > abs(h) * 1.5 else { return }
                if w < 0 {
                    switchTab(to: tabs.tab + 1, origin: UnitPoint(x: 0, y: 0.5), duringDrag: false)
                } else {
                    switchTab(to: tabs.tab - 1, origin: UnitPoint(x: 1, y: 0.5), duringDrag: false)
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
            .padding(.bottom, 108)
            .allowsHitTesting(false)
    }

    private var toast: some View {
        Group {
            if let msg = store.toastMsg {
                Text(msg)
                    .font(.footnote)
                    .foregroundColor(.primary)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background {
                        ZStack {
                            Capsule().fill(store.pal.primary.opacity(max(store.pal.glass.tint, 0.14)))
                            Capsule().fill(LinearGradient(colors: [Color.white.opacity(store.pal.glass.top),
                                                                  Color.white.opacity(0)],
                                                          startPoint: .top, endPoint: .center))
                        }
                        .overlay {
                            Capsule().strokeBorder(Color.white.opacity(store.pal.glass.rim), lineWidth: 1)
                        }
                        .shadow(color: Color.black.opacity(store.pal.glass.shadow), radius: 14, x: 0, y: 6)
                    }
                    .padding(.bottom, 108)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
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

// MARK: - 玻璃标签栏（镜头 + 长按拖动）

struct GlassTabBar: View {
    @Environment(\.pal) private var pal
    @ObservedObject var tabs: TabState
    var reduceMotion: Bool
    /// 单击某个标签。
    var onTap: (Int) -> Void
    /// 拖动中镜头中心越过了某个标签。
    var onCross: (Int) -> Void
    /// 松手。
    var onDragEnd: () -> Void

    private let items: [(String, String)] = [
        ("题库", "books.vertical"),
        ("错题集", "exclamationmark.bubble"),
        ("记录", "chart.bar.xaxis"),
        ("设置", "gearshape"),
    ]
    private var count: CGFloat { CGFloat(items.count) }

    var body: some View {
        GeometryReader { g in
            let itemW = g.size.width / count
            let lensX = tabs.lensCenter * itemW
            ZStack(alignment: .topLeading) {
                row(highlight: false)
                    .frame(width: g.size.width, height: g.size.height)
                lens(itemW: itemW, lensX: lensX, size: g.size)
            }
            .overlay {
                TabGestureLayer(
                    onLongPressBegan: { p in longPressBegan(at: p, itemW: itemW) },
                    onLongPressChanged: { p in moveLens(to: p.x, itemW: itemW) },
                    onLongPressEnded: { _ in longPressEnded() },
                    onTap: { p in tap(at: p, itemW: itemW) }
                )
            }
            .onChange(of: tabs.tab) { _, newValue in
                guard !tabs.dragging else { return }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
                    tabs.lensCenter = CGFloat(newValue)
                }
            }
        }
        .frame(height: 48)
        .padding(6)
        .glassBar(26)
        .padding(.horizontal, 22)
        .padding(.bottom, 8)
    }

    /// 一行四个标签。highlight=true 是镜头里那份放大的、主题色的副本。
    private func row(highlight: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<items.count, id: \.self) { i in
                VStack(spacing: 3) {
                    Image(systemName: items[i].1)
                        .font(.system(size: 18, weight: .medium))
                    Text(items[i].0)
                        .font(.system(size: 10, weight: highlight ? .semibold : .medium))
                }
                .foregroundColor(highlight ? pal.primary : .secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// 镜头：玻璃本体 + 里面那份放大的标签内容。
    private func lens(itemW: CGFloat, lensX: CGFloat, size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let lensCenterX = lensX + itemW / 2
        return ZStack(alignment: .topLeading) {
            shape
                .fill(pal.primary.opacity(0.18))
                .overlay { GlassSheen(radius: 20, paused: reduceMotion) }
                .overlay {
                    shape.strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                        .modifier(GlassEdgeEffect(radius: 20, strength: 0.9))
                }
                .frame(width: itemW, height: size.height)
                .shadow(color: pal.primary.opacity(0.40), radius: 12, x: 0, y: 4)
                .offset(x: lensX)
                .scaleEffect(tabs.lensScale)
                .opacity(tabs.lensOpacity)

            row(highlight: true)
                .frame(width: size.width, height: size.height)
                .scaleEffect(1.12, anchor: UnitPoint(x: lensCenterX / max(size.width, 1), y: 0.5))
                // 整行往左挪一个镜头位置，窗口里才是对应那个标签（不挪的话永远露出第 1 个）
                .offset(x: -lensX)
                .frame(width: itemW, height: size.height, alignment: .leading)
                .clipShape(shape)
                .offset(x: lensX)
                .scaleEffect(tabs.lensScale)
                .opacity(tabs.lensOpacity)
        }
    }

    // MARK: - 手势状态机（由 TabGestureLayer 的 UIKit 识别器驱动）

    /// 按住约 0.2 秒没动 → 镜头从按点长出来，之后手指怎么动镜头都跟手。
    private func longPressBegan(at p: CGPoint, itemW: CGFloat) {
        tabs.dragging = true
        tabs.dragSpeed = 0
        tabs.lastX = p.x
        tabs.lastTime = 0
        tabs.lensCenter = centerFor(x: p.x, itemW: itemW)
        let idx = indexAt(x: p.x, itemW: itemW)
        tabs.lastIndex = idx
        // 镜头从按点长出：先无动画落到「小而透明」，下一拍再弹回正常尺寸
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            tabs.lensScale = 0.72
            tabs.lensOpacity = 0
        }
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) {
                tabs.lensScale = 1
                tabs.lensOpacity = 1
            }
        }
        haptic(.medium)
        if idx != tabs.tab { onCross(idx) }
    }

    /// 松手：镜头弹回当前选中的标签。
    private func longPressEnded() {
        tabs.dragging = false
        tabs.dragSpeed = 0
        tabs.lastTime = 0
        withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
            tabs.lensCenter = CGFloat(tabs.tab)
        }
        onDragEnd()
    }

    /// 单击：镜头滑到被点的标签，主界面以该标签位置为锚点切换。
    private func tap(at p: CGPoint, itemW: CGFloat) {
        let idx = indexAt(x: p.x, itemW: itemW)
        withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
            tabs.lensCenter = CGFloat(idx)
        }
        onTap(idx)
    }

    /// 镜头跟手；镜头中心越过哪个标签，主界面立刻切到那个（一次拖动可以连切多个）。
    private func moveLens(to x: CGFloat, itemW: CGFloat) {
        // 顺手记速度：转场时长按它压缩，滑得越快切得越快
        let now = ProcessInfo.processInfo.systemUptime
        if tabs.lastTime > 0 {
            let dt = now - tabs.lastTime
            if dt > 0.001 {
                let v = abs(x - tabs.lastX) / CGFloat(dt)
                tabs.dragSpeed = tabs.dragSpeed * 0.6 + v * 0.4
            }
        }
        tabs.lastX = x
        tabs.lastTime = now

        let c = centerFor(x: x, itemW: itemW)
        tabs.lensCenter = c
        let idx = min(items.count - 1, max(0, Int(floor(c + 0.5))))
        if idx != tabs.lastIndex {
            tabs.lastIndex = idx
            haptic(.light)
            if idx != tabs.tab { onCross(idx) }
        }
    }

    /// 手指 x → 镜头中心（标签序号，连续值），夹在两端之间。
    private func centerFor(x: CGFloat, itemW: CGFloat) -> CGFloat {
        guard itemW > 0 else { return tabs.lensCenter }
        let c = x / itemW - 0.5
        return min(CGFloat(items.count - 1), max(0, c))
    }

    /// 手指 x → 标签下标。
    private func indexAt(x: CGFloat, itemW: CGFloat) -> Int {
        guard itemW > 0 else { return 0 }
        return min(items.count - 1, max(0, Int(floor(x / itemW))))
    }

    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

// MARK: - 标签栏手势层

/// 标签栏的手势层。这里用 UIKit 识别器而不是 SwiftUI 手势：
/// SwiftUI 的 DragGesture 在手指完全不动时不一定立刻回调，靠它记按压起点会让
/// 「按住 0.2 秒」永远等不到判定；UILongPressGestureRecognizer 的
/// minimumPressDuration / allowableMovement 行为是确定的，按住、拖动、单击三种情况都能分开。
struct TabGestureLayer: UIViewRepresentable {
    /// 长按判定成功（镜头长出）。
    var onLongPressBegan: (CGPoint) -> Void
    /// 长按后的移动（镜头跟手）。
    var onLongPressChanged: (CGPoint) -> Void
    /// 长按结束 / 被系统取消（镜头弹回）。
    var onLongPressEnded: (CGPoint) -> Void
    /// 短按抬起（单击切换）。
    var onTap: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let longPress = UILongPressGestureRecognizer(target: context.coordinator,
                                                     action: #selector(Coordinator.longPress(_:)))
        longPress.minimumPressDuration = 0.2
        longPress.allowableMovement = 10
        view.addGestureRecognizer(longPress)
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.tap(_:)))
        // 长按一旦成立，单击必须失败；长按失败（0.2 秒内松手）才轮到单击
        tap.require(toFail: longPress)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject {
        var parent: TabGestureLayer
        /// 长按是否真的成立过：没成立就结束（失败）时不该触发「松手弹回」。
        private var began = false

        init(_ parent: TabGestureLayer) {
            self.parent = parent
        }

        @objc func longPress(_ g: UILongPressGestureRecognizer) {
            let p = g.location(in: g.view)
            switch g.state {
            case .began:
                began = true
                parent.onLongPressBegan(p)
            case .changed:
                guard began else { return }
                parent.onLongPressChanged(p)
            case .ended, .cancelled:
                guard began else { return }
                began = false
                parent.onLongPressEnded(p)
            default:
                // .failed / .possible：这次不算长按，什么都不做
                break
            }
        }

        @objc func tap(_ g: UITapGestureRecognizer) {
            guard g.state == .ended else { return }
            parent.onTap(g.location(in: g.view))
        }
    }
}
