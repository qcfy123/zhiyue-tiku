//
//  Glass.swift
//  智阅题库 · 液态玻璃（Liquid Glass）视觉基建
//
//  视觉语言参照 https://liquidglass.onemorethink.dev/docs ：
//  玻璃材质承载控件、边缘高光描边、按压缩放 swell、弹性动画、
//  标签选中镜头滑动。用 SwiftUI 材质 + 渐变描边在 iOS 16 上等价实现。
//

import SwiftUI

// MARK: - 玻璃卡片

/// 通用玻璃背景：材质 + 上亮下暗的边缘高光 + 柔和投影。
struct GlassBackground: ViewModifier {
    @Environment(\.pal) private var pal
    var radius: CGFloat = 18
    /// tinted：平面背景上用主题色淡染代替纯材质（参照 docs：clear glass 需要背后有内容可弯折）
    var tinted: Bool = false

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(tinted
                          ? AnyShapeStyle(pal.primary.opacity(pal.dark ? 0.30 : 0.14))
                          : AnyShapeStyle(.ultraThinMaterial))
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(LinearGradient(
                                colors: [Color.white.opacity(pal.dark ? 0.07 : 0.16), .clear],
                                startPoint: .top, endPoint: .center))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(pal.dark ? 0.38 : 0.70),
                                        Color.white.opacity(0.06),
                                        Color.white.opacity(pal.dark ? 0.18 : 0.30),
                                    ],
                                    startPoint: .topLeading, endPoint: .bottomTrailing),
                                lineWidth: 1)
                    }
                    .shadow(color: Color.black.opacity(pal.dark ? 0.40 : 0.10), radius: 12, x: 0, y: 5)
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
    var prominent: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundColor(prominent ? .white : pal.primary)
            .padding(.horizontal, 20)
            .padding(.vertical, 11)
            .background {
                if prominent {
                    Capsule()
                        .fill(LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay {
                            Capsule().strokeBorder(
                                LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.08)],
                                               startPoint: .top, endPoint: .bottom), lineWidth: 1)
                        }
                        .overlay {
                            Capsule().fill(Color.black.opacity(configuration.isPressed ? 0.12 : 0))
                        }
                        .shadow(color: pal.primary.opacity(configuration.isPressed ? 0.22 : 0.42),
                                radius: configuration.isPressed ? 5 : 12,
                                x: 0, y: configuration.isPressed ? 2 : 6)
                } else {
                    Capsule().fill(.ultraThinMaterial)
                        .overlay { Capsule().strokeBorder(pal.primary.opacity(0.35), lineWidth: 1) }
                }
            }
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

/// 小圆形玻璃按钮（工具条/悬浮动作用）。
struct GlassCircleButtonStyle: ButtonStyle {
    @Environment(\.pal) private var pal

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Circle().fill(.ultraThinMaterial)
                    .overlay {
                        Circle().strokeBorder(
                            LinearGradient(colors: [Color.white.opacity(pal.dark ? 0.35 : 0.65), Color.white.opacity(0.08)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    }
                    .shadow(color: Color.black.opacity(pal.dark ? 0.35 : 0.12), radius: 8, x: 0, y: 3)
            }
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

// MARK: - 玻璃浮层条（顶栏/底栏/工具条）

/// 悬浮玻璃条背景：材质 + 圆角 + 高光描边，用于 Quiz 顶栏/底栏、手写工具条等。
struct GlassBar: ViewModifier {
    @Environment(\.pal) private var pal
    var radius: CGFloat = 22

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(colors: [Color.white.opacity(pal.dark ? 0.30 : 0.60), Color.white.opacity(0.06)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    }
                    .shadow(color: Color.black.opacity(pal.dark ? 0.35 : 0.12), radius: 14, x: 0, y: 6)
            }
    }
}

extension View {
    func glassBar(_ radius: CGFloat = 22) -> some View { modifier(GlassBar(radius: radius)) }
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
