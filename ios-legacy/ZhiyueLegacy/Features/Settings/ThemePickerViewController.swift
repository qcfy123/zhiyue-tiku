//
//  ThemePickerViewController.swift
//  智阅题库 · 旧版（iOS 12）· 设置 · 主题
//
//  主题二级菜单：12 套色卡宫格，点选即切换（立即生效并落库），不需要再按「保存」。
//

import UIKit

// MARK: - 一块色卡

private final class ThemeCell: UIControl {
    var onTap: (() -> Void)?
    private let swatch = UIView()
    private let badge = UIView()

    init(p: Palette, selected: Bool, pal: Palette) {
        let name = ZYText.label(p.name, size: 11,
                                color: selected ? p.primary : ZYTheme.subText(pal))
        name.textAlignment = .center
        name.numberOfLines = 1
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = selected ? pal.primary.withAlphaComponent(0.18) : pal.surface
        layer.cornerRadius = 14
        layer.borderWidth = 1
        layer.borderColor = (selected ? pal.primary : pal.line).cgColor

        // 色卡：底色 + 一颗主色圆点 + 一条次级色胶囊。
        swatch.translatesAutoresizingMaskIntoConstraints = false
        swatch.backgroundColor = p.bg
        swatch.layer.cornerRadius = 10
        swatch.layer.borderWidth = selected ? 2 : 1
        swatch.layer.borderColor = (selected ? p.primary : pal.line).cgColor
        swatch.clipsToBounds = true

        let dot = UIView()
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.backgroundColor = p.primary
        dot.layer.cornerRadius = 6.5
        let bar = UIView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.backgroundColor = p.surface2
        bar.layer.cornerRadius = 4
        let pair = UIStackView(arrangedSubviews: [dot, bar])
        pair.axis = .horizontal
        pair.spacing = 5
        pair.alignment = .center
        pair.translatesAutoresizingMaskIntoConstraints = false
        swatch.addSubview(pair)

        // 选中勾。
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.backgroundColor = p.primary
        badge.layer.cornerRadius = 9
        badge.clipsToBounds = true
        badge.isHidden = !selected
        let check = UIImageView(image: ZYIcon.check.image(size: 11, color: .white, weight: 2))
        check.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(check)
        swatch.addSubview(badge)

        let stack = UIStackView(arrangedSubviews: [swatch, name])
        stack.axis = .vertical
        stack.spacing = 6
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            swatch.heightAnchor.constraint(equalToConstant: 46),
            dot.widthAnchor.constraint(equalToConstant: 13),
            dot.heightAnchor.constraint(equalToConstant: 13),
            bar.widthAnchor.constraint(equalToConstant: 26),
            bar.heightAnchor.constraint(equalToConstant: 8),
            pair.centerXAnchor.constraint(equalTo: swatch.centerXAnchor),
            pair.centerYAnchor.constraint(equalTo: swatch.centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 18),
            badge.heightAnchor.constraint(equalToConstant: 18),
            badge.topAnchor.constraint(equalTo: swatch.topAnchor, constant: 5),
            badge.trailingAnchor.constraint(equalTo: swatch.trailingAnchor, constant: -5),
            check.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            check.centerYAnchor.constraint(equalTo: badge.centerYAnchor)
        ])
        addTarget(self, action: #selector(fire), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    @objc private func fire() { onTap?() }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.7 : 1 } }
}

// MARK: - 主题宫格

final class ThemePickerViewController: ZYViewController {
    private var pageStack: UIStackView!
    private var builtPalId = ""
    private var builtTheme = ""

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "主题"
        let made = makeScrollStack(spacing: 16, inset: UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16))
        pageStack = made.stack
        rebuild()
    }

    override func applyTheme() {
        guard isViewLoaded, pageStack != nil else { return }
        // 点色卡后主题变了：整页按新主题重画，并把选中态换到新主题上。
        if builtPalId != pal.id || builtTheme != store.settings.theme { rebuild() }
    }

    private func rebuild() {
        builtPalId = pal.id
        builtTheme = store.settings.theme
        for v in pageStack.arrangedSubviews {
            pageStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        pageStack.addArrangedSubview(ZYText.label(
            "点色卡即切换主题，立即生效；「跟随系统」随深浅色自动换。",
            size: 12, color: ZYTheme.subText(pal)))

        var row: [UIView] = []
        for (i, p) in Themes.all.enumerated() {
            let cell = ThemeCell(p: p, selected: p.id == store.settings.theme, pal: pal)
            cell.onTap = { [weak self] in self?.pick(p.id) }
            row.append(cell)
            if row.count == 3 || i == Themes.all.count - 1 {
                while row.count < 3 { row.append(UIView()) }
                pageStack.addArrangedSubview(makeRow(row))
                row = []
            }
        }
    }

    private func makeRow(_ views: [UIView]) -> UIStackView {
        let s = UIStackView(arrangedSubviews: views)
        s.axis = .horizontal
        s.spacing = 14
        s.alignment = .fill
        s.distribution = .fillEqually
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }

    /// 主题：点色卡即换，无需再按保存。
    private func pick(_ id: String) {
        store.settings.theme = id
        store.save()
    }
}
