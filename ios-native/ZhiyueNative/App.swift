import SwiftUI
import UIKit

@main
struct ZhiyueNativeApp: App {
    @StateObject private var store = Store()
    /// ⑫ 启动界面（书翻页动画），约 2 秒后自动淡出。
    @State private var showSplash = true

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
/// 手势闭包可能拿着旧的结构体副本，读 @Published / @State 永远是最新值，读普通存储属性不是。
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
    // ── Toast：页面朝它倾身 + 涟漪 ──
    @State private var lean = false
    @State private var rippleScale: CGFloat = 0.4
    @State private var rippleAlpha: Double = 0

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
            .padding(.bottom, 76)
            .environment(\.flowBG, store.settings.flowBackground)
            .scaleEffect(lean ? 0.988 : contentScale, anchor: anchor)
            .offset(y: lean ? -6 : 0)
            .opacity(contentOpacity)
            .contentShape(Rectangle())
            .gesture(contentSwipe)

            GlassTabBar(tabs: tabs,
                        reduceMotion: store.settings.reduceMotion,
                        onTap: { i in
                            switchTab(to: i, origin: tabAnchor(i), duringDrag: false)
                        },
                        onCross: { i in
                            switchTab(to: i, origin: nil, duringDrag: true)
                        },
                        onDragEnd: { flushPending() })

            ripple
            toast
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
            .opacity(tabs.tab == i ? 1 : 0)
            .allowsHitTesting(tabs.tab == i)
            .zIndex(tabs.tab == i ? 1 : 0)
    }

    /// 两阶段转场：缩到锚点 → 换内容 → 从锚点弹回。iOS 无 withAnimation completion，用延时串联。
    /// 拖动中一次可以连切多个：转场进行时把新目标存进 pending，结束后立刻接着切。
    private func switchTab(to newTab: Int, origin: UnitPoint?, duringDrag: Bool) {
        guard (0...3).contains(newTab) else { return }
        let cur = tabs.tab
        if newTab == cur && pending == nil { return }
        let dir = newTab > cur ? 1 : -1
        // 拖动 / 内容区滑动：朝滑动方向的中点缩（往右切 → 右中点，往左切 → 左中点）
        let org = origin ?? (dir > 0 ? UnitPoint(x: 1, y: 0.5) : UnitPoint(x: 0, y: 0.5))
        if switching {
            pending = PendingSwitch(to: newTab, origin: org)
            return
        }
        if store.settings.reduceMotion {
            tabs.tab = newTab
            return
        }
        switching = true
        anchor = org
        withAnimation(.easeIn(duration: 0.22)) {
            contentScale = 0.05
            contentOpacity = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.225) {
            tabs.tab = newTab
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.44, dampingFraction: 0.78)) {
                    contentScale = 1
                    contentOpacity = 1
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.43) {
                    switching = false
                    flushPending()
                }
            }
        }
    }

    private func flushPending() {
        guard let p = pending else { return }
        pending = nil
        if p.to != tabs.tab { switchTab(to: p.to, origin: p.origin, duringDrag: true) }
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
                            Capsule().fill(.ultraThinMaterial)
                            Capsule().fill(store.pal.primary.opacity(store.pal.glass.tint))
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

    /// 一次按压的现场：起点、是否已判定长按、是否已经移动过（移动过就不算单击）。
    @State private var press: Press? = nil

    private struct Press {
        var id = UUID()
        var x0: CGFloat = 0
        var y0: CGFloat = 0
        var itemW: CGFloat = 1
        var active = false
        var moved = false
    }

    var body: some View {
        GeometryReader { g in
            let itemW = g.size.width / count
            let lensX = tabs.lensCenter * itemW
            ZStack(alignment: .topLeading) {
                row(highlight: false)
                    .frame(width: g.size.width, height: g.size.height)
                lens(itemW: itemW, lensX: lensX, size: g.size)
            }
            .coordinateSpace(name: "glassbar")
            .gesture(barGesture(itemW: itemW))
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

    /// 镜头：玻璃本体 + 里面那份放大的标签内容（走 Metal 折射）。
    private func lens(itemW: CGFloat, lensX: CGFloat, size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let lensCenterX = lensX + itemW / 2
        return ZStack(alignment: .topLeading) {
            shape
                .fill(.ultraThinMaterial)
                .overlay { shape.fill(pal.primary.opacity(0.18)) }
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
                .frame(width: itemW, height: size.height, alignment: .leading)
                .clipShape(shape)
                .modifier(LiquidLensEffect(strength: 0.55))
                .offset(x: lensX)
                .scaleEffect(tabs.lensScale)
                .opacity(tabs.lensOpacity)
        }
    }

    // MARK: - 手势状态机

    private func barGesture(itemW: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("glassbar"))
            .onChanged { v in onChanged(v, itemW: itemW) }
            .onEnded { v in onEnded(v, itemW: itemW) }
    }

    private func onChanged(_ v: DragGesture.Value, itemW: CGFloat) {
        // 上一次按压被系统取消、没走 onEnded：起点对不上就丢掉残留状态，当成新的按压
        if let old = press,
           abs(v.startLocation.x - old.x0) > 1 || abs(v.startLocation.y - old.y0) > 1 {
            press = nil
        }
        guard var p = press else {
            var fresh = Press()
            fresh.x0 = v.startLocation.x
            fresh.y0 = v.startLocation.y
            fresh.itemW = itemW
            press = fresh
            scheduleLongPress(fresh.id)
            return
        }
        let dx = abs(v.location.x - p.x0)
        let dy = abs(v.location.y - p.y0)
        // 长按判定完成前手指就动了 → 这次不算长按（多半是想滑动或误触）
        if !p.active && !p.moved && (dx > 8 || dy > 8) {
            p.moved = true
            press = p
        }
        if p.active {
            moveLens(to: v.location.x, itemW: p.itemW)
        }
    }

    private func onEnded(_ v: DragGesture.Value, itemW: CGFloat) {
        guard let p = press else { return }
        press = nil
        if p.active {
            // 松手：镜头弹回当前选中的标签
            tabs.dragging = false
            withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
                tabs.lensCenter = CGFloat(tabs.tab)
            }
            onDragEnd()
        } else if !p.moved {
            let idx = indexAt(x: v.location.x, itemW: itemW)
            withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
                tabs.lensCenter = CGFloat(idx)
            }
            onTap(idx)
        }
    }

    /// 按住约 0.2 秒没动 → 镜头从按点长出来，之后手指怎么动镜头都跟手。
    private func scheduleLongPress(_ id: UUID) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            guard var p = press, p.id == id, !p.moved, !p.active else { return }
            p.active = true
            press = p
            tabs.dragging = true
            tabs.lensCenter = centerFor(x: p.x0, itemW: p.itemW)
            let idx = indexAt(x: p.x0, itemW: p.itemW)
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
    }

    /// 镜头跟手；镜头中心越过哪个标签，主界面立刻切到那个（一次拖动可以连切多个）。
    private func moveLens(to x: CGFloat, itemW: CGFloat) {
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
