import SwiftUI
import UIKit

/// 12 套主题，id 与网页版 `THEMES` 完全一致，备份在两端之间可以直传。
struct Palette: Identifiable, Hashable {
    var id: String
    var name: String
    var dark: Bool
    var bg: Color
    var surface: Color
    var surface2: Color
    var fill: Color
    var primary: Color
    var ok: Color
    var bad: Color
    var warn: Color
    var line: Color
    var gradStart: Color
    var gradEnd: Color

    static func h(_ v: UInt32) -> Color {
        Color(.sRGB,
              red: Double((v >> 16) & 0xFF) / 255.0,
              green: Double((v >> 8) & 0xFF) / 255.0,
              blue: Double(v & 0xFF) / 255.0,
              opacity: 1)
    }
}

enum Themes {
    static let all: [Palette] = [
        Palette(id: "light", name: "浅色", dark: false,
                bg: Palette.h(0xEEF2F8), surface: Palette.h(0xFFFFFF), surface2: Palette.h(0xF6F8FC),
                fill: Palette.h(0xE7EDF6), primary: Palette.h(0x2F6FED),
                ok: Palette.h(0x1E9E63), bad: Palette.h(0xD94A4A), warn: Palette.h(0xD98A1F),
                line: Palette.h(0xDBE3EF), gradStart: Palette.h(0x4F8BFF), gradEnd: Palette.h(0x2F6FED)),
        Palette(id: "dark", name: "深色", dark: true,
                bg: Palette.h(0x0A0F1C), surface: Palette.h(0x131A2A), surface2: Palette.h(0x1A2335),
                fill: Palette.h(0x223049), primary: Palette.h(0x4F86FF),
                ok: Palette.h(0x34D399), bad: Palette.h(0xF87171), warn: Palette.h(0xFBBF24),
                line: Palette.h(0x25304A), gradStart: Palette.h(0x6EA0FF), gradEnd: Palette.h(0x3A6FE0)),
        Palette(id: "sepia", name: "羊皮纸", dark: false,
                bg: Palette.h(0xF3ECE0), surface: Palette.h(0xFFFAF0), surface2: Palette.h(0xF7EFE2),
                fill: Palette.h(0xEADDC9), primary: Palette.h(0xA06A3C),
                ok: Palette.h(0x2F8F5B), bad: Palette.h(0xC0492E), warn: Palette.h(0xC98A24),
                line: Palette.h(0xE0D3BF), gradStart: Palette.h(0xBE8B58), gradEnd: Palette.h(0x8F5A2E)),
        Palette(id: "green", name: "护眼绿", dark: false,
                bg: Palette.h(0xEEF6F0), surface: Palette.h(0xFFFFFF), surface2: Palette.h(0xF4FAF6),
                fill: Palette.h(0xE2F0E7), primary: Palette.h(0x2F8F5B),
                ok: Palette.h(0x1E9E63), bad: Palette.h(0xD94A4A), warn: Palette.h(0xD98A1F),
                line: Palette.h(0xD5E8DC), gradStart: Palette.h(0x4CB07A), gradEnd: Palette.h(0x2F8F5B)),
        Palette(id: "warm", name: "暖阳", dark: false,
                bg: Palette.h(0xFDF3EC), surface: Palette.h(0xFFFFFF), surface2: Palette.h(0xFFF8F3),
                fill: Palette.h(0xFAE6D9), primary: Palette.h(0xE0743C),
                ok: Palette.h(0x1E9E63), bad: Palette.h(0xD94A4A), warn: Palette.h(0xD98A1F),
                line: Palette.h(0xF2DDD0), gradStart: Palette.h(0xF79A63), gradEnd: Palette.h(0xD9602A)),
        Palette(id: "purple", name: "暗夜紫", dark: true,
                bg: Palette.h(0x0D0A1A), surface: Palette.h(0x171130), surface2: Palette.h(0x1F1740),
                fill: Palette.h(0x2A2054), primary: Palette.h(0xA78BFA),
                ok: Palette.h(0x34D399), bad: Palette.h(0xF87171), warn: Palette.h(0xFBBF24),
                line: Palette.h(0x2C2250), gradStart: Palette.h(0xC4B5FD), gradEnd: Palette.h(0x8B5CF6)),
        Palette(id: "ocean", name: "海盐蓝", dark: false,
                bg: Palette.h(0xE9F1F9), surface: Palette.h(0xFFFFFF), surface2: Palette.h(0xF2F7FC),
                fill: Palette.h(0xDCEAF7), primary: Palette.h(0x1F7BBF),
                ok: Palette.h(0x1E9E63), bad: Palette.h(0xD94A4A), warn: Palette.h(0xD98A1F),
                line: Palette.h(0xD3E3F2), gradStart: Palette.h(0x4AA3DC), gradEnd: Palette.h(0x1F7BBF)),
        Palette(id: "sakura", name: "樱花粉", dark: false,
                bg: Palette.h(0xFDF1F4), surface: Palette.h(0xFFFFFF), surface2: Palette.h(0xFFF7F9),
                fill: Palette.h(0xF9E1E8), primary: Palette.h(0xD9547F),
                ok: Palette.h(0x1E9E63), bad: Palette.h(0xD94A4A), warn: Palette.h(0xD98A1F),
                line: Palette.h(0xF4D8E0), gradStart: Palette.h(0xEE7C9C), gradEnd: Palette.h(0xC93F6B)),
        Palette(id: "nord", name: "北境灰蓝", dark: false,
                bg: Palette.h(0xECEFF4), surface: Palette.h(0xFFFFFF), surface2: Palette.h(0xF4F6FA),
                fill: Palette.h(0xDFE5EE), primary: Palette.h(0x5E81AC),
                ok: Palette.h(0x2F8F5B), bad: Palette.h(0xBF616A), warn: Palette.h(0xD08770),
                line: Palette.h(0xD8DEE9), gradStart: Palette.h(0x81A1C1), gradEnd: Palette.h(0x5E81AC)),
        Palette(id: "forest", name: "森野墨绿", dark: true,
                bg: Palette.h(0x0B1410), surface: Palette.h(0x121F1A), surface2: Palette.h(0x172A22),
                fill: Palette.h(0x1E3A2E), primary: Palette.h(0x4ADE80),
                ok: Palette.h(0x4ADE80), bad: Palette.h(0xF87171), warn: Palette.h(0xFBBF24),
                line: Palette.h(0x20402F), gradStart: Palette.h(0x86EFAC), gradEnd: Palette.h(0x22C55E)),
        Palette(id: "midnight", name: "午夜纯黑", dark: true,
                bg: Palette.h(0x000000), surface: Palette.h(0x0B0B0D), surface2: Palette.h(0x131316),
                fill: Palette.h(0x1C1C20), primary: Palette.h(0x5B8CFF),
                ok: Palette.h(0x34D399), bad: Palette.h(0xF87171), warn: Palette.h(0xFBBF24),
                line: Palette.h(0x232327), gradStart: Palette.h(0x7FA6FF), gradEnd: Palette.h(0x3A6FE0)),
        Palette(id: "contrast", name: "高对比", dark: false,
                bg: Palette.h(0xFFFFFF), surface: Palette.h(0xFFFFFF), surface2: Palette.h(0xF2F2F2),
                fill: Palette.h(0xE6E6E6), primary: Palette.h(0x0033CC),
                ok: Palette.h(0x006B3C), bad: Palette.h(0xC00000), warn: Palette.h(0x8A5A00),
                line: Palette.h(0x000000), gradStart: Palette.h(0x2E5BFF), gradEnd: Palette.h(0x0033CC))
    ]

    static var ids: [String] { all.map { $0.id } }

    static func of(_ id: String) -> Palette {
        if id == "auto" {
            let dark = UITraitCollection.current.userInterfaceStyle == .dark
            return all.first { $0.id == (dark ? "dark" : "light") } ?? all[0]
        }
        return all.first { $0.id == id } ?? all[0]
    }

    static func name(_ id: String) -> String { of(id).name }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue: Palette = Themes.all[0]
}

extension EnvironmentValues {
    var pal: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

@MainActor
extension Store {
    /// 视图里直接 store.pal.primary 取色：theme 变化会触发 @Published 刷新。
    var pal: Palette { Themes.of(settings.theme) }
}

// MARK: - 页面背景与顶栏

/// 流动背景的开关与「这一页是否在后台」由根视图注入：
/// 开着时页面自己铺一层流动背景（不再依赖根视图的背景能不能透出来），
/// 后台页用静止版本，避免四个页面同时跑动画。
private struct FlowBGKey: EnvironmentKey {
    static let defaultValue = false
}

private struct FlowPausedKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var flowBG: Bool {
        get { self[FlowBGKey.self] }
        set { self[FlowBGKey.self] = newValue }
    }

    /// true = 这一页不在前台（或开了减弱动画），流动背景走静止版本。
    var flowPaused: Bool {
        get { self[FlowPausedKey.self] }
        set { self[FlowPausedKey.self] = newValue }
    }
}

// MARK: - 标签栏显隐

/// 页面把它设成 true，根视图收到后把标签栏收起来（练习/考试页要整屏，底部只留自己的按钮条）。
/// 用偏好而不是环境值：环境值只往下传，页面在根视图下面，往上传不到。
struct TabBarHiddenKey: PreferenceKey {
    static var defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

/// 页面背景 + 顶端玻璃条。
///
/// 背景走 `ScreenBackdrop`：铺满整屏并裁到呈现层范围内，内容视图被导航栏 / 大标题压到下面时
/// 上面那段也不会露出系统白底。顶栏由 `TopGlassBarHost` 按系统实际的安全区高度画，
/// 从呈现层顶边一直盖到内容顶边（导航栏那一行 + 大标题），中间不留缝。
private struct PageBGModifier: ViewModifier {
    @Environment(\.pal) private var pal
    @Environment(\.flowBG) private var flow
    @Environment(\.flowPaused) private var paused

    func body(content: Content) -> some View {
        content
            .background {
                ScreenBackdrop {
                    if flow {
                        FlowBackground(enabled: true, reduceMotion: paused)
                    } else {
                        pal.bg
                    }
                }
            }
            .overlay(alignment: .top) {
                TopGlassBarHost()
                    .allowsHitTesting(false)
            }
            .toolbarBackground(.hidden, for: .navigationBar)
    }
}

private struct PaneBGModifier: ViewModifier {
    @Environment(\.pal) private var pal
    func body(content: Content) -> some View { content.background(pal.surface) }
}

private struct SoftBGModifier: ViewModifier {
    @Environment(\.pal) private var pal
    func body(content: Content) -> some View { content.background(pal.surface2) }
}

extension View {
    func pageBG() -> some View { modifier(PageBGModifier()) }
    func paneBG() -> some View { modifier(PaneBGModifier()) }
    func softBG() -> some View { modifier(SoftBGModifier()) }
}

/// 设置页的主题宫格：一块色卡 + 名字 + 选中勾。
struct ThemeSwatch: View {
    var pal: Palette
    var selected: Bool

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(pal.bg)
                HStack(spacing: 5) {
                    Circle().fill(pal.primary).frame(width: 13, height: 13)
                    Capsule().fill(pal.surface2).frame(width: 26, height: 8)
                }
            }
            .frame(height: 46)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(selected ? pal.primary : Color(.separator), lineWidth: selected ? 2 : 1)
            )
            Text(pal.name)
                .font(.caption2)
                .foregroundColor(selected ? pal.primary : .secondary)
                .lineLimit(1)
        }
    }
}
