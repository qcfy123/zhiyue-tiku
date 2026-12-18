//
//  ThemePickerView.swift
//  智阅题库 · 设置 · 主题
//
//  主题二级菜单：色卡宫格，点选即切换（立即生效），不需要再按「保存」。
//

import SwiftUI

struct ThemePickerView: View {
    @Binding var selected: String
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GlassNote(text: "点色卡即切换主题，立即生效；「跟随系统」随深浅色自动换。")
                // 相邻玻璃色卡静止时融成一片：容器间距要大于宫格自己的间距。
                GlassEffectContainer(spacing: 14) {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(Themes.all) { p in swatch(p) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            // 标签栏浮在页面上：末尾垫出空位，最后一行色卡能滚到标签栏上面。
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("主题")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 一块色卡：选中时整格染一层主题色，未选中只留纯玻璃。
    private func swatch(_ p: Palette) -> some View {
        let on = selected == p.id
        return Button { selected = p.id } label: {
            ThemeSwatch(pal: p, selected: on)
                .padding(10)
                .frame(maxWidth: .infinity)
                .glassEffect(on ? .regular.tint(p.primary.opacity(0.18))
                                : .regular,
                             in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(GlassPressStyle())
    }
}
