//
//  CCodeEditorView.swift
//  智阅题库 · 旧版（iOS 12）· 编程题（C 语言）作答区
//
//  导入 type=programming 的题目后，答题窗口变成代码编辑器：
//  等宽字体 + 行号槽，右下角「测试运行」按钮调用内嵌 picoc 解释器执行；
//  编译 / 运行报错时在代码中定位到行（行号槽标红 + 顶部错误横幅带源码行与尖号），
//  输出显示在下方面板，可一键复制。交卷 / 看解析后锁定编辑。
//
//  排版在这里，跑代码与结果归 CRunner。
//

import UIKit

final class CCodeEditorView: UIView {
    // MARK: - 状态

    private var pal: Palette
    /// 题目 options[0] 作为程序 stdin（可为空）。
    private let stdinText: String
    private var locked: Bool
    /// 最近一次运行结果；nil = 还没跑过。
    private var outcome: CRunOutcome?
    /// 正在运行：按钮转圈，期间不再发起第二次。
    private var running = false
    /// 是否展开输出面板。每次运行自动展开，报错横幅上的箭头可以收起来。
    private var showOutput = true

    // MARK: - 子视图

    private let stack = UIStackView()

    private let headerIcon = UIImageView()
    private let titleLabel = ZYText.label("C 语言作答区", size: 15, weight: .semibold, color: .black)
    private let hintLabel = ZYText.label("· 支持 stdio/stdlib/string/math", size: 11, color: .gray)
    private let chip = UIView()
    private let chipIcon = UIImageView()
    private let chipLabel = UILabel()

    private let banner = UIView()
    private let bannerIcon = UIImageView()
    private let bannerTitle = UILabel()
    private let bannerToggle: ZYIconButton
    private let bannerSourceBox = UIView()
    private let bannerSource = UILabel()
    private let bannerCaret = UILabel()

    private let editorBox = UIView()
    private let gutter = UITextView()
    private let separator = UIView()
    private let codeView = UITextView()

    private let runRow = UIStackView()
    private let runButton = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .white)

    private let outputPanel = UIView()
    private let outputIcon = UIImageView()
    private let outputTitle = UILabel()
    private let exitLabel = UILabel()
    private var copyButton: ZYSmallButton
    private let outputView = UITextView()
    private var outputHeight: NSLayoutConstraint?
    private var needsOutputMeasure = false

    /// 等宽字体：iOS 12 没有 monospacedSystemFont，用 Menlo。
    private var codeFont: UIFont { UIFont(name: "Menlo", size: 14) ?? ZYText.mono(14) }

    /// 用户改代码时回调。
    var onCodeChange: ((String) -> Void)?

    /// 作答内容，外部可读写。
    var code: String {
        get { codeView.text ?? "" }
        set {
            guard codeView.text != newValue else { return }
            codeView.text = newValue
            rebuildGutter()
            updateRunButton()
        }
    }

    // MARK: - 初始化

    init(code: String, stdinText: String, locked: Bool, pal: Palette) {
        self.pal = pal
        self.stdinText = stdinText
        self.locked = locked
        self.bannerToggle = ZYIconButton(.chevronRight, pal: pal)
        self.copyButton = ZYSmallButton("复制", icon: .doc, pal: pal)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        buildUI()
        applyTheme()

        codeView.text = code
        codeView.isEditable = !locked
        rebuildGutter()
        updateRunButton()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    // MARK: - 公开接口

    func restyle(_ pal: Palette) {
        self.pal = pal
        applyTheme()
    }

    /// 交卷 / 看解析后锁定编辑。
    func setLocked(_ on: Bool) {
        locked = on
        codeView.isEditable = !on
    }

    // MARK: - 搭界面

    private func buildUI() {
        // ── 标题行 ──
        headerIcon.contentMode = .center
        chip.layer.cornerRadius = 10
        chip.clipsToBounds = true
        chipIcon.contentMode = .center
        chipLabel.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        let chipStack = UIStackView(arrangedSubviews: [chipIcon, chipLabel])
        chipStack.axis = .horizontal
        chipStack.spacing = 4
        chipStack.alignment = .center
        chipStack.translatesAutoresizingMaskIntoConstraints = false
        chip.addSubview(chipStack)
        NSLayoutConstraint.activate([
            chipStack.leadingAnchor.constraint(equalTo: chip.leadingAnchor, constant: 8),
            chipStack.trailingAnchor.constraint(equalTo: chip.trailingAnchor, constant: -8),
            chipStack.topAnchor.constraint(equalTo: chip.topAnchor, constant: 3),
            chipStack.bottomAnchor.constraint(equalTo: chip.bottomAnchor, constant: -3)
        ])
        let headerSpacer = UIView()
        let headerRow = UIStackView(arrangedSubviews: [headerIcon, titleLabel, hintLabel, headerSpacer, chip])
        headerRow.axis = .horizontal
        headerRow.spacing = 8
        headerRow.alignment = .center
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        hintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        hintLabel.lineBreakMode = .byTruncatingTail

        // ── 错误横幅：定位到行 ──
        bannerIcon.contentMode = .center
        bannerTitle.numberOfLines = 3
        bannerTitle.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        bannerTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bannerToggle.addTarget(self, action: #selector(onToggleOutput), for: .touchUpInside)
        let bannerRow = UIStackView(arrangedSubviews: [bannerIcon, bannerTitle, bannerToggle])
        bannerRow.axis = .horizontal
        bannerRow.spacing = 6
        bannerRow.alignment = .center

        bannerSourceBox.layer.cornerRadius = 8
        bannerSourceBox.clipsToBounds = true
        bannerSource.font = UIFont(name: "Menlo", size: 13) ?? ZYText.mono(13)
        bannerSource.lineBreakMode = .byTruncatingTail
        bannerCaret.font = bannerSource.font
        let sourceStack = UIStackView(arrangedSubviews: [bannerSource, bannerCaret])
        sourceStack.axis = .vertical
        sourceStack.spacing = 0
        sourceStack.alignment = .fill
        sourceStack.translatesAutoresizingMaskIntoConstraints = false
        bannerSourceBox.addSubview(sourceStack)
        NSLayoutConstraint.activate([
            sourceStack.leadingAnchor.constraint(equalTo: bannerSourceBox.leadingAnchor, constant: 8),
            sourceStack.trailingAnchor.constraint(equalTo: bannerSourceBox.trailingAnchor, constant: -8),
            sourceStack.topAnchor.constraint(equalTo: bannerSourceBox.topAnchor, constant: 8),
            sourceStack.bottomAnchor.constraint(equalTo: bannerSourceBox.bottomAnchor, constant: -8)
        ])

        let bannerStack = UIStackView(arrangedSubviews: [bannerRow, bannerSourceBox])
        bannerStack.axis = .vertical
        bannerStack.spacing = 6
        bannerStack.alignment = .fill
        bannerStack.translatesAutoresizingMaskIntoConstraints = false
        banner.addSubview(bannerStack)
        NSLayoutConstraint.activate([
            bannerStack.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: 10),
            bannerStack.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -10),
            bannerStack.topAnchor.constraint(equalTo: banner.topAnchor, constant: 10),
            bannerStack.bottomAnchor.constraint(equalTo: banner.bottomAnchor, constant: -10)
        ])
        banner.isHidden = true

        // ── 代码编辑器（行号槽 + 分隔线 + 等宽输入）──
        editorBox.layer.cornerRadius = 14
        editorBox.layer.borderWidth = 1
        editorBox.clipsToBounds = true

        gutter.translatesAutoresizingMaskIntoConstraints = false
        gutter.isEditable = false
        gutter.isSelectable = false
        gutter.isUserInteractionEnabled = false
        gutter.showsVerticalScrollIndicator = false
        gutter.showsHorizontalScrollIndicator = false
        gutter.alwaysBounceVertical = false
        gutter.alwaysBounceHorizontal = false
        gutter.textContainerInset = UIEdgeInsets(top: 10, left: 4, bottom: 10, right: 6)
        gutter.textContainer.lineFragmentPadding = 0

        separator.translatesAutoresizingMaskIntoConstraints = false

        codeView.translatesAutoresizingMaskIntoConstraints = false
        codeView.delegate = self
        codeView.autocapitalizationType = .none
        codeView.autocorrectionType = .no
        codeView.spellCheckingType = .no
        codeView.smartQuotesType = .no
        codeView.smartDashesType = .no
        codeView.smartInsertDeleteType = .no
        codeView.keyboardType = .asciiCapable
        codeView.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        codeView.textContainer.lineFragmentPadding = 0
        // 代码不折行：横向滚动，行号才能和代码行一一对上
        codeView.textContainer.widthTracksTextViewWidth = false
        codeView.textContainer.size = CGSize(width: CGFloat.greatestFiniteMagnitude,
                                             height: CGFloat.greatestFiniteMagnitude)
        codeView.alwaysBounceHorizontal = true
        codeView.font = codeFont

        editorBox.addSubview(gutter)
        editorBox.addSubview(separator)
        editorBox.addSubview(codeView)
        NSLayoutConstraint.activate([
            gutter.leadingAnchor.constraint(equalTo: editorBox.leadingAnchor),
            gutter.topAnchor.constraint(equalTo: editorBox.topAnchor),
            gutter.bottomAnchor.constraint(equalTo: editorBox.bottomAnchor),
            gutter.widthAnchor.constraint(equalToConstant: 46),
            separator.leadingAnchor.constraint(equalTo: gutter.trailingAnchor),
            separator.topAnchor.constraint(equalTo: editorBox.topAnchor),
            separator.bottomAnchor.constraint(equalTo: editorBox.bottomAnchor),
            separator.widthAnchor.constraint(equalToConstant: 1),
            codeView.leadingAnchor.constraint(equalTo: separator.trailingAnchor),
            codeView.topAnchor.constraint(equalTo: editorBox.topAnchor),
            codeView.bottomAnchor.constraint(equalTo: editorBox.bottomAnchor),
            codeView.trailingAnchor.constraint(equalTo: editorBox.trailingAnchor),
            editorBox.heightAnchor.constraint(equalToConstant: 260)
        ])

        // ── 运行按钮（右下角）──
        runButton.translatesAutoresizingMaskIntoConstraints = false
        runButton.titleLabel?.font = UIFont.systemFont(ofSize: 16, weight: .semibold)
        runButton.layer.cornerRadius = 20
        runButton.clipsToBounds = true
        runButton.contentEdgeInsets = UIEdgeInsets(top: 11, left: 20, bottom: 11, right: 20)
        runButton.addTarget(self, action: #selector(onRun), for: .touchUpInside)
        NSLayoutConstraint.activate([
            runButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 96)
        ])
        spinner.translatesAutoresizingMaskIntoConstraints = false
        runButton.addSubview(spinner)
        if let title = runButton.titleLabel {
            NSLayoutConstraint.activate([
                spinner.centerYAnchor.constraint(equalTo: runButton.centerYAnchor),
                spinner.trailingAnchor.constraint(equalTo: title.leadingAnchor, constant: -7)
            ])
        }
        let runSpacer = UIView()
        runRow.axis = .horizontal
        runRow.alignment = .center
        runRow.addArrangedSubview(runSpacer)
        runRow.addArrangedSubview(runButton)

        // ── 输出面板 ──
        outputIcon.contentMode = .center
        outputTitle.text = "运行输出"
        outputTitle.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        exitLabel.font = UIFont.systemFont(ofSize: 11, weight: .regular)
        copyButton.addTarget(self, action: #selector(onCopy), for: .touchUpInside)
        let outputSpacer = UIView()
        let outputRow = UIStackView(arrangedSubviews: [outputIcon, outputTitle, exitLabel, outputSpacer, copyButton])
        outputRow.axis = .horizontal
        outputRow.spacing = 6
        outputRow.alignment = .center

        outputView.translatesAutoresizingMaskIntoConstraints = false
        outputView.isEditable = false
        outputView.font = UIFont(name: "Menlo", size: 12.5) ?? ZYText.mono(12.5)
        outputView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        outputView.textContainer.lineFragmentPadding = 0
        outputView.layer.cornerRadius = 10
        outputView.clipsToBounds = true
        let height = outputView.heightAnchor.constraint(equalToConstant: 60)
        outputHeight = height

        let outputStack = UIStackView(arrangedSubviews: [outputRow, outputView])
        outputStack.axis = .vertical
        outputStack.spacing = 6
        outputStack.alignment = .fill
        outputStack.translatesAutoresizingMaskIntoConstraints = false
        outputPanel.addSubview(outputStack)
        NSLayoutConstraint.activate([
            outputStack.leadingAnchor.constraint(equalTo: outputPanel.leadingAnchor, constant: 10),
            outputStack.trailingAnchor.constraint(equalTo: outputPanel.trailingAnchor, constant: -10),
            outputStack.topAnchor.constraint(equalTo: outputPanel.topAnchor, constant: 10),
            outputStack.bottomAnchor.constraint(equalTo: outputPanel.bottomAnchor, constant: -10),
            height
        ])
        outputPanel.isHidden = true

        // ── 整体竖排 ──
        stack.axis = .vertical
        stack.spacing = 10
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        stack.addArrangedSubview(headerRow)
        stack.addArrangedSubview(banner)
        stack.addArrangedSubview(editorBox)
        stack.addArrangedSubview(runRow)
        stack.addArrangedSubview(outputPanel)
    }

    // MARK: - 主题

    private func applyTheme() {
        let text = ZYTheme.text(pal)
        let sub = ZYTheme.subText(pal)
        // 代码 / 输出区的底色：深色主题用次级表面，浅色用填充色，和外层卡片拉开一档。
        let codeSurface = pal.dark ? pal.surface2 : pal.fill

        headerIcon.image = ZYIcon.doc.image(size: 15, color: pal.primary, weight: 2)
        titleLabel.textColor = text
        hintLabel.textColor = sub

        banner.backgroundColor = pal.bad.withAlphaComponent(0.16)
        banner.layer.cornerRadius = 12
        banner.layer.borderWidth = 1
        banner.layer.borderColor = pal.bad.withAlphaComponent(0.3).cgColor
        bannerIcon.image = ZYIcon.exclamation.image(size: 15, color: pal.bad, weight: 2)
        bannerTitle.textColor = pal.bad
        bannerToggle.backgroundColor = pal.primary.withAlphaComponent(0.14)
        bannerToggle.setImage(ZYIcon.chevronRight.image(size: 17, color: pal.primary, weight: 2), for: .normal)
        bannerSourceBox.backgroundColor = pal.bad.withAlphaComponent(0.10)
        bannerSource.textColor = pal.bad
        bannerCaret.textColor = pal.bad

        editorBox.backgroundColor = codeSurface
        editorBox.layer.borderColor = pal.line.cgColor
        gutter.backgroundColor = .clear
        separator.backgroundColor = pal.line.withAlphaComponent(0.6)
        codeView.backgroundColor = .clear
        codeView.textColor = text
        codeView.tintColor = pal.primary
        codeView.keyboardAppearance = pal.dark ? .dark : .light

        runButton.backgroundColor = pal.primary
        runButton.setTitleColor(.white, for: .normal)
        runButton.setTitleColor(UIColor.white.withAlphaComponent(0.5), for: .disabled)

        outputPanel.zyCardStyle(pal, radius: 14)
        outputIcon.image = ZYIcon.doc.image(size: 13, color: pal.primary, weight: 2)
        outputTitle.textColor = text
        exitLabel.textColor = sub
        copyButton.backgroundColor = pal.primary.withAlphaComponent(0.14)
        copyButton.setTitleColor(pal.primary, for: .normal)
        copyButton.setImage(ZYIcon.doc.image(size: 14, color: pal.primary, weight: 2), for: .normal)
        outputView.backgroundColor = codeSurface

        rebuildGutter()
        updateChip()
        updateBanner()
        updateOutput()
        updateRunButton()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 输出面板高度跟着内容走，最多 180
        guard needsOutputMeasure, outputView.bounds.width > 1 else { return }
        needsOutputMeasure = false
        let fit = outputView.sizeThatFits(CGSize(width: outputView.bounds.width,
                                                height: CGFloat.greatestFiniteMagnitude))
        outputHeight?.constant = min(180, max(44, fit.height))
    }

    // MARK: - 运行

    @objc private func onRun() {
        guard !running else { return }
        let source = code
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        running = true
        showOutput = true
        updateRunButton()
        CRunner.run(source, stdin: stdinText, timeoutMs: 8000) { [weak self] outcome in
            guard let self = self else { return }
            self.running = false
            self.outcome = outcome
            self.applyOutcome()
        }
    }

    @objc private func onCopy() {
        guard let o = outcome else { return }
        UIPasteboard.general.string = o.output
    }

    @objc private func onToggleOutput() {
        showOutput.toggle()
        updateOutput()
    }

    private func applyOutcome() {
        updateChip()
        updateBanner()
        updateOutput()
        updateRunButton()
        rebuildGutter()
        selectErrorLine()
    }

    private func updateRunButton() {
        let empty = (codeView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let enabled = !running && !empty
        runButton.isEnabled = enabled
        runButton.alpha = enabled ? 1 : 0.45
        if running {
            runButton.setTitle("运行中…", for: .normal)
            runButton.setImage(nil, for: .normal)
            spinner.isHidden = false
            spinner.startAnimating()
        } else {
            runButton.setTitle("测试运行", for: .normal)
            runButton.setImage(playIcon(), for: .normal)
            runButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -6, bottom: 0, right: 6)
            spinner.stopAnimating()
            spinner.isHidden = true
        }
    }

    private func playIcon() -> UIImage {
        let s: CGFloat = 14
        return UIGraphicsImageRenderer(size: CGSize(width: s, height: s)).image { _ in
            UIColor.white.setFill()
            let p = UIBezierPath()
            p.move(to: CGPoint(x: s * 0.28, y: s * 0.16))
            p.addLine(to: CGPoint(x: s * 0.84, y: s * 0.5))
            p.addLine(to: CGPoint(x: s * 0.28, y: s * 0.84))
            p.close()
            p.fill()
        }
    }

    // MARK: - 结果展示

    /// 标题行右侧的状态胶囊。
    private func updateChip() {
        guard let o = outcome else {
            chip.isHidden = true
            return
        }
        chip.isHidden = false
        let ok = !o.failed
        let color = ok ? pal.ok : pal.bad
        chip.backgroundColor = color.withAlphaComponent(0.22)
        let icon: ZYIcon = ok ? .check : (o.timedOut ? .timer : .cross)
        chipIcon.image = icon.image(size: 11, color: color, weight: 2)
        chipLabel.text = o.timedOut ? "超时" : (ok ? "运行成功" : "有错误")
        chipLabel.textColor = color
    }

    /// 错误横幅标题文案（与新版逐字一致）。
    private func bannerTitleText(_ o: CRunOutcome) -> String {
        if o.timedOut {
            return "运行超时：程序可能陷入死循环（已强制停止）"
        }
        if let l = o.errorLine {
            var colText = ""
            if let c = o.errorCol { colText = " · 第 \(c) 列" }
            let reason = o.errorMessage ?? "运行出错"
            return "第 \(l) 行\(colText)：\(reason)"
        }
        return "运行出错：" + (o.errorMessage ?? o.output)
    }

    private func updateBanner() {
        guard let o = outcome, o.failed else {
            banner.isHidden = true
            return
        }
        banner.isHidden = false
        bannerTitle.text = bannerTitleText(o)
        // 出错的源码行 + 尖号定位
        let lines = code.components(separatedBy: "\n")
        if let l = o.errorLine, l >= 1, l <= lines.count {
            bannerSourceBox.isHidden = false
            let src = lines[l - 1]
            bannerSource.text = src.isEmpty ? " " : src
            if let c = o.errorCol, c >= 1 {
                bannerCaret.isHidden = false
                bannerCaret.text = String(repeating: " ", count: c - 1) + "^"
            } else {
                bannerCaret.isHidden = true
            }
        } else {
            bannerSourceBox.isHidden = true
        }
    }

    private func updateOutput() {
        // 横幅上的箭头：收起时朝下，展开时朝上
        bannerToggle.transform = CGAffineTransform(rotationAngle: showOutput ? -CGFloat.pi / 2 : CGFloat.pi / 2)
        guard let o = outcome, showOutput else {
            outputPanel.isHidden = true
            return
        }
        outputPanel.isHidden = false
        outputView.text = o.output.isEmpty ? "(无输出)" : o.output
        outputView.textColor = o.output.isEmpty ? ZYTheme.subText(pal) : ZYTheme.text(pal)
        outputView.setContentOffset(.zero, animated: false)
        if o.exitCode != 0 && !o.timedOut {
            exitLabel.text = "exit " + String(o.exitCode)
            exitLabel.isHidden = false
        } else {
            exitLabel.text = nil
            exitLabel.isHidden = true
        }
        needsOutputMeasure = true
        setNeedsLayout()
    }

    /// 需要标红的行号（只有失败时才标）。
    private var errLine: Int? {
        guard let o = outcome, o.failed else { return nil }
        return o.errorLine
    }

    /// 行号槽：与代码同字体同行高，报错行标红。
    private func rebuildGutter() {
        let lines = code.components(separatedBy: "\n")
        let para = NSMutableParagraphStyle()
        para.alignment = .right
        let attr = NSMutableAttributedString()
        let normal = ZYTheme.subText(pal).withAlphaComponent(0.65)
        for i in 0..<lines.count {
            var attrs: [NSAttributedString.Key: Any] = [
                .font: codeFont,
                .paragraphStyle: para,
                .foregroundColor: errLine == i + 1 ? pal.bad : normal
            ]
            if errLine == i + 1 { attrs[.backgroundColor] = pal.bad.withAlphaComponent(0.14) }
            attr.append(NSAttributedString(string: (i == 0 ? "" : "\n") + String(i + 1), attributes: attrs))
        }
        gutter.attributedText = attr
    }

    /// 报错时选中出错的那一行并滚到可见处。
    private func selectErrorLine() {
        guard let l = errLine else { return }
        let lines = code.components(separatedBy: "\n")
        guard l >= 1, l <= lines.count else { return }
        var start = 0
        for i in 0..<(l - 1) { start += (lines[i] as NSString).length + 1 }
        let range = NSRange(location: start, length: (lines[l - 1] as NSString).length)
        codeView.selectedRange = range
        codeView.scrollRangeToVisible(range)
        gutter.contentOffset = CGPoint(x: 0, y: codeView.contentOffset.y)
    }
}

// MARK: - 编辑 / 滚动

extension CCodeEditorView: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        guard textView === codeView else { return }
        rebuildGutter()
        updateRunButton()
        onCodeChange?(textView.text ?? "")
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === codeView else { return }
        // 行号槽跟着代码一起滚
        gutter.contentOffset = CGPoint(x: 0, y: codeView.contentOffset.y)
    }
}
