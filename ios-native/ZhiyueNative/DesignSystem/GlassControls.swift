//
//  GlassControls.swift
//  智阅题库 · 液态玻璃控件
//
//  GlassKit.swift 放「表面」（卡片 / 条 / 输入框底），这里放「控件」：
//  列表行、危险按钮、导航栏胶囊、空状态、统计数字。
//  多个玻璃胶囊并排时套一层 `GlassEffectContainer`：间距比内部布局大，静止时相邻玻璃会融成一块。
//

import SwiftUI
import UIKit

// MARK: - 列表行

extension View {
    /// 把玻璃卡片放进 List 行：去掉分隔线和默认行底，行内边距收窄。
    /// List 默认给每行垫一层底色和分隔线，玻璃卡片压在白底上就不透了。
    func glassListRow(_ insets: EdgeInsets = EdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16)) -> some View {
        listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(insets)
    }
}

// MARK: - 危险操作按钮

/// 危险操作（删除 / 清空 / 重置）：语义色淡染的玻璃胶囊。
/// 手感和 GlassCTAStyle 的次要档一致，只是换成 bad 色。
struct GlassDestructiveStyle: ButtonStyle {
    @Environment(\.pal) private var pal
    @Environment(\.isEnabled) private var enabled
    /// 小号：多选底栏等紧凑位置用，与 GlassSmallButton 同尺寸。
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
            .foregroundColor(pal.bad)
            .padding(.horizontal, compact ? 12 : 20)
            .padding(.vertical, compact ? 7 : 11)
            .glassEffect(.regular.tint(pal.bad.opacity(0.16)), in: Capsule())
            // 同 GlassCTAStyle：整块胶囊可点，别只认中间那段文字。
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(enabled ? 1 : 0.45)
            .animation(.spring(response: 0.3, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

// MARK: - 导航栏 / 工具条里的小按钮

/// 给导航栏、工具条里的小按钮套一层玻璃胶囊底。
struct GlassPill: ViewModifier {
    @Environment(\.pal) private var pal

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassEffect(.regular.tint(pal.primary.opacity(0.14)), in: Capsule())
    }
}

extension View {
    func glassPill() -> some View { modifier(GlassPill()) }
}

/// 导航栏 / 工具条里的圆形玻璃图标按钮。busy 时图标换成转圈。
struct GlassIconButton: View {
    var system: String
    var busy: Bool = false
    /// 放进系统工具条时置 true：iOS 26 的工具条本身就是液态玻璃，
    /// 这里再垫一层圆形玻璃会叠出同心圆，所以工具条里交给系统去画。
    var inToolbar: Bool = false
    var action: () -> Void

    var body: some View {
        if inToolbar {
            Button(action: action) { label }
        } else {
            Button(action: action) { label }
                .buttonStyle(GlassCircleButtonStyle())
        }
    }

    private var label: some View {
        Group {
            if busy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: system).font(.system(size: 15, weight: .semibold))
            }
        }
        .frame(width: 32, height: 32)
    }
}

// MARK: - 空状态

/// 空状态卡片：图标 + 标题 + 说明 + 一个可选的主行动按钮。
/// actionTitle / action 同时给才画按钮；只给提示文字时两者都留空。
struct GlassEmptyState: View {
    var icon: String
    var title: String
    var hint: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 40))
                .foregroundColor(.secondary)
            Text(title).font(.headline)
            Text(hint)
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            if let t = actionTitle, let a = action {
                Button(t, action: a)
                    .buttonStyle(GlassCTAStyle(prominent: true))
                    .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glassCard(14)
    }
}

// MARK: - 渐变卡里的统计数字

/// 渐变卡（GlassHero）里的一格统计：白色大字 + 半透明小字。
struct GlassHeroStat: View {
    var value: String
    var label: String

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.8))
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 小号玻璃按钮

/// 小号玻璃按钮（工具条 / 判分卡 / 同步按钮）：紧凑胶囊，可带图标。
struct GlassSmallButton: View {
    var title: String
    var icon: String?
    var prominent: Bool = false
    /// 危险操作（批量删除等）：bad 色淡染胶囊。
    var destructive: Bool = false
    var disabled: Bool = false
    var action: () -> Void

    var body: some View {
        if destructive {
            Button(action: action) { label }
                .buttonStyle(GlassDestructiveStyle(compact: true))
                .disabled(disabled)
        } else {
            Button(action: action) { label }
                .buttonStyle(GlassCTAStyle(prominent: prominent, compact: true))
                .disabled(disabled)
        }
    }

    @ViewBuilder private var label: some View {
        if let icon {
            Label(title, systemImage: icon)
        } else {
            Text(title)
        }
    }
}

// MARK: - 分段控件

/// 玻璃分段控件：几段玻璃胶囊并排，选中段染主题色。容器间距大于段间距，静止时就融成一条。
struct GlassSegmented<T: Hashable>: View {
    @Environment(\.pal) private var pal
    var values: [T]
    var label: (T) -> String
    @Binding var selection: T

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(values, id: \.self) { segment($0) }
            }
        }
    }

    private func segment(_ v: T) -> some View {
        let on = v == selection
        return Button { selection = v } label: {
            Text(label(v))
                .font(.system(size: 13, weight: on ? .semibold : .medium))
                .foregroundColor(on ? .white : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .glassEffect(on ? .regular.tint(pal.primary) : .regular,
                             in: Capsule())
        }
        .buttonStyle(GlassPressStyle(scale: 0.94))
    }
}

// MARK: - 滑块

/// 玻璃滑块：玻璃槽 + 渐变填充 + 玻璃圆钮。
struct GlassSlider: View {
    @Environment(\.pal) private var pal
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double = 1

    var body: some View {
        GeometryReader { g in
            let knob: CGFloat = 22
            let span = max(1, g.size.width - knob)
            let p = min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
            ZStack(alignment: .leading) {
                Capsule()
                    .frame(height: 8)
                    .glassEffect(.clear.tint(pal.primary.opacity(0.16)), in: Capsule())
                Capsule()
                    .fill(LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: span * CGFloat(p) + knob / 2, height: 8)
                // 圆钮不填色：填了就把背后的玻璃盖住，玻璃钮要的就是那圈折射
                Circle()
                    .frame(width: knob, height: knob)
                    .glassEffect(.regular.tint(pal.primary), in: Circle())
                    .offset(x: span * CGFloat(p))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                let r = min(1, max(0, (d.location.x - knob / 2) / span))
                let raw = range.lowerBound + Double(r) * (range.upperBound - range.lowerBound)
                value = min(range.upperBound, max(range.lowerBound, (raw / step).rounded() * step))
            })
        }
        .frame(height: 22)
    }
}

// MARK: - 设置行：步进 / 菜单 / 输入 / 说明 / 动作

/// 步进行：标签 + 当前值 + 玻璃「− / +」按钮。
struct GlassStepperRow<V: Comparable & Strideable>: View where V.Stride: SignedNumeric {
    @Environment(\.pal) private var pal
    var label: String
    @Binding var value: V
    var range: ClosedRange<V>
    var step: V.Stride
    var divider: Bool = true
    var text: (V) -> String

    var body: some View {
        GlassRow(label: label, divider: divider) {
            HStack(spacing: 8) {
                Text(text(value))
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(pal.primary)
                    .monospacedDigit()
                GlassIconButton(system: "minus") { value = max(range.lowerBound, value.advanced(by: -step)) }
                    .disabled(value <= range.lowerBound)
                GlassIconButton(system: "plus") { value = min(range.upperBound, value.advanced(by: step)) }
                    .disabled(value >= range.upperBound)
            }
        }
    }
}

/// 菜单行：标签 + 玻璃胶囊里显示当前项，点开系统菜单。
struct GlassMenuRow<T: Hashable>: View {
    @Environment(\.pal) private var pal
    var label: String
    @Binding var selection: T
    var options: [T]
    var divider: Bool = true
    var name: (T) -> String

    var body: some View {
        GlassRow(label: label, divider: divider) {
            Menu {
                Picker("", selection: $selection) {
                    ForEach(options, id: \.self) { Text(name($0)).tag($0) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(name(selection)).font(.footnote.weight(.medium))
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .foregroundColor(pal.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassEffect(.regular.tint(pal.primary.opacity(0.14)), in: Capsule())
            }
        }
    }
}

/// 带小标题的输入框：小标题 + 玻璃输入框 + 可选脚注（自己不带外边距，放进 GlassBlock 里用）。
struct GlassFieldBlock: View {
    var label: String
    var placeholder: String
    @Binding var text: String
    var secure: Bool = false
    var keyboard: UIKeyboardType = .default
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption).foregroundColor(.secondary)
            Group {
                if secure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text).keyboardType(keyboard)
                }
            }
            .autocapitalization(.none)
            .disableAutocorrection(true)
            .glassField(10)
            if let note {
                Text(note).font(.caption2).foregroundColor(.secondary)
            }
        }
    }
}

/// 说明文字块。
struct GlassNote: View {
    var text: String
    var divider: Bool = false
    var tone: Color?

    var body: some View {
        GlassBlock(divider: divider) {
            Text(text).font(.caption2).foregroundColor(tone ?? .secondary)
        }
    }
}

/// 整行可点的动作：图标 + 文字，主题色。
struct GlassActionRow: View {
    @Environment(\.pal) private var pal
    var icon: String
    var title: String
    var divider: Bool = true
    var action: () -> Void

    var body: some View {
        GlassBlock(divider: divider) {
            Button(action: action) {
                Label(title, systemImage: icon)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(GlassPressStyle(scale: 0.985))
            .foregroundColor(pal.primary)
        }
    }
}

// MARK: - 选项行

/// 选项行：字母徽章 + 选项内容。state：0 中性 / 1 正确答案 / 2 选错了。
struct GlassOptionRow: View {
    @Environment(\.pal) private var pal
    @Environment(\.performanceMode) private var perf
    var letter: String
    var text: String
    var state: Int = 0
    var chosen: Bool = false
    var fontSize: CGFloat?
    var action: () -> Void

    private var marked: Bool { chosen || state != 0 }
    private var accent: Color { state == 1 ? pal.ok : (state == 2 ? pal.bad : pal.primary) }
    private var badge: [Color] {
        state == 1 ? [pal.ok, pal.ok] : (state == 2 ? [pal.bad, pal.bad] : [pal.gradStart, pal.gradEnd])
    }
    /// 中性走纯玻璃；选过 / 判对 / 判错染一层语义色，状态靠染色的深浅读出来。
    private var glass: Glass {
        if state == 1 { return .regular.tint(pal.ok.opacity(0.28)) }
        if state == 2 { return .regular.tint(pal.bad.opacity(0.28)) }
        if chosen { return .regular.tint(pal.primary.opacity(0.28)) }
        return .regular
    }

    var body: some View {
        Button(action: action) {
            if perf {
                rowContent
                    .background {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(solidFill)
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(pal.line.opacity(0.7), lineWidth: 0.5)
                            }
                    }
            } else {
                rowContent
                    .glassEffect(glass, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .buttonStyle(GlassPressStyle(scale: 0.985))
    }

    /// 性能模式下选项行的纯色底：状态靠淡染区分。
    private var solidFill: Color {
        if state == 1 { return pal.ok.opacity(0.16) }
        if state == 2 { return pal.bad.opacity(0.16) }
        if chosen { return pal.primary.opacity(0.16) }
        return pal.surface
    }

    private var rowContent: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(letter)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 26, height: 26)
                .background {
                    if marked {
                        Circle().fill(LinearGradient(colors: badge, startPoint: .top, endPoint: .bottom))
                            .shadow(color: accent.opacity(0.45), radius: 5, y: 2)
                    } else {
                        Circle().fill(pal.fill)
                    }
                }
                .foregroundColor(marked ? .white : .primary)
            MarkupText(raw: text, size: fontSize)
                .foregroundColor(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 统计格 / 科目筛选

/// 玻璃卡里的一格统计：主题色大字 + 次要小字。
struct GlassStat: View {
    var value: String
    var label: String

    var body: some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 17, weight: .bold))
            Text(label).font(.system(size: 11)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// 科目筛选胶囊条：全部 + 各科目。
struct SubjectChips: View {
    var subjects: [String]
    @Binding var selected: String
    var allTitle: String = "全部"

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 16) {
                HStack(spacing: 8) {
                    GlassChip(text: allTitle, on: selected.isEmpty) { selected = "" }
                    ForEach(subjects, id: \.self) { s in
                        GlassChip(text: s, on: selected == s) { selected = s }
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 2)
            }
        }
    }
}

/// 科目去重排序：own 是记录 / 错题自带的科目，extra 是额外并进来的（试卷科目）。
func sortedSubjects(_ own: [String], extra: [String] = []) -> [String] {
    var seen = Set<String>()
    var out: [String] = []
    for s in own where !s.isEmpty && seen.insert(s).inserted { out.append(s) }
    for s in extra where !s.isEmpty && seen.insert(s).inserted { out.append(s) }
    return out.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}

// MARK: - 可换行的标签行

/// 一行放不下就换行的横向排布：标签、胶囊这类小件用它，窄屏上不会被挤掉或截断。
struct FlowRow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineH: CGFloat = 0
        var usedW: CGFloat = 0
        for sv in subviews {
            let s = sv.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW {
                x = 0
                y += lineH + lineSpacing
                lineH = 0
            }
            x += s.width + spacing
            usedW = max(usedW, x - spacing)
            lineH = max(lineH, s.height)
        }
        return CGSize(width: min(usedW, maxW), height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineH: CGFloat = 0
        for sv in subviews {
            let s = sv.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX {
                x = bounds.minX
                y += lineH + lineSpacing
                lineH = 0
            }
            sv.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(s))
            x += s.width + spacing
            lineH = max(lineH, s.height)
        }
    }
}
