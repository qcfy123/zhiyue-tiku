//
//  SettingsViewController.swift
//  智阅题库 · 旧版（iOS 12）· 设置
//
//  界面只负责摆放与绑定：设置副本（draft）点「保存」才整份写回 AppStore；
//  外观类（主题 / 跟随系统 / 减弱动画 / 仅用 Apple Pencil）以及跑同步 / 测试连接前即改即存。
//  API Key 与 WebDAV 密码只进钥匙串，不进 settings、不进导出备份。
//

import UIKit

// MARK: - 私有控件

private enum SettingsKit {
    /// 横排小工具条。
    static func hstack(_ views: [UIView], spacing: CGFloat = 10) -> UIStackView {
        let s = UIStackView(arrangedSubviews: views)
        s.axis = .horizontal
        s.spacing = spacing
        s.alignment = .center
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }

    /// 弹性占位：把后面的控件顶到右边。
    static func spacer() -> UIView {
        let v = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.setContentHuggingPriority(UILayoutPriority(rawValue: 1), for: .horizontal)
        v.setContentCompressionResistancePriority(UILayoutPriority(rawValue: 1), for: .horizontal)
        return v
    }

    /// 菜单胶囊右边的上下箭头（iOS 12 没有 SF Symbols）。
    static func upDown(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 10, height: 12)).image { _ in
            color.setStroke()
            let p = UIBezierPath()
            p.lineWidth = 1.6
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            p.move(to: CGPoint(x: 2, y: 4.5)); p.addLine(to: CGPoint(x: 5, y: 1.5)); p.addLine(to: CGPoint(x: 8, y: 4.5))
            p.move(to: CGPoint(x: 2, y: 7.5)); p.addLine(to: CGPoint(x: 5, y: 10.5)); p.addLine(to: CGPoint(x: 8, y: 7.5))
            p.stroke()
        }
    }
}

/// 分组：小标题 + 圆角卡片。行自带左右内边距，卡片本身不再垫。
private final class SettingsGroup: UIView {
    private let card: ZYCard

    init(title: String, pal: Palette) {
        card = ZYCard(pal: pal, radius: 16, inset: 0, spacing: 0)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let t = ZYText.label(title, size: 13, weight: .semibold, color: ZYTheme.subText(pal))
        addSubview(t)
        addSubview(card)
        NSLayoutConstraint.activate([
            t.topAnchor.constraint(equalTo: topAnchor),
            t.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            t.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            card.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 8),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func add(_ view: UIView) { card.add(view) }
}

/// 整行自定义内容（输入框、按钮、说明）：自带内边距与底部分隔线。
private final class SettingsBlock: UIView {
    let content = UIStackView()
    private var dividerLine: UIView?

    init(pal: Palette, divider: Bool = true, spacing: CGFloat = 8) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        content.axis = .vertical
        content.spacing = spacing
        content.alignment = .fill
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        var cs: [NSLayoutConstraint] = [
            content.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11)
        ]
        if divider {
            let line = UIView()
            line.backgroundColor = pal.line
            line.translatesAutoresizingMaskIntoConstraints = false
            addSubview(line)
            cs += [
                line.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
                line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
                line.trailingAnchor.constraint(equalTo: trailingAnchor),
                line.bottomAnchor.constraint(equalTo: bottomAnchor)
            ]
            dividerLine = line
        }
        NSLayoutConstraint.activate(cs)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func setDivider(_ on: Bool) { dividerLine?.isHidden = !on }
}

/// 说明文字块。
private final class SettingsNote: UIView {
    private let label: UILabel
    private var dividerLine: UIView?

    var text: String {
        get { label.text ?? "" }
        set { label.text = newValue }
    }

    init(text: String, pal: Palette, divider: Bool = false, tone: UIColor? = nil) {
        label = ZYText.label(text, size: 11, color: tone ?? ZYTheme.subText(pal))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        var cs: [NSLayoutConstraint] = [
            label.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11)
        ]
        if divider {
            let line = UIView()
            line.backgroundColor = pal.line
            line.translatesAutoresizingMaskIntoConstraints = false
            addSubview(line)
            cs += [
                line.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
                line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
                line.trailingAnchor.constraint(equalTo: trailingAnchor),
                line.bottomAnchor.constraint(equalTo: bottomAnchor)
            ]
            dividerLine = line
        }
        NSLayoutConstraint.activate(cs)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func setDivider(_ on: Bool) { dividerLine?.isHidden = !on }
}

/// 整行可点的动作：图标 + 文字，主题色。
private final class SettingsActionRow: UIControl {
    private let action: () -> Void

    init(icon: ZYIcon, title: String, divider: Bool, pal: Palette, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let iv = UIImageView(image: icon.image(size: 18, color: pal.primary, weight: 2))
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.contentMode = .center
        let label = ZYText.label(title, size: 15, color: pal.primary)
        addSubview(iv)
        addSubview(label)
        var cs: [NSLayoutConstraint] = [
            iv.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            iv.centerYAnchor.constraint(equalTo: centerYAnchor),
            iv.widthAnchor.constraint(equalToConstant: 20),
            label.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 46)
        ]
        if divider {
            let line = UIView()
            line.backgroundColor = pal.line
            line.translatesAutoresizingMaskIntoConstraints = false
            addSubview(line)
            cs += [
                line.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
                line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
                line.trailingAnchor.constraint(equalTo: trailingAnchor),
                line.bottomAnchor.constraint(equalTo: bottomAnchor)
            ]
        }
        NSLayoutConstraint.activate(cs)
        addTarget(self, action: #selector(fire), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    @objc private func fire() { action() }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }
}

/// 步进控件：当前值 + 「− / +」。
private final class SettingsStepper: UIView {
    private let valueLabel = UILabel()
    private let minusButton: ZYIconButton
    private let plusButton: ZYIconButton
    private let lower: Double
    private let upper: Double
    private let step: Double
    private let format: (Double) -> String
    private let onChange: (Double) -> Void
    private var value: Double

    init(value: Double, lower: Double, upper: Double, step: Double, pal: Palette,
         format: @escaping (Double) -> String, onChange: @escaping (Double) -> Void) {
        self.value = value
        self.lower = lower
        self.upper = upper
        self.step = step
        self.format = format
        self.onChange = onChange
        minusButton = ZYIconButton(.minus, pal: pal, size: 30)
        plusButton = ZYIconButton(.plus, pal: pal, size: 30)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.font = ZYText.mono(13, weight: .semibold)
        valueLabel.textColor = pal.primary
        let stack = UIStackView(arrangedSubviews: [valueLabel, minusButton, plusButton])
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        minusButton.addTarget(self, action: #selector(stepDown), for: .touchUpInside)
        plusButton.addTarget(self, action: #selector(stepUp), for: .touchUpInside)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    private func refresh() {
        valueLabel.text = format(value)
        minusButton.isEnabled = value > lower + 0.0001
        minusButton.alpha = minusButton.isEnabled ? 1 : 0.4
        plusButton.isEnabled = value < upper - 0.0001
        plusButton.alpha = plusButton.isEnabled ? 1 : 0.4
    }

    @objc private func stepDown() { move(-1) }
    @objc private func stepUp() { move(1) }

    private func move(_ dir: Double) {
        // 先按步长取整再走一格：小数步进（温度）不会越走越歪。
        let n = ((value - lower) / step).rounded() + dir
        let next = min(upper, max(lower, lower + n * step))
        guard abs(next - value) > 0.0001 else { return }
        value = next
        refresh()
        onChange(next)
    }
}

/// 菜单胶囊：显示当前项，点开由页面弹选择面板。
private final class SettingsMenuPill: UIControl {
    var onTap: (() -> Void)?
    private let label: UILabel

    init(text: String, pal: Palette) {
        label = ZYText.label(text, size: 13, weight: .medium, color: pal.primary)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        backgroundColor = pal.primary.withAlphaComponent(0.14)
        layer.cornerRadius = 15
        clipsToBounds = true
        let iv = UIImageView(image: SettingsKit.upDown(pal.primary))
        iv.translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView(arrangedSubviews: [label, iv])
        stack.axis = .horizontal
        stack.spacing = 4
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10)
        ])
        addTarget(self, action: #selector(fire), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func setText(_ text: String) { label.text = text }

    @objc private func fire() { onTap?() }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.6 : 1 } }
}

/// 主题行右边的渐变圆点。
private final class SettingsThemeDot: UIView {
    private let gradient = CAGradientLayer()

    init(pal: Palette) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        gradient.colors = [pal.gradStart.cgColor, pal.gradEnd.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.insertSublayer(gradient, at: 0)
        layer.cornerRadius = 11
        layer.borderWidth = 1
        layer.borderColor = (pal.dark ? UIColor.white : UIColor.black).withAlphaComponent(0.15).cgColor
        clipsToBounds = true
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 22),
            heightAnchor.constraint(equalToConstant: 22)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = bounds
    }
}

/// 抓到的模型列表：点一个填进「模型名」。
private final class SettingsModelsViewController: ZYTableViewController {
    private let models: [String]
    private let current: String
    private let onPick: (String) -> Void

    init(models: [String], current: String, onPick: @escaping (String) -> Void) {
        self.models = models
        self.current = current
        self.onPick = onPick
        super.init(style: .plain)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "选择模型"
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            image: ZYIcon.cross.image(size: 18, color: pal.primary, weight: 2).withRenderingMode(.alwaysOriginal),
            style: .plain, target: self, action: #selector(closeTapped))
    }

    override func applyTheme() { tableView.reloadData() }

    @objc private func closeTapped() { dismiss(animated: true, completion: nil) }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { models.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        let m = models[indexPath.row]
        cell.textLabel?.text = m
        cell.textLabel?.font = UIFont.systemFont(ofSize: 13)
        cell.textLabel?.textColor = ZYTheme.text(pal)
        cell.backgroundColor = pal.surface
        cell.tintColor = pal.primary
        cell.accessoryType = (m == current) ? .checkmark : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        onPick(models[indexPath.row])
    }
}

// MARK: - 设置页

final class SettingsViewController: ZYViewController, UIDocumentPickerDelegate, UITextViewDelegate {

    // MARK: - 设置副本

    var draft = Settings()
    /// 关掉「跟随系统」时回退到的那套主题（最近一次手动选的）。
    private var lastPick = "light"
    /// 只在首次进页时从 AppStore 取一次，之后不覆盖用户正在改的内容。
    private var loaded = false

    // MARK: - AI 辅导

    /// API Key 输入框：只写钥匙串，保存后立即清空，不留在内存里。
    private var aiKeyInput = ""
    private var aiKeySaved = false
    private var aiMsg = ""
    private var aiModels: [String] = []
    private var aiWorking = false

    // MARK: - WebDAV

    /// WebDAV 密码输入框：只存钥匙串，保存后立即清空。
    private var davPassInput = ""
    private var davKeySaved = false

    // MARK: - 页面

    private var pageStack: UIStackView!
    private var built = false
    private var builtPalId = ""
    private var builtTheme = ""

    private var tagSeed = 0
    private var tapHandlers: [Int: () -> Void] = [:]
    private var switchHandlers: [Int: (Bool) -> Void] = [:]
    private var fieldHandlers: [Int: (String) -> Void] = [:]

    // 重画后重新赋值
    private var aiBaseNoteLabel: UILabel?
    private var modelField: UITextField?
    private var aiFetchButton: ZYSmallButton?
    private var aiKeyField: UITextField?
    private var aiKeyStateLabel: UILabel?
    private var systemTextView: UITextView?
    private var aiTestButton: ZYSmallButton?
    private var aiButtonBlock: SettingsBlock?
    private var aiMsgNote: SettingsNote?
    private var davBlock: SettingsBlock?
    private var davPassField: UITextField?
    private var davPassStateLabel: UILabel?
    private var davClearButton: ZYSmallButton?
    private var syncButtonBlock: SettingsBlock?
    private var syncButtons: [ZYSmallButton] = []
    private var workingBlock: SettingsBlock?
    private var syncReportNote: SettingsNote?
    private var lastUploadNote: SettingsNote?
    private var loadNoticeNote: SettingsNote?
    private var saveErrorNote: SettingsNote?

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "设置"
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "保存", style: .plain,
                                                            target: self, action: #selector(onSave))
        let made = makeScrollStack(spacing: 16, inset: UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16))
        pageStack = made.stack
        rebuild()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !loaded {
            // 进页：把库里的设置取进副本，并读一次钥匙串状态（钥匙串本身不跟设置走）。
            loaded = true
            draft = store.settings
            aiKeySaved = !SecretStore.aiKey.isEmpty
            davKeySaved = !SecretStore.webdavPassword.isEmpty
            rebuild()
            return
        }
        applyTheme()
    }

    override func applyTheme() {
        guard isViewLoaded, pageStack != nil else { return }
        // 主题可能在二级菜单里换过：副本与「最近一次手动选的主题」跟着库里走。
        let t = store.settings.theme
        draft.theme = t
        if t != "auto" { lastPick = t }
        if !built || builtPalId != pal.id || builtTheme != draft.theme {
            rebuild()
        } else {
            refreshDynamic()
        }
    }

    // MARK: - 搭建

    private func rebuild() {
        built = true
        builtPalId = pal.id
        builtTheme = draft.theme
        tagSeed = 0
        tapHandlers.removeAll()
        switchHandlers.removeAll()
        fieldHandlers.removeAll()
        aiBaseNoteLabel = nil
        modelField = nil
        aiFetchButton = nil
        aiKeyField = nil
        aiKeyStateLabel = nil
        systemTextView = nil
        aiTestButton = nil
        aiButtonBlock = nil
        aiMsgNote = nil
        davBlock = nil
        davPassField = nil
        davPassStateLabel = nil
        davClearButton = nil
        syncButtonBlock = nil
        syncButtons = []
        workingBlock = nil
        syncReportNote = nil
        lastUploadNote = nil
        loadNoticeNote = nil
        saveErrorNote = nil

        for v in pageStack.arrangedSubviews {
            pageStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        pageStack.addArrangedSubview(makeAppearanceGroup())
        pageStack.addArrangedSubview(makePracticeGroup())
        pageStack.addArrangedSubview(makeExamGroup())
        pageStack.addArrangedSubview(makeHandGroup())
        pageStack.addArrangedSubview(makeGradingGroup())
        pageStack.addArrangedSubview(makeWrongGroup())
        pageStack.addArrangedSubview(makeAIGroup())
        pageStack.addArrangedSubview(makeSyncGroup())
        pageStack.addArrangedSubview(makeDataGroup())
        refreshDynamic()
    }

    /// 主题 / 钥匙串状态 / 同步状态变了：只刷会变的那几处，不动正在输入的框。
    private func refreshDynamic() {
        aiBaseNoteLabel?.text = "实际请求：" + aiBaseShown
        aiFetchButton?.setTitle(aiWorking ? "正在请求…" : "抓取模型列表", for: .normal)
        aiFetchButton?.isEnabled = !aiWorking
        aiFetchButton?.alpha = aiWorking ? 0.45 : 1
        aiTestButton?.isEnabled = !aiWorking
        aiTestButton?.alpha = aiWorking ? 0.45 : 1
        aiKeyStateLabel?.text = aiKeySaved ? "Key 状态：已保存" : "Key 状态：未保存"
        aiMsgNote?.text = aiMsg
        aiMsgNote?.isHidden = aiMsg.isEmpty
        aiButtonBlock?.setDivider(!aiMsg.isEmpty)

        davBlock?.isHidden = draft.sync.provider != "webdav"
        davPassStateLabel?.text = davKeySaved ? "密码状态：已保存（钥匙串）" : "密码状态：未保存"
        davClearButton?.isHidden = !davKeySaved
        let working = store.busy
        let report = store.syncReport
        let last = store.settings.sync.lastUpload
        let canSync = !working && draft.sync.provider == "webdav"
        for b in syncButtons {
            b.isEnabled = canSync
            b.alpha = canSync ? 1 : 0.45
        }
        syncButtonBlock?.setDivider(working || !report.isEmpty || !last.isEmpty)
        workingBlock?.isHidden = !working
        workingBlock?.setDivider(!report.isEmpty || !last.isEmpty)
        syncReportNote?.text = report
        syncReportNote?.isHidden = report.isEmpty
        syncReportNote?.setDivider(!last.isEmpty)
        lastUploadNote?.text = "上次上传：" + last
        lastUploadNote?.isHidden = last.isEmpty

        loadNoticeNote?.text = store.loadNotice
        loadNoticeNote?.isHidden = store.loadNotice.isEmpty
        saveErrorNote?.text = store.saveError ?? ""
        saveErrorNote?.isHidden = store.saveError == nil
    }

    // MARK: - 行工厂

    private func nextTag() -> Int {
        tagSeed += 1
        return tagSeed
    }

    private func makeRow(label: String, divider: Bool = true, trailing: UIView?) -> ZYRow {
        let r = ZYRow(label: label, divider: divider, pal: pal, trailingView: trailing)
        // 右边控件按内容定宽，多出来的宽度全部给左边的标签。
        r.trailing.setContentHuggingPriority(.required, for: .horizontal)
        r.trailing.setContentCompressionResistancePriority(.required, for: .horizontal)
        return r
    }

    private func toggleRow(_ label: String, divider: Bool = true, on: Bool,
                           change: @escaping (Bool) -> Void) -> UIView {
        let sw = UISwitch()
        sw.translatesAutoresizingMaskIntoConstraints = false
        sw.onTintColor = pal.primary
        sw.isOn = on
        let tag = nextTag()
        switchHandlers[tag] = change
        sw.tag = tag
        sw.addTarget(self, action: #selector(onSwitch(_:)), for: .valueChanged)
        return makeRow(label: label, divider: divider, trailing: sw)
    }

    private func stepperRow(_ label: String, value: Double, lower: Double, upper: Double, step: Double,
                            divider: Bool = true, format: @escaping (Double) -> String,
                            change: @escaping (Double) -> Void) -> UIView {
        let st = SettingsStepper(value: value, lower: lower, upper: upper, step: step, pal: pal,
                                 format: format, onChange: change)
        return makeRow(label: label, divider: divider, trailing: st)
    }

    private func menuRow(_ label: String, divider: Bool = true, options: [String], selection: String,
                         name: @escaping (String) -> String, pick: @escaping (String) -> Void) -> UIView {
        let pill = SettingsMenuPill(text: name(selection), pal: pal)
        pill.onTap = { [weak self, weak pill] in
            guard let self = self, let pill = pill else { return }
            self.presentMenu(label, options: options, name: name) { picked in
                pill.setText(name(picked))
                pick(picked)
                self.refreshDynamic()
            }
        }
        return makeRow(label: label, divider: divider, trailing: pill)
    }

    private func smallButton(_ title: String, icon: ZYIcon? = nil, action: @escaping () -> Void) -> ZYSmallButton {
        let b = ZYSmallButton(title, icon: icon, pal: pal)
        let tag = nextTag()
        tapHandlers[tag] = action
        b.tag = tag
        b.addTarget(self, action: #selector(onTap(_:)), for: .touchUpInside)
        return b
    }

    /// 整行可点（主题行）：动作记在行自己的 tag 上。
    private func tapRow(_ row: UIView, action: @escaping () -> Void) {
        let tag = nextTag()
        tapHandlers[tag] = action
        row.tag = tag
        row.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(onRowTap(_:))))
    }

    /// 往块里加一个输入框，返回它的 textField（需要时由调用方留着改文本）。
    @discardableResult
    private func addField(_ block: SettingsBlock, title: String, placeholder: String, text: String,
                          secure: Bool = false, keyboard: UIKeyboardType = .default,
                          change: @escaping (String) -> Void) -> UITextField {
        let f = ZYField(title: title, placeholder: placeholder, pal: pal, secure: secure, keyboard: keyboard)
        f.field.text = text
        let tag = nextTag()
        fieldHandlers[tag] = change
        f.field.tag = tag
        f.field.addTarget(self, action: #selector(onField(_:)), for: .editingChanged)
        block.content.addArrangedSubview(f)
        return f.field
    }

    private func presentMenu(_ title: String, options: [String], name: (String) -> String,
                             pick: @escaping (String) -> Void) {
        let sheet = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for o in options {
            sheet.addAction(UIAlertAction(title: name(o), style: .default) { _ in pick(o) })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
            pop.permittedArrowDirections = []
        }
        present(sheet, animated: true, completion: nil)
    }

    // MARK: - 外观与阅读

    private func makeAppearanceGroup() -> UIView {
        let g = SettingsGroup(title: "外观与阅读", pal: pal)
        let trailing = SettingsKit.hstack([
            SettingsThemeDot(pal: Themes.of(draft.theme)),
            ZYText.label(themeName, size: 13, color: ZYTheme.subText(pal)),
            UIImageView(image: ZYIcon.chevronRight.image(size: 12, color: ZYTheme.subText(pal), weight: 2))
        ], spacing: 8)
        let themeRow = makeRow(label: "主题", divider: true, trailing: trailing)
        tapRow(themeRow) { [weak self] in self?.pushThemePicker() }
        g.add(themeRow)
        g.add(toggleRow("跟随系统深浅色", on: draft.theme == "auto") { [weak self] on in
            self?.setAutoTheme(on)
        })
        g.add(toggleRow("减弱动画", on: draft.reduceMotion) { [weak self] on in
            self?.setReduceMotion(on)
        })
        g.add(stepperRow("题目字号", value: draft.fontSize, lower: 12, upper: 24, step: 1, divider: false,
                         format: { String(format: "%.0f", $0) }) { [weak self] v in
            self?.draft.fontSize = v
        })
        return g
    }

    // MARK: - 练习 / 考试 / 手写

    private func makePracticeGroup() -> UIView {
        let g = SettingsGroup(title: "练习模式", pal: pal)
        g.add(toggleRow("选择后即时判分", on: draft.practice.instantFeedback) { [weak self] on in
            self?.draft.practice.instantFeedback = on
        })
        g.add(toggleRow("显示解析", on: draft.practice.showExplanation) { [weak self] on in
            self?.draft.practice.showExplanation = on
        })
        g.add(toggleRow("答错自动进错题集", on: draft.practice.autoCollectWrong) { [weak self] on in
            self?.draft.practice.autoCollectWrong = on
        })
        g.add(toggleRow("随机打乱题目顺序", on: draft.practice.shuffleQuestions) { [weak self] on in
            self?.draft.practice.shuffleQuestions = on
        })
        g.add(toggleRow("随机打乱选项（自动重映射答案）", on: draft.practice.shuffleOptions) { [weak self] on in
            self?.draft.practice.shuffleOptions = on
        })
        g.add(toggleRow("显示题号抽屉", divider: false, on: draft.practice.showNav) { [weak self] on in
            self?.draft.practice.showNav = on
        })
        return g
    }

    private func makeExamGroup() -> UIView {
        let g = SettingsGroup(title: "考试模式", pal: pal)
        g.add(stepperRow("限时", value: Double(draft.exam.duration), lower: 5, upper: 240, step: 5,
                         format: { String(Int($0)) + " 分钟" }) { [weak self] v in
            self?.draft.exam.duration = Int(v)
        })
        g.add(toggleRow("随机打乱题目顺序", on: draft.exam.shuffleQuestions) { [weak self] on in
            self?.draft.exam.shuffleQuestions = on
        })
        g.add(toggleRow("随机打乱选项（自动重映射答案）", on: draft.exam.shuffleOptions) { [weak self] on in
            self?.draft.exam.shuffleOptions = on
        })
        g.add(toggleRow("显示题号抽屉", on: draft.exam.showNav) { [weak self] on in
            self?.draft.exam.showNav = on
        })
        g.add(toggleRow("交卷前二次确认", on: draft.exam.confirmSubmit) { [weak self] on in
            self?.draft.exam.confirmSubmit = on
        })
        g.add(toggleRow("倒计时结束自动交卷", divider: false, on: draft.exam.autoSubmitOnTimeout) { [weak self] on in
            self?.draft.exam.autoSubmitOnTimeout = on
        })
        return g
    }

    private func makeHandGroup() -> UIView {
        let g = SettingsGroup(title: "手写板", pal: pal)
        g.add(toggleRow("仅用 Apple Pencil 书写（手指滑动平移画布）", divider: false, on: draft.handPenOnly) { [weak self] on in
            self?.setHandPenOnly(on)
        })
        return g
    }

    // MARK: - 判分规则

    private func makeGradingGroup() -> UIView {
        let g = SettingsGroup(title: "判分规则", pal: pal)
        g.add(toggleRow("填空题忽略大小写", on: draft.grading.fillIgnoreCase) { [weak self] on in
            self?.draft.grading.fillIgnoreCase = on
        })
        g.add(toggleRow("填空题忽略空格", on: draft.grading.fillIgnoreSpace) { [weak self] on in
            self?.draft.grading.fillIgnoreSpace = on
        })
        g.add(toggleRow("填空题全角转半角", on: draft.grading.fillFullWidth) { [weak self] on in
            self?.draft.grading.fillFullWidth = on
        })
        g.add(toggleRow("填空题按空给分", on: draft.grading.fillPartialScore) { [weak self] on in
            self?.draft.grading.fillPartialScore = on
        })
        g.add(toggleRow("填空题宽松匹配（包含即算对）", on: draft.grading.fillLoose) { [weak self] on in
            self?.draft.grading.fillLoose = on
        })
        g.add(toggleRow("多选题漏选给一半分", on: draft.grading.multiPartialScore) { [weak self] on in
            self?.draft.grading.multiPartialScore = on
        })
        g.add(toggleRow("判断题接受 A / B 作答", on: draft.grading.judgeAcceptAB) { [weak self] on in
            self?.draft.grading.judgeAcceptAB = on
        })
        g.add(menuRow("简答题批改", options: ["auto", "manual"], selection: draft.grading.shortMode,
                      name: { $0 == "auto" ? "关键词自动" : "人工批阅" }) { [weak self] v in
            self?.draft.grading.shortMode = v
        })
        g.add(menuRow("简答给分方式", options: ["ratio", "threshold"], selection: draft.grading.shortGiveMode,
                      name: { $0 == "ratio" ? "按命中比例" : "达阈值给满分" }) { [weak self] v in
            self?.draft.grading.shortGiveMode = v
        })
        g.add(stepperRow("及格阈值", value: draft.grading.shortPassRatio, lower: 0, upper: 100, step: 5,
                         format: { String(format: "%.0f%%", $0) }) { [weak self] v in
            self?.draft.grading.shortPassRatio = v
        })
        g.add(menuRow("关键词拆分", options: ["auto", "pipe", "sentence"], selection: draft.grading.keywordSplit,
                      name: { ["auto": "自动", "pipe": "按竖线", "sentence": "按分号/换行"][$0] ?? $0 }) { [weak self] v in
            self?.draft.grading.keywordSplit = v
        })
        g.add(toggleRow("填空题 AI 批改", on: draft.grading.aiFill) { [weak self] on in
            self?.draft.grading.aiFill = on
        })
        g.add(toggleRow("大题 AI 批改", on: draft.grading.aiShort) { [weak self] on in
            self?.draft.grading.aiShort = on
        })
        g.add(menuRow("AI 复核范围", divider: false, options: ["rescue", "always"],
                      selection: draft.grading.aiReviewMode,
                      name: { $0 == "rescue" ? "仅复核判错的题" : "全部交 AI" }) { [weak self] v in
            self?.draft.grading.aiReviewMode = v
        })
        return g
    }

    // MARK: - 错题集

    private func makeWrongGroup() -> UIView {
        let g = SettingsGroup(title: "错题集", pal: pal)
        g.add(toggleRow("自动收集错题", on: draft.wrong.autoCollect) { [weak self] on in
            self?.draft.wrong.autoCollect = on
        })
        g.add(toggleRow("同一套卷同题只留一条", on: draft.wrong.dedupe) { [weak self] on in
            self?.draft.wrong.dedupe = on
        })
        g.add(stepperRow("错题上限", value: Double(draft.wrong.maxItems), lower: 100, upper: 5000, step: 100,
                         format: { String(Int($0)) + " 条" }) { [weak self] v in
            self?.draft.wrong.maxItems = Int(v)
        })
        g.add(SettingsActionRow(icon: .sparkle, title: "清理已掌握的错题", divider: false, pal: pal) { [weak self] in
            self?.clearMastered()
        })
        return g
    }

    // MARK: - AI 辅导

    private func makeAIGroup() -> UIView {
        let g = SettingsGroup(title: "AI 辅导", pal: pal)

        g.add(menuRow("接口格式", options: AIClient.formats.map { $0.id }, selection: draft.ai.format,
                      name: { AIClient.formatName($0) }) { [weak self] v in
            self?.draft.ai.format = v
        })

        let baseBlock = SettingsBlock(pal: pal, divider: true)
        addField(baseBlock, title: "Base URL（留空用默认）", placeholder: "https://…",
                 text: draft.ai.base, keyboard: .URL) { [weak self] v in
            self?.draft.ai.base = v
            self?.refreshDynamic()
        }
        let baseNote = ZYText.label("实际请求：" + aiBaseShown, size: 11, color: ZYTheme.subText(pal))
        baseBlock.content.addArrangedSubview(baseNote)
        aiBaseNoteLabel = baseNote
        g.add(baseBlock)

        let modelBlock = SettingsBlock(pal: pal, divider: true)
        modelField = addField(modelBlock, title: "模型名", placeholder: "如 gpt-4o-mini",
                              text: draft.ai.model) { [weak self] v in
            self?.draft.ai.model = v
        }
        let fetch = smallButton(aiWorking ? "正在请求…" : "抓取模型列表", icon: .refresh) { [weak self] in
            self?.fetchModels()
        }
        aiFetchButton = fetch
        modelBlock.content.addArrangedSubview(SettingsKit.hstack([fetch, SettingsKit.spacer()]))
        g.add(modelBlock)

        let keyBlock = SettingsBlock(pal: pal, divider: true)
        aiKeyField = addField(keyBlock, title: "API Key（只存本机钥匙串）", placeholder: "sk-…",
                              text: aiKeyInput, secure: true) { [weak self] v in
            self?.aiKeyInput = v
        }
        let keyState = ZYText.label(aiKeySaved ? "Key 状态：已保存" : "Key 状态：未保存",
                                    size: 11, color: ZYTheme.subText(pal))
        aiKeyStateLabel = keyState
        let keySave = smallButton("保存") { [weak self] in self?.saveAIKey() }
        keyBlock.content.addArrangedSubview(SettingsKit.hstack([keyState, SettingsKit.spacer(), keySave]))
        g.add(keyBlock)

        g.add(stepperRow("温度", value: draft.ai.temperature, lower: 0, upper: 2, step: 0.1,
                         format: { String(format: "%.1f", $0) }) { [weak self] v in
            self?.draft.ai.temperature = v
        })

        let sysBlock = SettingsBlock(pal: pal, divider: true)
        sysBlock.content.addArrangedSubview(ZYText.label("人设 / 讲解要求", size: 12, color: ZYTheme.subText(pal)))
        let tv = UITextView()
        tv.translatesAutoresizingMaskIntoConstraints = false
        tv.font = UIFont.systemFont(ofSize: 13)
        tv.textColor = ZYTheme.text(pal)
        tv.backgroundColor = pal.surface2
        tv.layer.cornerRadius = 10
        tv.layer.borderWidth = 1
        tv.layer.borderColor = pal.line.cgColor
        tv.text = draft.ai.system
        tv.delegate = self
        tv.isScrollEnabled = false
        tv.heightAnchor.constraint(greaterThanOrEqualToConstant: 92).isActive = true
        systemTextView = tv
        sysBlock.content.addArrangedSubview(tv)
        g.add(sysBlock)

        let btnBlock = SettingsBlock(pal: pal, divider: true)
        let test = smallButton("测试一下", icon: .bolt) { [weak self] in self?.testAI() }
        aiTestButton = test
        aiButtonBlock = btnBlock
        let clear = smallButton("清空对话", icon: .trash) { [weak self] in self?.clearAllChats() }
        btnBlock.content.addArrangedSubview(SettingsKit.hstack([test, clear, SettingsKit.spacer()]))
        g.add(btnBlock)

        let msg = SettingsNote(text: aiMsg, pal: pal)
        aiMsgNote = msg
        g.add(msg)

        g.add(SettingsNote(text: "配好之后，练习判分卡、成绩单的每一题、错题详情里都会出现「AI 讲解」，可以连续追问，聊天记录按题保存在本机（每 60 题滚动淘汰）。打开「判分规则」里的 AI 批改后，填空和大题会先按本地规则判一遍，再交给 AI 复核。Key 只存本机钥匙串，导出备份和云同步都不会带上它；换设备需要重新填一次。",
                           pal: pal))
        return g
    }

    // MARK: - WebDAV 云同步

    private func makeSyncGroup() -> UIView {
        let g = SettingsGroup(title: "WebDAV 云同步", pal: pal)
        g.add(toggleRow("启用云同步", on: draft.sync.enabled) { [weak self] on in
            self?.draft.sync.enabled = on
        })
        g.add(menuRow("方式", options: ["local", "webdav"], selection: draft.sync.provider,
                      name: { $0 == "local" ? "仅本机" : "WebDAV（坚果云等）" }) { [weak self] v in
            self?.draft.sync.provider = v
        })

        let block = SettingsBlock(pal: pal, divider: true, spacing: 10)
        addField(block, title: "服务器地址", placeholder: "如 https://dav.jianguoyun.com/dav",
                 text: draft.sync.davBase, keyboard: .URL) { [weak self] v in
            self?.draft.sync.davBase = v
        }
        addField(block, title: "账号", placeholder: "账号", text: draft.sync.davUser) { [weak self] v in
            self?.draft.sync.davUser = v
        }
        davPassField = addField(block, title: "密码 / 应用密码（已保存可留空）", placeholder: "密码",
                                text: davPassInput, secure: true) { [weak self] v in
            self?.davPassInput = v
        }
        let passState = ZYText.label(davKeySaved ? "密码状态：已保存（钥匙串）" : "密码状态：未保存",
                                     size: 11, color: ZYTheme.subText(pal))
        davPassStateLabel = passState
        let clearPass = smallButton("清除密码") { [weak self] in self?.clearDavPassword() }
        davClearButton = clearPass
        block.content.addArrangedSubview(SettingsKit.hstack([passState, SettingsKit.spacer(), clearPass]))
        addField(block, title: "云端根目录", placeholder: "zhiyue-tiku", text: draft.sync.davRoot) { [weak self] v in
            self?.draft.sync.davRoot = v
        }
        block.content.addArrangedSubview(ZYText.label(
            "原生版用系统网络层直连 WebDAV，不受浏览器跨域限制，也不需要中转。坚果云请先在「安全选项 → 添加应用密码」生成一个应用密码填入上面。密码只存系统钥匙串，不进 data.json、不进导出备份。",
            size: 11, color: ZYTheme.subText(pal)))
        davBlock = block
        g.add(block)

        let btnBlock = SettingsBlock(pal: pal, divider: true)
        let test = smallButton("测试", icon: .bolt) { [weak self] in self?.runSync("test") }
        let upload = smallButton("上传", icon: .share) { [weak self] in self?.runSync("upload") }
        let download = smallButton("下载", icon: .doc) { [weak self] in self?.runSync("download") }
        syncButtons = [test, upload, download]
        syncButtonBlock = btnBlock
        btnBlock.content.addArrangedSubview(SettingsKit.hstack([test, upload, download, SettingsKit.spacer()], spacing: 8))
        g.add(btnBlock)

        let workBlock = SettingsBlock(pal: pal, divider: true)
        let spinner = UIActivityIndicatorView(style: .gray)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.color = pal.primary
        spinner.startAnimating()
        workBlock.content.addArrangedSubview(SettingsKit.hstack(
            [spinner, ZYText.label("正在同步…", size: 13, color: ZYTheme.subText(pal)), SettingsKit.spacer()]))
        workingBlock = workBlock
        g.add(workBlock)

        let report = SettingsNote(text: store.syncReport, pal: pal, divider: true)
        syncReportNote = report
        g.add(report)
        let lastUp = SettingsNote(text: "上次上传：" + store.settings.sync.lastUpload, pal: pal)
        lastUploadNote = lastUp
        g.add(lastUp)
        return g
    }

    // MARK: - 数据与备份

    private func makeDataGroup() -> UIView {
        let g = SettingsGroup(title: "数据与备份", pal: pal)
        g.add(SettingsActionRow(icon: .share, title: "导出完整备份（JSON）", divider: true, pal: pal) { [weak self] in
            self?.exportBackup()
        })
        g.add(SettingsActionRow(icon: .doc, title: "从备份文件恢复", divider: true, pal: pal) { [weak self] in
            self?.pickRestoreFile()
        })
        g.add(SettingsNote(text: "恢复到本机会覆盖当前的题库、错题与记录。手机连电脑时，也可以在「文件」App → 我的 iPhone → 智阅题库 里直接看到 data.json。",
                           pal: pal, divider: true))
        let notice = SettingsNote(text: store.loadNotice, pal: pal, divider: true, tone: pal.warn)
        loadNoticeNote = notice
        g.add(notice)
        let err = SettingsNote(text: store.saveError ?? "", pal: pal, divider: true, tone: pal.bad)
        saveErrorNote = err
        g.add(err)
        g.add(makeRow(label: "版本", divider: false,
                      trailing: ZYText.label("原生 1.3.1 · 数据格式 v3", size: 13, color: ZYTheme.subText(pal))))
        return g
    }

    // MARK: - 控件回调

    @objc private func onSave() {
        commit()
        store.toast("设置已保存")
    }

    @objc private func onTap(_ sender: UIButton) { tapHandlers[sender.tag]?() }

    @objc private func onRowTap(_ gesture: UITapGestureRecognizer) {
        guard let row = gesture.view else { return }
        tapHandlers[row.tag]?()
    }

    @objc private func onSwitch(_ sender: UISwitch) { switchHandlers[sender.tag]?(sender.isOn) }

    @objc private func onField(_ sender: UITextField) { fieldHandlers[sender.tag]?(sender.text ?? "") }

    func textViewDidChange(_ textView: UITextView) {
        guard textView === systemTextView else { return }
        draft.ai.system = textView.text
    }

    // MARK: - 外观（即改即存）

    private var themeName: String {
        if draft.theme == "auto" { return "跟随系统" }
        return Themes.all.first { $0.id == draft.theme }?.name ?? "默认"
    }

    private func pushThemePicker() {
        navigationController?.pushViewController(ThemePickerViewController(), animated: true)
    }

    private func setAutoTheme(_ on: Bool) {
        let v = on ? "auto" : lastPick
        draft.theme = v
        store.settings.theme = v
        store.save()
    }

    /// 减弱动画：改了立刻落库，不等「保存」——它要马上作用于整屏。
    private func setReduceMotion(_ on: Bool) {
        draft.reduceMotion = on
        store.settings.reduceMotion = on
        store.save()
    }

    /// 手写板「仅用 Apple Pencil」：改了立刻落库，不等「保存」——做题页要马上按它切换书写方式。
    private func setHandPenOnly(_ on: Bool) {
        draft.handPenOnly = on
        store.settings.handPenOnly = on
        store.save()
    }

    // MARK: - 错题集

    private func clearMastered() {
        let n = store.clearMastered()
        store.toast("已清理 " + String(n) + " 条已掌握")
    }

    // MARK: - AI 辅导

    /// 实际请求的 Base URL：没填就用接口格式自带的默认地址。
    private var aiBaseShown: String {
        var s = draft.ai.base.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = AIClient.defaultBase(draft.ai.format) }
        return s
    }

    /// API Key 只写钥匙串，输入框保存后立即清空。
    private func saveAIKey() {
        let v = aiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if SecretStore.save(v, to: .aiKey) {
            aiKeySaved = !v.isEmpty
            aiMsg = v.isEmpty ? "已清除本机 Key" : "Key 已写入钥匙串"
            aiKeyInput = ""
            aiKeyField?.text = ""
        } else {
            aiMsg = "写入钥匙串失败，检查设备是否设置了锁屏密码"
        }
        refreshDynamic()
    }

    /// 抓模型列表前先落盘，保证请求用的是界面上刚改的配置。
    private func fetchModels() {
        commitSettings()
        aiWorking = true
        aiMsg = ""
        refreshDynamic()
        let client = AIClient(cfg: draft.ai, key: SecretStore.aiKey)
        client.models { [weak self] result in
            guard let self = self else { return }
            self.aiWorking = false
            switch result {
            case .success(let list):
                self.aiModels = list
                self.aiMsg = "拿到 " + String(list.count) + " 个模型，点一个填进去"
                self.refreshDynamic()
                self.presentModels()
            case .failure(let error):
                self.aiMsg = "抓取失败：" + error.localizedDescription
                self.refreshDynamic()
            }
        }
    }

    private func presentModels() {
        let list = SettingsModelsViewController(models: aiModels, current: draft.ai.model) { [weak self] m in
            self?.pickModel(m)
        }
        present(UINavigationController(rootViewController: list), animated: true, completion: nil)
    }

    private func pickModel(_ m: String) {
        draft.ai.model = m
        modelField?.text = m
        dismiss(animated: true, completion: nil)
    }

    private func testAI() {
        commitSettings()
        aiWorking = true
        aiMsg = "正在请求模型…"
        refreshDynamic()
        let client = AIClient(cfg: draft.ai, key: SecretStore.aiKey)
        client.ping { [weak self] result in
            guard let self = self else { return }
            self.aiWorking = false
            switch result {
            case .success(let reply):
                self.aiMsg = "✓ 通了，模型回：" + reply
            case .failure(let error):
                self.aiMsg = "✗ " + error.localizedDescription
            }
            self.refreshDynamic()
        }
    }

    private func clearAllChats() {
        store.clearAllChats()
        aiMsg = "已清空全部 AI 对话记录"
        refreshDynamic()
    }

    // MARK: - WebDAV 云同步

    private func clearDavPassword() {
        SecretStore.save("", to: .webdavPassword)
        davKeySaved = false
        davPassInput = ""
        davPassField?.text = ""
        refreshDynamic()
    }

    private func runSync(_ kind: String) {
        commit()
        store.syncReport = ""
        refreshDynamic()
        let done: (String) -> Void = { [weak self] out in
            guard let self = self else { return }
            self.store.syncReport = out
            // 上传会写回 lastUpload，同步完把副本对齐到库里那份。
            self.draft = self.store.settings
            self.refreshDynamic()
        }
        if kind == "test" {
            store.syncTest(done)
        } else if kind == "upload" {
            store.syncUpload(done)
        } else {
            store.syncDownload(done)
        }
    }

    // MARK: - 保存

    /// 只写回设置：AI 自检 / 抓模型前用，保证请求用的是界面上刚改的配置（不动钥匙串）。
    private func commitSettings() {
        store.settings = draft
        store.save()
    }

    /// 写回设置并把密码落到钥匙串：点「保存」和跑同步时用。
    private func commit() {
        persistPassword()
        commitSettings()
    }

    /// 密码只写钥匙串，不写进 settings；输入框保存后立即清空。
    private func persistPassword() {
        draft.sync.davPass = ""
        let v = davPassInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        davKeySaved = SecretStore.save(v, to: .webdavPassword)
        davPassInput = ""
        davPassField?.text = ""
    }

    // MARK: - 备份与恢复

    private func exportBackup() {
        let text = store.backupText()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("智阅题库-备份.json")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            store.toast("导出失败：" + error.localizedDescription)
            return
        }
        let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let pop = share.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
            pop.permittedArrowDirections = []
        }
        present(share, animated: true, completion: nil)
    }

    private func pickRestoreFile() {
        let picker = UIDocumentPickerViewController(documentTypes: ["public.json"], in: .import)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true, completion: nil)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        // 沙箱外文件要显式申请访问权，用完立刻归还。
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else {
            alert("恢复备份", "读不到文件内容，或文件不是 UTF-8")
            return
        }
        let msg = store.restore(text)
        draft = store.settings
        // 备份里可能带着明文密码：store 已搬进钥匙串，这里按钥匙串重新读一次状态。
        aiKeySaved = !SecretStore.aiKey.isEmpty
        davKeySaved = !SecretStore.webdavPassword.isEmpty
        rebuild()
        alert("恢复备份", msg)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {}
}
