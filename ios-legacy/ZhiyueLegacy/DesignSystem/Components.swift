//
//  Components.swift
//  智阅题库 · 旧版（iOS 12）· 通用控件
//
//  新版的液态玻璃在 iOS 12 上没有，这里用系统控件 + 主题色重做一套等价物：
//  圆角卡片、胶囊按钮、筛选胶囊、标签、设置行、空状态、进度条。
//  图标不用 SF Symbols（iOS 13 才有），全部用 UIBezierPath 现画。
//

import UIKit

// MARK: - 图标

enum ZYIcon {
    case book, exclamation, chart, gear, chevronLeft, chevronRight, check, cross, grid, flag
    case trash, plus, minus, bolt, timer, pencil, eraser, sparkle, share, search, refresh, doc

    /// 画一个 size×size 的图标；weight 是线宽。
    func image(size: CGFloat = 20, color: UIColor, weight: CGFloat = 2) -> UIImage {
        let s = size
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: s, height: s))
        return renderer.image { _ in
            color.setStroke()
            color.setFill()
            let path = UIBezierPath()
            path.lineWidth = weight
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            func line(_ a: CGPoint, _ b: CGPoint) {
                path.move(to: a); path.addLine(to: b)
            }
            switch self {
            case .chevronLeft:
                path.move(to: p(0.62, 0.22)); path.addLine(to: p(0.36, 0.5)); path.addLine(to: p(0.62, 0.78))
                path.stroke()
            case .chevronRight:
                path.move(to: p(0.38, 0.22)); path.addLine(to: p(0.64, 0.5)); path.addLine(to: p(0.38, 0.78))
                path.stroke()
            case .check:
                path.move(to: p(0.2, 0.54)); path.addLine(to: p(0.42, 0.74)); path.addLine(to: p(0.8, 0.28))
                path.stroke()
            case .cross:
                line(p(0.26, 0.26), p(0.74, 0.74)); line(p(0.74, 0.26), p(0.26, 0.74))
                path.stroke()
            case .plus:
                line(p(0.5, 0.2), p(0.5, 0.8)); line(p(0.2, 0.5), p(0.8, 0.5))
                path.stroke()
            case .minus:
                line(p(0.2, 0.5), p(0.8, 0.5))
                path.stroke()
            case .book:
                path.append(UIBezierPath(roundedRect: CGRect(x: 0.14 * s, y: 0.24 * s, width: 0.33 * s, height: 0.52 * s), cornerRadius: 0.04 * s))
                path.append(UIBezierPath(roundedRect: CGRect(x: 0.53 * s, y: 0.24 * s, width: 0.33 * s, height: 0.52 * s), cornerRadius: 0.04 * s))
                path.stroke()
            case .exclamation:
                path.append(UIBezierPath(ovalIn: CGRect(x: 0.12 * s, y: 0.12 * s, width: 0.76 * s, height: 0.76 * s)))
                line(p(0.5, 0.3), p(0.5, 0.55))
                path.stroke()
                UIBezierPath(ovalIn: CGRect(x: 0.45 * s, y: 0.63 * s, width: 0.1 * s, height: 0.1 * s)).fill()
            case .chart:
                let bars: [(CGFloat, CGFloat)] = [(0.2, 0.34), (0.44, 0.52), (0.68, 0.66)]
                for (x, h) in bars {
                    path.append(UIBezierPath(roundedRect: CGRect(x: x * s, y: (0.82 - h) * s, width: 0.13 * s, height: h * s), cornerRadius: 0.03 * s))
                }
                path.stroke()
            case .gear:
                path.append(UIBezierPath(ovalIn: CGRect(x: 0.28 * s, y: 0.28 * s, width: 0.44 * s, height: 0.44 * s)))
                for i in 0..<8 {
                    let a = CGFloat(i) * CGFloat.pi / 4
                    line(CGPoint(x: (0.5 + 0.3 * cos(a)) * s, y: (0.5 + 0.3 * sin(a)) * s),
                         CGPoint(x: (0.5 + 0.42 * cos(a)) * s, y: (0.5 + 0.42 * sin(a)) * s))
                }
                path.stroke()
            case .grid:
                let side: CGFloat = 0.2 * s
                for r in 0..<3 {
                    for c in 0..<3 {
                        UIBezierPath(roundedRect: CGRect(x: (0.16 + CGFloat(c) * 0.26) * s, y: (0.16 + CGFloat(r) * 0.26) * s,
                                                        width: side, height: side), cornerRadius: 0.04 * s).fill()
                    }
                }
            case .flag:
                line(p(0.3, 0.18), p(0.3, 0.86))
                path.move(to: p(0.3, 0.22)); path.addLine(to: p(0.76, 0.36)); path.addLine(to: p(0.3, 0.52))
                path.stroke()
            case .trash:
                line(p(0.2, 0.3), p(0.8, 0.3))
                path.move(to: p(0.4, 0.3)); path.addLine(to: p(0.4, 0.22)); path.addLine(to: p(0.6, 0.22)); path.addLine(to: p(0.6, 0.3))
                path.append(UIBezierPath(roundedRect: CGRect(x: 0.28 * s, y: 0.3 * s, width: 0.44 * s, height: 0.5 * s), cornerRadius: 0.05 * s))
                path.stroke()
            case .bolt:
                let b = UIBezierPath()
                b.move(to: p(0.58, 0.1)); b.addLine(to: p(0.28, 0.56)); b.addLine(to: p(0.48, 0.56))
                b.addLine(to: p(0.4, 0.9)); b.addLine(to: p(0.72, 0.42)); b.addLine(to: p(0.52, 0.42)); b.close()
                b.fill()
            case .timer:
                path.append(UIBezierPath(ovalIn: CGRect(x: 0.18 * s, y: 0.24 * s, width: 0.64 * s, height: 0.64 * s)))
                line(p(0.5, 0.56), p(0.5, 0.36))
                line(p(0.42, 0.14), p(0.58, 0.14))
                path.stroke()
            case .pencil:
                line(p(0.24, 0.76), p(0.7, 0.3))
                path.move(to: p(0.7, 0.3)); path.addLine(to: p(0.78, 0.22)); path.addLine(to: p(0.84, 0.28)); path.addLine(to: p(0.76, 0.36)); path.close()
                path.stroke()
            case .eraser:
                path.append(UIBezierPath(roundedRect: CGRect(x: 0.2 * s, y: 0.34 * s, width: 0.6 * s, height: 0.32 * s), cornerRadius: 0.06 * s))
                line(p(0.44, 0.34), p(0.44, 0.66))
                line(p(0.2, 0.8), p(0.8, 0.8))
                path.stroke()
            case .sparkle:
                let star = UIBezierPath()
                star.move(to: p(0.42, 0.1)); star.addLine(to: p(0.52, 0.38)); star.addLine(to: p(0.8, 0.48))
                star.addLine(to: p(0.52, 0.58)); star.addLine(to: p(0.42, 0.86)); star.addLine(to: p(0.32, 0.58))
                star.addLine(to: p(0.04, 0.48)); star.addLine(to: p(0.32, 0.38)); star.close()
                star.fill()
                UIBezierPath(ovalIn: CGRect(x: 0.7 * s, y: 0.14 * s, width: 0.14 * s, height: 0.14 * s)).fill()
            case .share:
                line(p(0.5, 0.7), p(0.5, 0.24))
                path.move(to: p(0.34, 0.4)); path.addLine(to: p(0.5, 0.24)); path.addLine(to: p(0.66, 0.4))
                path.move(to: p(0.24, 0.52)); path.addLine(to: p(0.24, 0.8)); path.addLine(to: p(0.76, 0.8)); path.addLine(to: p(0.76, 0.52))
                path.stroke()
            case .search:
                path.append(UIBezierPath(ovalIn: CGRect(x: 0.16 * s, y: 0.16 * s, width: 0.5 * s, height: 0.5 * s)))
                line(p(0.62, 0.62), p(0.84, 0.84))
                path.stroke()
            case .refresh:
                path.append(UIBezierPath(arcCenter: CGPoint(x: 0.5 * s, y: 0.5 * s), radius: 0.3 * s,
                                         startAngle: -.pi / 3, endAngle: CGFloat.pi * 1.25, clockwise: true))
                path.move(to: p(0.66, 0.2)); path.addLine(to: p(0.68, 0.42)); path.addLine(to: p(0.48, 0.34))
                path.stroke()
            case .doc:
                path.move(to: p(0.26, 0.14)); path.addLine(to: p(0.62, 0.14)); path.addLine(to: p(0.76, 0.3))
                path.addLine(to: p(0.76, 0.86)); path.addLine(to: p(0.26, 0.86)); path.close()
                line(p(0.36, 0.48), p(0.66, 0.48)); line(p(0.36, 0.64), p(0.66, 0.64))
                path.stroke()
            }
        }
    }
}

// MARK: - 文本

enum ZYText {
    static func label(_ text: String, size: CGFloat = 15, weight: UIFont.Weight = .regular,
                      color: UIColor, lines: Int = 0) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = UIFont.systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.numberOfLines = lines
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }

    /// 等宽字体（代码、表格、时间）。
    static func mono(_ size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont {
        UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }
}

// MARK: - 卡片

/// 圆角卡片：表面色 + 细边 + 淡阴影，里面自带一个竖排 stack。
final class ZYCard: UIView {
    let stack: UIStackView

    init(pal: Palette, radius: CGFloat = 14, inset: CGFloat = 16, spacing: CGFloat = 12) {
        stack = UIStackView()
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = spacing
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset)
        ])
        zyCardStyle(pal, radius: radius)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func add(_ view: UIView) { stack.addArrangedSubview(view) }
}

extension UIView {
    /// 给任意视图套上卡片外观。
    func zyCardStyle(_ pal: Palette, radius: CGFloat = 14) {
        backgroundColor = pal.surface
        layer.cornerRadius = radius
        layer.borderWidth = 1
        layer.borderColor = pal.line.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.06
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 2)
        clipsToBounds = false
    }

    /// 给任意视图套上圆角 + 细边（不垫底色）。
    func zyBordered(_ pal: Palette, radius: CGFloat = 12, lineWidth: CGFloat = 1) {
        layer.cornerRadius = radius
        layer.borderWidth = lineWidth
        layer.borderColor = pal.line.cgColor
        clipsToBounds = true
    }
}

// MARK: - 按钮

/// 胶囊按钮：prominent = 主题色实底白字；plain = 淡染底主题色字；danger = 危险色。
final class ZYButton: UIButton {
    enum Style { case prominent, plain, danger }

    private let style: Style
    private var pal: Palette
    private let iconName: ZYIcon?

    init(_ title: String, style: Style = .prominent, icon: ZYIcon? = nil, pal: Palette,
         fontSize: CGFloat = 16) {
        self.style = style
        self.pal = pal
        self.iconName = icon
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        titleLabel?.font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        layer.cornerRadius = 20
        clipsToBounds = true
        contentEdgeInsets = UIEdgeInsets(top: 11, left: 20, bottom: 11, right: 20)
        apply(title: title)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    /// 换主题后重画。
    func restyle(_ pal: Palette) {
        self.pal = pal
        apply(title: currentTitle ?? "")
    }

    private func apply(title: String) {
        let fg: UIColor
        switch style {
        case .prominent:
            backgroundColor = pal.primary
            fg = .white
        case .plain:
            backgroundColor = pal.primary.withAlphaComponent(0.14)
            fg = pal.primary
        case .danger:
            backgroundColor = pal.bad.withAlphaComponent(0.16)
            fg = pal.bad
        }
        setTitle(title, for: .normal)
        setTitleColor(fg, for: .normal)
        setTitleColor(fg.withAlphaComponent(0.5), for: .disabled)
        if let iconName {
            let img = iconName.image(size: 16, color: fg, weight: 2)
            setImage(img, for: .normal)
            imageEdgeInsets = UIEdgeInsets(top: 0, left: -6, bottom: 0, right: 6)
        } else {
            setImage(nil, for: .normal)
        }
        alpha = isEnabled ? 1 : 0.45
    }

    override var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.45 }
    }

    override var isHighlighted: Bool {
        didSet { transform = isHighlighted ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity }
    }
}

/// 小号胶囊按钮（工具条 / 判分卡里用）。
final class ZYSmallButton: UIButton {
    init(_ title: String, icon: ZYIcon? = nil, prominent: Bool = false, pal: Palette) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        layer.cornerRadius = 15
        clipsToBounds = true
        contentEdgeInsets = UIEdgeInsets(top: 7, left: 12, bottom: 7, right: 12)
        backgroundColor = prominent ? pal.primary : pal.primary.withAlphaComponent(0.14)
        let fg: UIColor = prominent ? .white : pal.primary
        setTitle(title, for: .normal)
        setTitleColor(fg, for: .normal)
        if let icon {
            setImage(icon.image(size: 14, color: fg, weight: 2), for: .normal)
            imageEdgeInsets = UIEdgeInsets(top: 0, left: -5, bottom: 0, right: 5)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }
}

/// 圆形图标按钮。
final class ZYIconButton: UIButton {
    init(_ icon: ZYIcon, pal: Palette, size: CGFloat = 34) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = pal.primary.withAlphaComponent(0.14)
        layer.cornerRadius = size / 2
        clipsToBounds = true
        setImage(icon.image(size: size * 0.5, color: pal.primary, weight: 2), for: .normal)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }
}

/// 筛选 / 工具切换胶囊：on = 主题色实底，off = 淡染。
final class ZYChip: UIButton {
    private var pal: Palette
    private let title: String
    var on: Bool { didSet { restyle() } }

    init(_ title: String, on: Bool, pal: Palette) {
        self.pal = pal
        self.title = title
        self.on = on
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: on ? .semibold : .medium)
        layer.cornerRadius = 15
        clipsToBounds = true
        contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        restyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func restyle(_ newPal: Palette? = nil) {
        if let newPal { pal = newPal }
        backgroundColor = on ? pal.primary : pal.primary.withAlphaComponent(0.14)
        setTitle(title, for: .normal)
        setTitleColor(on ? .white : pal.primary, for: .normal)
    }
}

/// 行内小标签。
final class ZYTag: UILabel {
    init(_ text: String, color: UIColor, filled: Bool = false) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        self.text = text
        font = UIFont.systemFont(ofSize: 11, weight: .medium)
        textColor = filled ? .white : color
        backgroundColor = filled ? color : color.withAlphaComponent(0.18)
        layer.cornerRadius = 9
        clipsToBounds = true
        textAlignment = .center
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: s.width + 16, height: 20)
    }
}

// MARK: - 设置行

/// 一行设置：左边标签，右边控件；divider = 是否画底部分隔线。
final class ZYRow: UIView {
    let trailing: UIStackView

    init(label: String, divider: Bool = true, pal: Palette, trailingView: UIView? = nil) {
        trailing = UIStackView()
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let title = ZYText.label(label, size: 15, color: pal.dark ? .white : UIColor(hex: 0x1A1A1A))
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        trailing.axis = .horizontal
        trailing.spacing = 8
        trailing.alignment = .center
        trailing.translatesAutoresizingMaskIntoConstraints = false
        addSubview(title)
        addSubview(trailing)
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -8),
            trailing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            trailing.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 46)
        ])
        if let trailingView { trailing.addArrangedSubview(trailingView) }
        if divider {
            let line = UIView()
            line.backgroundColor = pal.line
            line.translatesAutoresizingMaskIntoConstraints = false
            addSubview(line)
            NSLayoutConstraint.activate([
                line.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
                line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
                line.trailingAnchor.constraint(equalTo: trailingAnchor),
                line.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }
}

/// 带小标题的输入框块。
final class ZYField: UIView {
    let field: UITextField

    init(title: String, placeholder: String, pal: Palette, secure: Bool = false, keyboard: UIKeyboardType = .default) {
        field = UITextField()
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let l = ZYText.label(title, size: 12, color: pal.dark ? UIColor(hex: 0xA0A8B8) : UIColor(hex: 0x6B7280))
        field.translatesAutoresizingMaskIntoConstraints = false
        field.placeholder = placeholder
        field.font = UIFont.systemFont(ofSize: 15)
        field.textColor = pal.dark ? .white : UIColor(hex: 0x1A1A1A)
        field.backgroundColor = pal.surface2
        field.layer.cornerRadius = 10
        field.borderStyle = .none
        field.isSecureTextEntry = secure
        field.keyboardType = keyboard
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        let pad = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        field.leftView = pad
        field.leftViewMode = .always
        addSubview(l)
        addSubview(field)
        NSLayoutConstraint.activate([
            l.topAnchor.constraint(equalTo: topAnchor),
            l.leadingAnchor.constraint(equalTo: leadingAnchor),
            l.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.topAnchor.constraint(equalTo: l.bottomAnchor, constant: 6),
            field.leadingAnchor.constraint(equalTo: leadingAnchor),
            field.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.heightAnchor.constraint(equalToConstant: 40),
            field.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }
}

// MARK: - 空状态 / 进度条

final class ZYEmptyState: UIView {
    init(icon: ZYIcon, title: String, hint: String, pal: Palette) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let iv = UIImageView(image: icon.image(size: 44, color: pal.dark ? UIColor(hex: 0x8A93A6) : UIColor(hex: 0x9AA3B2), weight: 1.8))
        iv.contentMode = .center
        iv.translatesAutoresizingMaskIntoConstraints = false
        let t = ZYText.label(title, size: 17, weight: .semibold, color: pal.dark ? .white : UIColor(hex: 0x1A1A1A))
        t.textAlignment = .center
        let h = ZYText.label(hint, size: 13, color: pal.dark ? UIColor(hex: 0xA0A8B8) : UIColor(hex: 0x6B7280))
        h.textAlignment = .center
        let stack = UIStackView(arrangedSubviews: [iv, t, h])
        stack.axis = .vertical
        stack.spacing = 10
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }
}

final class ZYProgressBar: UIView {
    private let fill = UIView()
    private var ratio: CGFloat = 0

    init(pal: Palette) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = pal.fill
        layer.cornerRadius = 2.5
        clipsToBounds = true
        fill.backgroundColor = pal.primary
        fill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fill)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 5),
            fill.topAnchor.constraint(equalTo: topAnchor),
            fill.bottomAnchor.constraint(equalTo: bottomAnchor),
            fill.leadingAnchor.constraint(equalTo: leadingAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func setProgress(_ value: Double, total: Double, animated: Bool = true) {
        ratio = total > 0 ? CGFloat(min(1, max(0, value / total))) : 0
        let w = max(6, bounds.width * ratio)
        if animated {
            UIView.animate(withDuration: 0.25) { self.fill.frame.size.width = w }
        } else {
            fill.frame.size.width = w
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fill.frame = CGRect(x: 0, y: 0, width: max(6, bounds.width * ratio), height: bounds.height)
    }
}

// MARK: - 主题应用

enum ZYTheme {
    /// 全局外观：导航栏 / 标签栏 / 窗口底色跟着主题走。
    static func apply(_ pal: Palette) {
        let nav = UINavigationBar.appearance()
        nav.barTintColor = pal.surface
        nav.tintColor = pal.primary
        nav.isTranslucent = false
        let tab = UITabBar.appearance()
        tab.barTintColor = pal.surface
        tab.tintColor = pal.primary
        tab.isTranslucent = false
        for w in UIApplication.shared.windows {
            w.backgroundColor = pal.bg
            w.tintColor = pal.primary
        }
    }

    /// 文字主色 / 次色：iOS 12 没有系统深浅色，主题自带 dark 标记。
    static func text(_ pal: Palette) -> UIColor { pal.dark ? .white : UIColor(hex: 0x1A1A1A) }
    static func subText(_ pal: Palette) -> UIColor { pal.dark ? UIColor(hex: 0xA0A8B8) : UIColor(hex: 0x6B7280) }
}
