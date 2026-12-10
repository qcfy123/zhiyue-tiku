//
//  GlassControls.swift
//  智阅题库 · 液态玻璃控件
//
//  Glass.swift 放「表面」（卡片 / 条 / 输入框底），这里放「控件」：
//  列表行、危险按钮、导航栏胶囊、空状态、统计数字。
//  都是跨页面重复出现的那几样，抽出来各省一遍样板。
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

/// 危险操作（删除 / 清空 / 重置）：语义色淡染胶囊。
/// 手感和 GlassCTAStyle 的次要档一致，只是换成 bad 色。
struct GlassDestructiveStyle: ButtonStyle {
    @Environment(\.pal) private var pal

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundColor(pal.bad)
            .padding(.horizontal, 20)
            .padding(.vertical, 11)
            .background {
                Capsule().fill(pal.bad.opacity(0.10))
                    .overlay {
                        Capsule().strokeBorder(pal.bad.opacity(0.35), lineWidth: 1)
                    }
                    .overlay {
                        Capsule().fill(Color.black.opacity(configuration.isPressed ? 0.06 : 0))
                    }
            }
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

// MARK: - 导航栏 / 工具条里的小按钮

/// 给导航栏、工具条里的小按钮套一层玻璃胶囊底：主题淡染 + 描边。
struct GlassPill: ViewModifier {
    @Environment(\.pal) private var pal

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                Capsule().fill(pal.primary.opacity(0.10))
                    .overlay {
                        Capsule().strokeBorder(pal.primary.opacity(0.30), lineWidth: 1)
                    }
            }
    }
}

extension View {
    func glassPill() -> some View { modifier(GlassPill()) }
}

/// 导航栏 / 工具条里的圆形玻璃图标按钮。busy 时图标换成转圈。
struct GlassIconButton: View {
    var system: String
    var busy: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: system).font(.system(size: 15, weight: .semibold))
                }
            }
            .frame(width: 32, height: 32)
        }
        .buttonStyle(GlassCircleButtonStyle())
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
    var disabled: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            if let icon {
                Label(title, systemImage: icon)
            } else {
                Text(title)
            }
        }
        .buttonStyle(GlassCTAStyle(prominent: prominent, compact: true))
        .disabled(disabled)
    }
}

// MARK: - 分段控件

/// 玻璃分段控件：整条玻璃底，选中段走主题渐变。
struct GlassSegmented<T: Hashable>: View {
    @Environment(\.pal) private var pal
    var values: [T]
    var label: (T) -> String
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 4) {
            ForEach(values, id: \.self) { segment($0) }
        }
        .padding(3)
        .background {
            Capsule().fill(pal.primary.opacity(0.10))
                .overlay { Capsule().strokeBorder(Color.white.opacity(pal.dark ? 0.30 : 0.55), lineWidth: 1) }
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
                .background {
                    if on {
                        Capsule()
                            .fill(LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .shadow(color: pal.primary.opacity(0.35), radius: 6, x: 0, y: 2)
                    }
                }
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
                Capsule().fill(pal.primary.opacity(0.12))
                    .overlay { Capsule().strokeBorder(Color.white.opacity(pal.dark ? 0.28 : 0.55), lineWidth: 1) }
                    .frame(height: 8)
                Capsule()
                    .fill(LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: span * CGFloat(p) + knob / 2, height: 8)
                Circle()
                    .fill(Color.white)
                    .overlay { Circle().strokeBorder(pal.primary.opacity(0.35), lineWidth: 1) }
                    .shadow(color: pal.primary.opacity(0.35), radius: 5, x: 0, y: 2)
                    .frame(width: knob, height: knob)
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
                .background {
                    Capsule().fill(pal.primary.opacity(0.10))
                        .overlay { Capsule().strokeBorder(pal.primary.opacity(0.30), lineWidth: 1) }
                }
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
    private var fill: Color {
        if chosen { return pal.primary.opacity(0.12) }
        if state == 1 { return pal.ok.opacity(0.10) }
        if state == 2 { return pal.bad.opacity(0.10) }
        return pal.surface2
    }

    var body: some View {
        Button(action: action) {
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
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fill))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(marked ? accent : Color(.separator), lineWidth: marked ? 1.5 : 1)
            }
        }
        .buttonStyle(GlassPressStyle(scale: 0.985))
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

/// 科目去重排序：own 是记录 / 错题自带的科目，extra 是额外并进来的（试卷科目）。
func sortedSubjects(_ own: [String], extra: [String] = []) -> [String] {
    var seen = Set<String>()
    var out: [String] = []
    for s in own where !s.isEmpty && seen.insert(s).inserted { out.append(s) }
    for s in extra where !s.isEmpty && seen.insert(s).inserted { out.append(s) }
    return out.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}
