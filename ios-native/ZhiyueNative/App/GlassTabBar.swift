import SwiftUI
import UIKit

/// 标签栏与主界面共用的状态。
///
/// 用引用类型而不是把 Int 传进 GlassTabBar：手势回调可能拿着旧的结构体副本，
/// 读 @Observable / @State 永远是最新值，读普通存储属性不是。
@MainActor
@Observable
final class TabState {
    /// 当前选中的标签。
    var tab: Int = 0
    /// 镜头中心，单位是「标签序号」：0 = 第 1 个标签正中，3 = 第 4 个标签正中。
    var lensCenter: CGFloat = 0
    /// 正在长按拖动（镜头跟手，不走弹性动画）。
    var dragging = false
    /// 镜头放大量：1 = 常态，长按拖动时放大。动画挂在视图上，改这里就弹。
    var lensScale: CGFloat = 1
    /// 拖动中镜头最近一次落在的标签，用来判断是否越界。
    @ObservationIgnored var lastIndex: Int = -1
    /// 拖动速度（点 / 秒，已做平滑）：滑得越快，转场越短。
    @ObservationIgnored var dragSpeed: CGFloat = 0
    /// 上一次移动采样的位置与时刻，用来算速度。
    @ObservationIgnored var lastX: CGFloat = 0
    @ObservationIgnored var lastTime: TimeInterval = 0
}

/// 玻璃标签栏：一块玻璃条 + 一枚可以长按拖动的「镜头」。
struct GlassTabBar: View {
    @Environment(\.pal) private var pal
    var tabs: TabState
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
            // 镜头不再放进 GlassEffectContainer：容器会把几块玻璃并进同一个渲染层，
            // 镜头自己的玻璃会盖在放大后的标签内容上面（内容直接消失）。
            ZStack(alignment: .topLeading) {
                row(highlight: false)
                    .frame(width: g.size.width, height: g.size.height)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                lens(itemW: itemW, lensX: lensX, size: g.size)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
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
                .foregroundStyle(highlight ? pal.primary : .secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// 镜头：透明玻璃块 + 里面那份放大的标签内容。
    ///
    /// 玻璃垫在内容的 `background` 上：这样放大后的标签一定画在玻璃上面，
    /// 不会被玻璃自己的渲染层盖掉。放大量由 `tabs.lensScale` 驱动，动画挂在视图上
    /// （`.animation(_:value:)`）——手势回调里「先无动画落到小尺寸、下一拍再弹回」的两段式
    /// 写法会被 SwiftUI 合并成一帧，长按时就只看得到镜头左右跟手、看不到放大。
    private func lens(itemW: CGFloat, lensX: CGFloat, size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let lensCenterX = lensX + itemW / 2
        return row(highlight: true)
            .frame(width: size.width, height: size.height)
            .scaleEffect(1.12, anchor: UnitPoint(x: lensCenterX / max(size.width, 1), y: 0.5))
            // 整行往左挪一个镜头位置，窗口里才是对应那个标签（不挪的话永远露出第 1 个）
            .offset(x: -lensX)
            .frame(width: itemW, height: size.height, alignment: .leading)
            .clipShape(shape)
            .background {
                // 玻璃块本体：regular 玻璃不染色，只折射背后的标签栏；边缘用渐变描边补出高光，
                // 再垫极淡一层白，免得透出背后页面的文字显得脏
                shape
                    .fill(Color.white.opacity(0.10))
                    .glassEffect(.regular, in: shape)
                    .overlay {
                        shape.strokeBorder(
                            LinearGradient(colors: [Color.white.opacity(0.95),
                                                    Color.white.opacity(0.12),
                                                    Color.white.opacity(0.62)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1.2)
                    }
                    .shadow(color: Color.black.opacity(0.16), radius: 10, x: 0, y: 4)
            }
            .offset(x: lensX)
            .scaleEffect(tabs.lensScale)
            .animation(.spring(response: 0.3, dampingFraction: 0.68), value: tabs.lensScale)
    }

    // MARK: - 手势状态机（由 TabGestureLayer 的 UIKit 识别器驱动）

    /// 按住约 0.2 秒没动 → 镜头在按点放大，之后手指怎么动镜头都跟手。
    private func longPressBegan(at p: CGPoint, itemW: CGFloat) {
        tabs.dragging = true
        tabs.dragSpeed = 0
        tabs.lastX = p.x
        tabs.lastTime = 0
        tabs.lensCenter = centerFor(x: p.x, itemW: itemW)
        let idx = indexAt(x: p.x, itemW: itemW)
        tabs.lastIndex = idx
        // 镜头放大：动画由视图上的 .animation(_:value:) 负责，这里只改值
        tabs.lensScale = 1.22
        haptic(.medium)
        if idx != tabs.tab { onCross(idx) }
    }

    /// 松手：镜头缩回原尺寸并弹回当前选中的标签。
    private func longPressEnded() {
        tabs.dragging = false
        tabs.dragSpeed = 0
        tabs.lastTime = 0
        tabs.lensScale = 1
        withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
            tabs.lensCenter = CGFloat(tabs.tab)
        }
        onDragEnd()
    }

    /// 单击：镜头滑到被点的标签，主界面朝对应方向推入滑动切换。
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

/// 标签栏的手势层。
///
/// 这里用 UIKit 识别器而不是 SwiftUI 手势：SwiftUI 的 DragGesture 在手指完全不动时不一定立刻回调，
/// 靠它记按压起点会让「按住 0.2 秒」永远等不到判定；UILongPressGestureRecognizer 的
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
        // 手指按住时难免晃一下：容差给宽一点，不然长按会失败、落到单击上，镜头就跳一下
        longPress.allowableMovement = 20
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
