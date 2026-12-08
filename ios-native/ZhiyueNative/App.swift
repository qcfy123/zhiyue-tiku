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

struct RootView: View {
    @EnvironmentObject var store: Store
    @State private var tab = 0
    // ── ① 缩放转场状态：内容先向锚点缩小，再从锚点放大加载新界面 ──
    @State private var contentScale: CGFloat = 1
    @State private var contentOpacity: Double = 1
    @State private var anchor: UnitPoint = .center
    @State private var switching = false

    var body: some View {
        ZStack(alignment: .bottom) {
            store.pal.bg.ignoresSafeArea()

            // 四个主界面常驻（隐藏但保活），NavigationStack 状态不丢
            ZStack {
                tabView(0) { HomeView() }
                tabView(1) { WrongBookView() }
                tabView(2) { RecordsView() }
                tabView(3) { SettingsView() }
            }
            .padding(.bottom, 76)
            .scaleEffect(contentScale, anchor: anchor)
            .opacity(contentOpacity)
            .contentShape(Rectangle())
            .gesture(contentSwipe)

            GlassTabBar(current: tab) { target, anchorPoint in
                switchTab(to: target, anchor: anchorPoint)
            }

            // 玻璃 toast
            if let msg = store.toastMsg {
                Text(msg)
                    .font(.footnote)
                    .foregroundColor(.primary)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(
                            LinearGradient(colors: [Color.white.opacity(0.5), Color.white.opacity(0.08)],
                                           startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    }
                    .shadow(color: Color.black.opacity(0.18), radius: 12, y: 5)
                    .padding(.bottom, 108)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }

    @ViewBuilder
    private func tabView<V: View>(_ i: Int, @ViewBuilder _ v: () -> V) -> some View {
        v()
            .opacity(tab == i ? 1 : 0)
            .allowsHitTesting(tab == i)
            .zIndex(tab == i ? 1 : 0)
    }

    /// 两阶段转场：缩到锚点 → 换内容 → 从锚点弹回。iOS 16 无 withAnimation completion，用延时串联。
    private func switchTab(to newTab: Int, anchor anchorPoint: UnitPoint) {
        guard !switching, newTab != tab, (0...3).contains(newTab) else { return }
        switching = true
        anchor = anchorPoint
        withAnimation(.easeIn(duration: 0.22)) {
            contentScale = 0.05
            contentOpacity = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.23) {
            tab = newTab
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                    contentScale = 1
                    contentOpacity = 1
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.46) {
                    switching = false
                }
            }
        }
    }

    /// 主内容区左右滑：右滑回上一 tab（锚=右侧中间），左滑去下一 tab（锚=左侧中间）
    private var contentSwipe: some Gesture {
        DragGesture(minimumDistance: 60)
            .onEnded { v in
                let w = v.translation.width
                let h = v.translation.height
                guard abs(w) >= 120, abs(w) > abs(h) * 1.5 else { return }
                if w < 0 {
                    switchTab(to: tab + 1, anchor: UnitPoint(x: 0, y: 0.5))
                } else {
                    switchTab(to: tab - 1, anchor: UnitPoint(x: 1, y: 0.5))
                }
            }
    }
}

// MARK: - 玻璃标签栏（镜头滑块 + 长按滑动选择）

struct GlassTabBar: View {
    @Environment(\.pal) private var pal
    var current: Int
    /// 选中回调：目标 tab + 缩放锚点（该标签在屏幕上的位置）
    var onSelect: (Int, UnitPoint) -> Void

    @Namespace private var lens
    @State private var longTarget: Int? = nil
    @State private var barWidth: CGFloat = 0

    private let items: [(String, String)] = [
        ("题库", "books.vertical"),
        ("错题集", "exclamationmark.bubble"),
        ("记录", "chart.bar.xaxis"),
        ("设置", "gearshape"),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<items.count, id: \.self) { i in
                tabItem(i)
            }
        }
        .padding(6)
        .glassBar(26)
        .padding(.horizontal, 22)
        .padding(.bottom, 8)
        .coordinateSpace(name: "glassbar")
        .background(GeometryReader { g in
            Color.clear.onAppear { barWidth = g.size.width }
        })
    }

    private func tabItem(_ i: Int) -> some View {
        let selected = current == i
        let longHover = longTarget == i
        return Button {
            onSelect(i, anchorFor(i))
        } label: {
            VStack(spacing: 3) {
                Image(systemName: items[i].1)
                    .font(.system(size: 18, weight: .medium))
                Text(items[i].0)
                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .foregroundColor(selected ? .white : (longHover ? pal.primary : .secondary))
            .background {
                if selected {
                    Capsule()
                        .fill(LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay {
                            Capsule().strokeBorder(
                                LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.1)],
                                               startPoint: .top, endPoint: .bottom), lineWidth: 1)
                        }
                        .shadow(color: pal.primary.opacity(0.45), radius: 8, y: 3)
                        .matchedGeometryEffect(id: "lens", in: lens)
                } else if longHover {
                    Capsule().fill(pal.primary.opacity(0.14))
                }
            }
            .scaleEffect(longHover ? 1.12 : 1)
            .animation(.spring(response: 0.34, dampingFraction: 0.7), value: longHover)
        }
        .buttonStyle(GlassPressStyle(scale: 0.9))
        .gesture(longPressSlide(i))
    }

    /// 长按 0.25s 后滑动选择：拖动经过哪个标签就高亮哪个，松手切换
    private func longPressSlide(_ i: Int) -> some Gesture {
        LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("glassbar")))
            .onChanged { value in
                switch value {
                case .second(true, let drag?):
                    longTarget = tabIndex(at: drag.location.x)
                default:
                    break
                }
            }
            .onEnded { value in
                defer { longTarget = nil }
                if case .second(true, let drag?) = value {
                    let t = tabIndex(at: drag.location.x)
                    onSelect(t, anchorFor(t))
                }
            }
    }

    private func tabIndex(at x: CGFloat) -> Int {
        let w = barWidth > 0 ? barWidth : UIScreen.main.bounds.width - 56
        return min(items.count - 1, max(0, Int(x / (w / CGFloat(items.count)))))
    }

    /// 标签在内容坐标系里的锚点：水平=标签中心，垂直=靠底部
    private func anchorFor(_ i: Int) -> UnitPoint {
        UnitPoint(x: (CGFloat(i) + 0.5) / CGFloat(items.count), y: 0.92)
    }
}
