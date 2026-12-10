//
//  GlassControls.swift
//  智阅题库 · 液态玻璃控件
//
//  Glass.swift 放「表面」（卡片 / 条 / 输入框底），这里放「控件」：
//  列表行、危险按钮、导航栏胶囊、空状态、统计数字。
//  都是跨页面重复出现的那几样，抽出来各省一遍样板。
//

import SwiftUI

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

/// 导航栏 / 工具条里的圆形玻璃图标按钮。
struct GlassIconButton: View {
    var system: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 15, weight: .semibold))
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
