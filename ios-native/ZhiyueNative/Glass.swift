//
//  Glass.swift
//  智阅题库 · 液态玻璃（Liquid Glass）视觉基建
//
//  约定：
//  · 卡片 / 玻璃条 / 胶囊 / 标签栏镜头 / 聊天气泡都不垫材质：材质在浅色下会在玻璃下面垫一层发白的底，
//    玻璃看起来像贴在白板上。纯主题淡染 + 顶部高光 + 边缘描边，背后的流动背景才看得见。
//  · 只有顶端玻璃条用材质模糊：内容滚到下面会被模糊，不会透出字。
//  · 边缘高光走 Metal（LiquidGlass.metal），着色器缺席时自动退回纯 SwiftUI 画法。
//

import SwiftUI
import UIKit

// MARK: - 玻璃参数（对应效果稿的 --tint / --rim / --rim2 / --top / --shadow）

struct GlassToken {
    var tint: Double
    var rim: Double
    var rim2: Double
    var top: Double
    var shadow: Double
}

extension Palette {
    /// 「再通透一点」的一档：浅色淡染 9%、深色 20%。
    var glass: GlassToken {
        dark ? GlassToken(tint: 0.20, rim: 0.30, rim2: 0.14, top: 0.05, shadow: 0.30)
             : GlassToken(tint: 0.09, rim: 0.55, rim2: 0.22, top: 0.12, shadow: 0.07)
    }
}

// MARK: - Metal 着色器入口

enum GlassShader {
    /// 运行时确认着色器真的编进了包（default.metallib 里查得到函数名），
    /// 否则所有 Metal 效果退回纯 SwiftUI 画法，界面不会缺块也不会崩。
    static let ready: Bool = {
        guard let url = Bundle.main.url(forResource: "default", withExtension: "metallib"),
              let data = try? Data(contentsOf: url) else { return false }
        for name in ["glassEdge", "glassSheen"] {
            if data.range(of: Data(name.utf8)) == nil { return false }
        }
        return true
    }()
}

/// 卡片 / 玻璃条的边缘高光：上亮下暗 + 左上闪光 + 轻微色散。
struct GlassEdgeEffect: ViewModifier {
    var radius: CGFloat
    var strength: CGFloat = 1

    func body(content: Content) -> some View {
        if GlassShader.ready {
            content.colorEffect(ShaderLibrary.default.glassEdge(.boundingRect,
                                                                .float(radius),
                                                                .float(strength)))
        } else {
            content
        }
    }
}

/// 玻璃表面流动的柔光带（只用在标签栏镜头上，面积小）。
struct GlassSheenEffect: ViewModifier {
    var time: TimeInterval
    var strength: CGFloat = 1

    func body(content: Content) -> some View {
        if GlassShader.ready {
            content.colorEffect(ShaderLibrary.default.glassSheen(.boundingRect,
                                                                .float(time),
                                                                .float(strength)))
        } else {
            content
        }
    }
}

/// 镜头表面：顶部高光 + 缓慢横扫的柔光带。
struct GlassSheen: View {
    var radius: CGFloat
    var strength: CGFloat = 1
    var paused: Bool = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused)) { tl in
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.white.opacity(0.16))
                .modifier(GlassSheenEffect(time: tl.date.timeIntervalSinceReferenceDate,
                                           strength: strength))
        }
    }
}

// MARK: - 玻璃卡片

/// 通用玻璃背景：主题淡染 + 顶部高光 + Metal 边缘 + 柔和投影。
struct GlassBackground: ViewModifier {
    @Environment(\.pal) private var pal
    var radius: CGFloat = 18
    /// tinted：平面背景上用更重一档的主题色淡染
    var tinted: Bool = false

    func body(content: Content) -> some View {
        let t = pal.glass
        return content.background {
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(pal.primary.opacity(tinted ? max(t.tint, 0.14) : t.tint))
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white.opacity(t.top), Color.white.opacity(0)],
                                         startPoint: .top, endPoint: .center))
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(t.rim), lineWidth: 1)
                    .modifier(GlassEdgeEffect(radius: radius))
            }
            .shadow(color: Color.black.opacity(t.shadow), radius: 14, x: 0, y: 6)
        }
    }
}

extension View {
    /// 把视图放进一块液态玻璃卡片里。
    func glassCard(_ radius: CGFloat = 18, tinted: Bool = false) -> some View {
        modifier(GlassBackground(radius: radius, tinted: tinted))
    }
}

// MARK: - 按压回弹（Press swell）

/// 玻璃按压效果：按下微微收缩变暗，松手弹性回弹（GlassButton 的 swell 等价物）。
struct GlassPressStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.spring(response: 0.32, dampingFraction: 0.58), value: configuration.isPressed)
    }
}

/// 主行动按钮（CTA）：主题渐变胶囊 + 顶部高光 + 按压缩放。
struct GlassCTAStyle: ButtonStyle {
    @Environment(\.pal) private var pal
    @Environment(\.isEnabled) private var enabled
    var prominent: Bool = true
    /// 小号：工具条 / 判分卡 / 同步按钮用。
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
            .foregroundColor(prominent ? .white : pal.primary)
            .padding(.horizontal, compact ? 12 : 20)
            .padding(.vertical, compact ? 7 : 11)
            .background {
                if prominent {
                    Capsule()
                        .fill(LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay {
                            Capsule().strokeBorder(Color.white.opacity(0.5), lineWidth: 1)
                                .modifier(GlassEdgeEffect(radius: 999, strength: 0.8))
                        }
                        .overlay {
                            Capsule().fill(LinearGradient(colors: [Color.white.opacity(0.24), Color.white.opacity(0)],
                                                          startPoint: .top, endPoint: .center))
                        }
                        .overlay {
                            Capsule().fill(Color.black.opacity(configuration.isPressed ? 0.12 : 0))
                        }
                        .shadow(color: pal.primary.opacity(configuration.isPressed ? 0.22 : 0.42),
                                radius: configuration.isPressed ? 5 : 12,
                                x: 0, y: configuration.isPressed ? 2 : 6)
                } else {
                    Capsule().fill(pal.primary.opacity(0.10))
                        .overlay {
                            Capsule().strokeBorder(pal.primary.opacity(0.35), lineWidth: 1)
                        }
                        .overlay {
                            Capsule().fill(Color.black.opacity(configuration.isPressed ? 0.06 : 0))
                        }
                }
            }
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(enabled ? 1 : 0.45)
            .animation(.spring(response: 0.3, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

/// 小圆形玻璃按钮（工具条/悬浮动作用）。
struct GlassCircleButtonStyle: ButtonStyle {
    @Environment(\.pal) private var pal
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Circle().fill(pal.primary.opacity(0.10))
                    .overlay {
                        Circle().strokeBorder(Color.white.opacity(pal.dark ? 0.35 : 0.65), lineWidth: 1)
                            .modifier(GlassEdgeEffect(radius: 999, strength: 0.8))
                    }
                    .shadow(color: Color.black.opacity(pal.dark ? 0.35 : 0.12), radius: 8, x: 0, y: 3)
            }
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(enabled ? 1 : 0.4)
            .animation(.spring(response: 0.3, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

// MARK: - 玻璃浮层条（顶栏/底栏/工具条）

/// 悬浮玻璃条背景：圆角 + 主题淡染 + 高光描边，用于 Quiz 顶栏/底栏、手写工具条等。
struct GlassBar: ViewModifier {
    @Environment(\.pal) private var pal
    var radius: CGFloat = 22

    func body(content: Content) -> some View {
        let t = pal.glass
        return content.background {
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(pal.primary.opacity(max(t.tint, 0.10)))
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white.opacity(t.top), Color.white.opacity(0)],
                                         startPoint: .top, endPoint: .center))
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(t.rim), lineWidth: 1)
                    .modifier(GlassEdgeEffect(radius: radius))
            }
            .shadow(color: Color.black.opacity(t.shadow), radius: 16, x: 0, y: 6)
        }
    }
}

extension View {
    func glassBar(_ radius: CGFloat = 22) -> some View { modifier(GlassBar(radius: radius)) }
}

// MARK: - 筛选胶囊 / 小标签

/// 科目筛选、工具切换用的胶囊：选中走主题渐变，未选中走玻璃淡染。
struct GlassChip: View {
    @Environment(\.pal) private var pal
    var text: String
    var on: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 12, weight: on ? .semibold : .medium))
                .foregroundColor(on ? .white : .secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background {
                    if on {
                        Capsule().fill(LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                    } else {
                        Capsule().fill(pal.primary.opacity(0.10))
                    }
                }
                .overlay { Capsule().strokeBorder(Color.white.opacity(on ? 0.42 : 0.18), lineWidth: 1) }
                .shadow(color: on ? pal.primary.opacity(0.42) : Color.clear, radius: 7, x: 0, y: 3)
        }
        .buttonStyle(GlassPressStyle(scale: 0.92))
    }
}

/// 行内小标签的配色。
enum GlassTagTone {
    case plain, primary, ok, bad, warn
}

/// 行内小标签：plain 走中性填充，其余走对应语义色的淡染。
struct GlassTag: View {
    @Environment(\.pal) private var pal
    var text: String
    var tone: GlassTagTone = .plain

    private var color: Color {
        switch tone {
        case .plain: return Color.secondary
        case .primary: return pal.primary
        case .ok: return pal.ok
        case .bad: return pal.bad
        case .warn: return pal.warn
        }
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tone == .plain ? pal.fill : color.opacity(0.13)))
    }
}

// MARK: - 得分环 / 进度条

/// 得分环：渐变弧 + 中间百分比。
struct GlassRing: View {
    @Environment(\.pal) private var pal
    var pct: Double
    var size: CGFloat = 46

    var body: some View {
        let p = min(1, max(0, pct))
        return ZStack {
            Circle()
                .stroke(pal.primary.opacity(0.16), lineWidth: 5)
            Circle()
                .trim(from: 0, to: p)
                .stroke(LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(String(format: "%.0f", p * 100))
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(pal.primary)
        }
        .frame(width: size, height: size)
    }
}

/// 细进度条：渐变填充 + 圆角。
struct GlassProgressBar: View {
    @Environment(\.pal) private var pal
    var value: Double
    var total: Double

    var body: some View {
        let p = total > 0 ? min(1, max(0, value / total)) : 0
        return GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(pal.fill)
                Capsule()
                    .fill(LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, g.size.width * CGFloat(p)))
            }
        }
        .frame(height: 5)
    }
}

// MARK: - 渐变统计卡（首页 / 成绩单）

/// 主题渐变卡：顶部高光 + Metal 边缘 + 主题色投影。
struct GlassHero<Content: View>: View {
    @Environment(\.pal) private var pal
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0)],
                                                 startPoint: .top, endPoint: .center))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                            .modifier(GlassEdgeEffect(radius: 18, strength: 0.9))
                    }
                    .shadow(color: pal.gradEnd.opacity(0.42), radius: 16, x: 0, y: 8)
            }
    }
}

// MARK: - 输入框玻璃底

struct GlassField: ViewModifier {
    @Environment(\.pal) private var pal
    var radius: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(pal.surface2, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(pal.line, lineWidth: 1)
            }
    }
}

extension View {
    /// 输入框 / 文本框的玻璃底。
    func glassField(_ radius: CGFloat = 12) -> some View { modifier(GlassField(radius: radius)) }
}

// MARK: - 设置页的玻璃分组

/// 一组玻璃行：标题 + 卡片。
struct GlassGroup<Content: View>: View {
    var title: String
    private let content: () -> Content

    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundColor(.secondary)
                .padding(.leading, 4)
            VStack(spacing: 0) { content() }
                .glassCard(16)
        }
    }
}

/// 行：左边标签，右边控件；divider=false 时不画底部分隔线（用在组的最后一行）。
struct GlassRow<Trailing: View>: View {
    @Environment(\.pal) private var pal
    var label: String
    var divider: Bool
    private let trailing: () -> Trailing

    init(label: String, divider: Bool = true, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.label = label
        self.divider = divider
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.subheadline)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .overlay(alignment: .bottom) {
            if divider {
                Rectangle()
                    .fill(pal.line.opacity(0.7))
                    .frame(height: 0.5)
                    .padding(.leading, 14)
            }
        }
    }
}

/// 开关行。
struct GlassToggleRow: View {
    var label: String
    @Binding var isOn: Bool
    var divider: Bool = true

    var body: some View {
        GlassRow(label: label, divider: divider) {
            Toggle("", isOn: $isOn).labelsHidden()
        }
    }
}

/// 只读文本行。
struct GlassValueRow: View {
    var label: String
    var value: String
    var divider: Bool = true

    var body: some View {
        GlassRow(label: label, divider: divider) {
            Text(value)
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }
}

/// 整行自定义内容（输入框、说明文字等）。
struct GlassBlock<Content: View>: View {
    @Environment(\.pal) private var pal
    var divider: Bool
    private let content: () -> Content

    init(divider: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.divider = divider
        self.content = content
    }

    var body: some View {
        content()
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .overlay(alignment: .bottom) {
                if divider {
                    Rectangle()
                        .fill(pal.line.opacity(0.7))
                        .frame(height: 0.5)
                        .padding(.leading, 14)
                }
            }
    }
}

// MARK: - 顶端液态玻璃条

/// 顶栏宿主：玻璃条从呈现层顶边（整屏页 = 屏幕顶，sheet = sheet 顶）一直盖到内容视图的顶边。
///
/// 高度取系统实际把内容压下去的安全区高度（状态栏 + 导航栏 + 大标题），不写死 44 / 50：
/// 导航栏高度各机型、各方向都不一样（iPad 竖屏实测 50pt），写死就会在玻璃条下面露一条白底。
/// 内容滚动、大标题收起时这个高度跟着变，玻璃条自动收短。
struct TopGlassBarHost: View {
    var body: some View {
        GeometryReader { g in
            let h = max(0, g.safeAreaInsets.top)
            ZStack(alignment: .top) {
                Color.clear
                TopGlassBar()
                    .frame(width: g.size.width, height: h)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .top)
            // 往上吃进安全区：顶边对到呈现层顶边
            .ignoresSafeArea(edges: .top)
        }
    }
}

/// 顶栏玻璃本体：材质模糊 + 主题淡染 + 底边高光线。尺寸由宿主给定。
struct TopGlassBar: View {
    @Environment(\.pal) private var pal

    var body: some View {
        let t = pal.glass
        ZStack(alignment: .bottom) {
            Rectangle()
                .fill(.ultraThinMaterial)
            Rectangle()
                .fill(pal.primary.opacity(max(t.tint, 0.18)))
            Rectangle()
                .fill(Color.white.opacity(t.rim))
                .frame(height: 1)
        }
    }
}

// MARK: - 主题色渐变文字

extension View {
    /// 标题类文字用主题渐变填充（pal 由调用处环境注入）。
    func glassTitle(_ pal: Palette, size: CGFloat = 26, weight: Font.Weight = .bold) -> some View {
        self
            .font(.system(size: size, weight: weight, design: .rounded))
            .foregroundStyle(LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                            startPoint: .leading, endPoint: .trailing))
    }
}
