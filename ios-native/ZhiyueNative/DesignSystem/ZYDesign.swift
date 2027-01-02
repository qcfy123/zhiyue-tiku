import SwiftUI

// MARK: - 智阅定制设计系统（1.7.0 "纸墨" 视觉语言）
//
// 设计取向：去掉玻璃材质与实时模糊，改用「纸面 + 墨色」的平面层级：
//   - 纸面底（pal.bg）→ 卡片（pal.surface + 1px 描边）→ 强调块（主题色实底）
//   - 标题用衬线体增强「书卷」识别，正文用系统字体保证长阅读清晰，数字用等宽数字
//   - 不用阴影堆叠与大圆角胶囊；层级靠对比、留白与字重
//   - 所有交互控件 ≥ 44pt 触控区，状态不只用颜色表达（配图标/文字）
// 主题仍遵循 12 套 pal（网页版同步的 theme 字段不变）。

enum ZY {
    static let radius: CGFloat = 16
    static let radiusSmall: CGFloat = 10
    static let pad: CGFloat = 16
    static let gap: CGFloat = 12
    static let minTouch: CGFloat = 44

    /// 页面标题：衬线、粗体，带书卷气。
    static let pageTitle: Font = .system(.title2, design: .serif).weight(.bold)
    static let sectionTitle: Font = .system(.headline, design: .serif).weight(.semibold)
    /// 卡片主标题
    static let cardTitle: Font = .system(.headline, design: .default).weight(.semibold)
    static let body: Font = .system(.subheadline, design: .default)
    static let caption: Font = .system(.caption, design: .default)
    /// 大数字：等宽数字避免跳宽
    static let heroNumber: Font = .system(.largeTitle, design: .serif).weight(.bold).monospacedDigit()
    static let statNumber: Font = .system(.title2, design: .rounded).weight(.bold).monospacedDigit()
}

enum ZYTone {
    case accent, ok, bad, warn, neutral

    func color(_ pal: Palette) -> Color {
        switch self {
        case .accent: return pal.primary
        case .ok: return pal.ok
        case .bad: return pal.bad
        case .warn: return pal.warn
        case .neutral: return pal.gradStart
        }
    }

    func icon(_ pal: Palette) -> String {
        switch self {
        case .accent: return "sparkles"
        case .ok: return "checkmark.circle.fill"
        case .bad: return "xmark.octagon.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .neutral: return "circle.fill"
        }
    }
}

// MARK: - 表面与布局

private struct ZYCardModifier: ViewModifier {
    @Environment(\.pal) private var pal
    var radius: CGFloat = ZY.radius
    var emphasized = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(pal.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(emphasized ? pal.primary.opacity(0.45) : pal.line,
                                  lineWidth: emphasized ? 1.2 : 0.8)
            )
    }
}

private struct ZYScreenModifier: ViewModifier {
    @Environment(\.pal) private var pal

    func body(content: Content) -> some View {
        content.background(
            ZStack(alignment: .top) {
                pal.bg.ignoresSafeArea()
                // 纸面顶部一条极淡的墨色渐变：唯一的装饰，纯静态绘制，不参与滚动重绘。
                LinearGradient(colors: [pal.primary.opacity(pal.dark ? 0.10 : 0.06), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 220)
                    .ignoresSafeArea()
            }
        )
    }
}

extension View {
    /// 纸面卡片：实色底 + 细描边，无阴影、无模糊。
    func zyCard(radius: CGFloat = ZY.radius, emphasized: Bool = false) -> some View {
        modifier(ZYCardModifier(radius: radius, emphasized: emphasized))
    }

    /// 新页面底色（取代玻璃流动背景）。
    func zyScreen() -> some View { modifier(ZYScreenModifier()) }

    /// 统一页面内容边距与底部标签栏留白。
    func zyPagePadding() -> some View {
        self.padding(.horizontal, ZY.pad)
            .padding(.top, 12)
            .padding(.bottom, TabBarMetrics.scrollClearance)
    }
}

// MARK: - 基础控件

/// 小标签：文字即状态，颜色只是辅助（不靠颜色单独表意）。
struct ZYPill: View {
    @Environment(\.pal) private var pal
    var text: String
    var tone: ZYTone = .neutral
    var icon: String?

    var body: some View {
        HStack(spacing: 3) {
            if let icon { Image(systemName: icon).font(.system(size: 9, weight: .bold)) }
            Text(text).font(.system(.caption2, design: .rounded).weight(.semibold))
        }
        .foregroundStyle(tone.color(pal))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tone.color(pal).opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// 图标块：圆角方底 + 强调色图标。
struct ZYIconBadge: View {
    @Environment(\.pal) private var pal
    var icon: String
    var color: Color?
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(color ?? pal.primary)
            .frame(width: size, height: size)
            .background((color ?? pal.primary).opacity(0.12),
                        in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct ZYSectionHeader: View {
    @Environment(\.pal) private var pal
    var title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(ZY.sectionTitle).foregroundStyle(pal.gradStart == pal.primary ? pal.primary : .primary)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// 主/次按钮样式（44pt 触控高度）。
struct ZYButtonStyle: ButtonStyle {
    @Environment(\.pal) private var pal
    var prominent = false
    var tone: ZYTone = .accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(prominent ? Color.white : tone.color(pal))
            .padding(.horizontal, 14)
            .frame(minHeight: ZY.minTouch)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(prominent ? AnyShapeStyle(tone.color(pal)) : AnyShapeStyle(tone.color(pal).opacity(0.10)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(tone.color(pal).opacity(prominent ? 0 : 0.35), lineWidth: 0.8)
            )
            .opacity(configuration.isPressed ? 0.82 : 1)
            .contentShape(Rectangle())
    }
}

struct ZYProgressBar: View {
    @Environment(\.pal) private var pal
    var value: Double
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(pal.fill)
                Capsule()
                    .fill(LinearGradient(colors: [pal.gradStart, pal.gradEnd], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, min(1, value)) * g.size.width)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct ZYStat: View {
    @Environment(\.pal) private var pal
    var value: String
    var label: String
    var tone: ZYTone = .accent

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(ZY.statNumber).foregroundStyle(tone.color(pal))
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label + " " + value)
    }
}

struct ZYEmptyState: View {
    @Environment(\.pal) private var pal
    var icon: String
    var title: String
    var hint: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            ZYIconBadge(icon: icon, size: 52)
            Text(title).font(ZY.cardTitle).multilineTextAlignment(.center)
            Text(hint).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(ZYButtonStyle(prominent: true))
                    .frame(maxWidth: 220)
                    .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .zyCard(radius: 20)
    }
}

/// 大标题页头：衬线标题 + 说明 + 可选右侧内容。
struct ZYPageHeader<Trailing: View>: View {
    @Environment(\.pal) private var pal
    var title: String
    var subtitle: String
    @ViewBuilder var trailing: () -> Trailing

    init(title: String, subtitle: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(ZY.pageTitle)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .accessibilityElement(children: .combine)
    }
}

extension ZYPageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String = "") {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// 列表入口行：图标 + 标题/副标题 + 右侧徽标与箭头（用于 NavigationLink）。
struct ZYRowLabel: View {
    @Environment(\.pal) private var pal
    var icon: String
    var title: String
    var subtitle: String = ""
    var badge: String = ""
    var tone: ZYTone = .accent

    var body: some View {
        HStack(spacing: 12) {
            ZYIconBadge(icon: icon, color: tone.color(pal))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if !badge.isEmpty {
                Text(badge).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: ZY.minTouch)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
