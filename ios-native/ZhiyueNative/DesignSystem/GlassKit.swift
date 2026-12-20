//
//  GlassKit.swift
//  智阅题库 · 液态玻璃表面
//
//  表面一律走 iOS 26 官方 `glassEffect(_:in:)`：折射背后内容、高光、投影都由系统给，
//  不再手绘淡染 / 描边 / 边缘高光。主题色只通过 `Glass.tint` 传进去，取色永远来自环境里的 `pal`。
//  浅色深色由玻璃自己适配，淡染固定一档就够。
//

import SwiftUI

// MARK: - 玻璃卡片

/// 卡片玻璃。包一层 modifier 只是为了在 View 扩展里读到主题色，玻璃本体是官方 glassEffect。
/// 性能模式下退化成不透明表面 + 细描边：列表卡片多时不再每块都做玻璃折射。
private struct CardGlassEffect: ViewModifier {
    @Environment(\.pal) private var pal
    @Environment(\.performanceMode) private var perf
    var radius: CGFloat
    /// tinted：平面背景上玻璃没东西可折射，用更重一档的主题色把卡片托出来。
    var tinted: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if perf {
            content.background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(tinted ? pal.primary.opacity(0.14) : pal.surface)
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(pal.line.opacity(0.7), lineWidth: 0.5)
                    }
            }
        } else {
            content.glassEffect(tinted ? .regular.tint(pal.primary.opacity(0.28)) : .regular,
                                in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
}

extension View {
    /// 把视图放进一块液态玻璃卡片里。
    func glassCard(_ radius: CGFloat = 18, tinted: Bool = false) -> some View {
        modifier(CardGlassEffect(radius: radius, tinted: tinted))
    }
}

// MARK: - 玻璃浮层条（顶栏/底栏/工具条）

/// 悬浮玻璃条：压在内容上面，regular 玻璃会把滚到下面的内容糊掉，不会透出字。
private struct BarGlassEffect: ViewModifier {
    @Environment(\.pal) private var pal
    var radius: CGFloat

    func body(content: Content) -> some View {
        content.glassEffect(.regular.tint(pal.primary.opacity(0.10)),
                            in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

extension View {
    func glassBar(_ radius: CGFloat = 22) -> some View { modifier(BarGlassEffect(radius: radius)) }
}

// MARK: - 输入框玻璃底

/// 输入框的玻璃底：染成主题的次级表面色，和卡片拉开一档。
private struct FieldGlassEffect: ViewModifier {
    @Environment(\.pal) private var pal
    var radius: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .glassEffect(.regular.tint(pal.surface2),
                         in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

extension View {
    /// 输入框 / 文本框的玻璃底。
    func glassField(_ radius: CGFloat = 12) -> some View { modifier(FieldGlassEffect(radius: radius)) }
}

// MARK: - 按压回弹（Press swell）

/// 玻璃按压效果：按下微微收缩变暗，松手弹性回弹。
/// 只做手感、不垫玻璃：它常套在自带背景的按钮上（选项行、题号格），再垫一层会叠出两层玻璃。
struct GlassPressStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.spring(response: 0.32, dampingFraction: 0.58), value: configuration.isPressed)
    }
}

/// 主行动按钮（CTA）：主题色染过的玻璃胶囊 + 按压缩放。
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
            .glassEffect(prominent ? .regular.tint(pal.primary)
                                   : .regular.tint(pal.primary.opacity(0.14)),
                         in: Capsule())
            // 玻璃胶囊本身要整块可点：标签撑满整行时文字只占中间一段，
            // 不声明点击形状的话两端落在文字外面，按了没反应（要按中间才进得去）。
            .contentShape(Capsule())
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
            .glassEffect(.regular.tint(pal.primary.opacity(0.14)), in: Circle())
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(enabled ? 1 : 0.4)
            .animation(.spring(response: 0.3, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

// MARK: - 筛选胶囊 / 小标签

/// 科目筛选、工具切换用的胶囊：选中染主题色，未选中只留一层淡染。
struct GlassChip: View {
    @Environment(\.pal) private var pal
    @Environment(\.performanceMode) private var perf
    var text: String
    var on: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            if perf {
                label.background(Capsule().fill(on ? pal.primary : pal.primary.opacity(0.14)))
            } else {
                label.glassEffect(on ? .regular.tint(pal.primary)
                                     : .regular.tint(pal.primary.opacity(0.14)),
                                  in: Capsule())
            }
        }
        .buttonStyle(GlassPressStyle(scale: 0.92))
    }

    private var label: some View {
        Text(text)
            .font(.system(size: 12, weight: on ? .semibold : .medium))
            .foregroundColor(on ? .white : .secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
    }
}

/// 行内小标签的配色。
enum GlassTagTone {
    case plain, primary, ok, bad, warn
}

/// 行内小标签：plain 染主题填充色，其余染对应语义色。
struct GlassTag: View {
    @Environment(\.pal) private var pal
    @Environment(\.performanceMode) private var perf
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
        // 列表里一屏可能几十个小标签：性能模式下改用纯色胶囊，不再每个都叠一层玻璃。
        if perf {
            label.background(Capsule().fill(tone == .plain ? pal.fill : color.opacity(0.16)))
        } else {
            label.glassEffect(tone == .plain ? .clear.tint(pal.fill) : .clear.tint(color.opacity(0.22)),
                              in: Capsule())
        }
    }

    private var label: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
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

/// 主题色玻璃卡：整块染成主题色，里面的统计数字用白色。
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
            .glassEffect(.regular.tint(pal.primary),
                         in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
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
