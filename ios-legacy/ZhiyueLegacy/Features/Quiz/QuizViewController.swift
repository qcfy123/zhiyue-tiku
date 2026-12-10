//
//  QuizViewController.swift
//  智阅题库 · 旧版（iOS 12）· 练习 / 考试页
//
//  业务逻辑照新版 QuizViewModel 逐条移植：组卷、作答、标记、计时、进度存档、AI 复核与交卷。
//  视图只排版与绑定：全部代码布局，不用 storyboard / xib。
//

import UIKit

final class QuizViewController: ZYViewController {

    // MARK: - 依赖

    private let paper: Paper
    private let mode: String

    init(paper: Paper, mode: String) {
        self.paper = paper
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    // MARK: - 会话状态

    /// 本次作答的题目（乱序 / 选项重排后的结果）；交卷时按它写记录。
    private var session: [Question] = []
    private var answers: [String: String] = [:]
    private var index = 0
    private var flagged = Set<String>()
    /// 练习态已经「看解析」的题号。
    private var revealed = Set<String>()
    private var elapsed = 0
    /// 本卷总时长（秒）。
    private var total = 0
    private var startAt = Date()
    /// AI 复核覆盖的判分结果（题号 → 结果），随进度一起保存。
    private var aiOverrides: [String: GradeResult] = [:]
    private var aiBusy = Set<String>()
    private var genBusy = false
    private var result: ExamRecord?
    /// 交卷进行中（AI 复核可能耗时很久），期间禁止重复交卷。
    private var submitting = false
    /// 交卷时手动跳过剩余的 AI 复核（只在 submitting 期间可点）。
    private var skipAI = false
    /// 进页时发现的存档，等用户在弹窗里决定继续还是重来。
    private var resumeAttempt: Attempt?
    private var timer: Timer?
    private var didPrepare = false

    /// iPad 手写区：草稿 / 答题两块独立画布，保存进度时一起落盘。
    private let hand = HandwritingModel()

    // MARK: - 视图

    private let headerBar = UIView()
    private let headerStack = UIStackView()
    private var timeLabel: UILabel?
    private var progressBar: ZYProgressBar!
    private let scrollView = UIScrollView()
    private var card: ZYCard!
    private let footer = UIStackView()
    private var prevButton: ZYButton!
    private var nextButton: ZYButton!
    private var handSection: UIStackView?
    private var handCanvas: HandwritingCanvasView?
    private var handPageChips: [ZYChip] = []
    private var handToolChips: [ZYChip] = []
    private var handSlider: UISlider?
    private var handWidthLabel: UILabel?
    private var built = false
    private var themeKey = ""

    // MARK: - 派生

    private var isPractice: Bool { mode == "practice" }
    private var settings: Settings { store.settings }
    private var showNavButton: Bool { isPractice ? settings.practice.showNav : settings.exam.showNav }
    private var remaining: Int { max(0, total - elapsed) }
    private var unansweredCount: Int { session.filter { !answered($0) }.count }
    private var currentQuestion: Question? { index < session.count ? session[index] : nil }
    private var canGoPrev: Bool { index > 0 }
    private var canGoNext: Bool { index + 1 < session.count }
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var fontSize: CGFloat { CGFloat(settings.fontSize) }

    /// 主题相关的东西只在这些值变了之后才重画：store 每次写盘都会发通知，不能跟着重建。
    private var currentThemeKey: String {
        pal.id + "|" + String(settings.fontSize) + "|" + (settings.handPenOnly ? "1" : "0")
    }

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        title = isPractice ? "练习模式" : "考试模式"
        buildChrome()
        built = true
        themeKey = currentThemeKey
        rebuildAll()
        NotificationCenter.default.addObserver(self, selector: #selector(onResignActive),
                                               name: UIApplication.willResignActiveNotification, object: nil)
    }

    deinit { timer?.invalidate() }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        startTimer()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 续答弹窗要等页面真正出现才能弹。
        if !didPrepare {
            didPrepare = true
            prepare()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 离页：没交卷就把进度存下来，下次可以接着答。
        if isMovingFromParent || navigationController?.isBeingDismissed == true {
            stopTimer()
            if result == nil, !submitting, !session.isEmpty { saveProgress(quiet: true) }
        }
    }

    override func applyTheme() {
        guard built else { return }
        let key = currentThemeKey
        guard key != themeKey else { return }
        themeKey = key
        // 手写区按新主题 / 新「仅用 Apple Pencil」重搭：笔迹在模型里，画布重建不丢。
        handSection = nil
        handCanvas = nil
        handPageChips = []
        handToolChips = []
        handSlider = nil
        handWidthLabel = nil
        rebuildAll()
    }

    // MARK: - 骨架

    private func buildChrome() {
        view.backgroundColor = pal.bg

        headerBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerBar)
        headerStack.axis = .horizontal
        headerStack.spacing = 8
        headerStack.alignment = .center
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(headerStack)

        progressBar = ZYProgressBar(pal: pal)
        view.addSubview(progressBar)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive
        scrollView.showsVerticalScrollIndicator = false
        view.addSubview(scrollView)

        card = ZYCard(pal: pal, radius: 14, inset: 16, spacing: 14)
        scrollView.addSubview(card)

        prevButton = ZYButton("上一题", style: .plain, icon: .chevronLeft, pal: pal)
        prevButton.addTarget(self, action: #selector(onPrevTap), for: .touchUpInside)
        nextButton = ZYButton("下一题", style: .prominent, icon: .chevronRight, pal: pal)
        nextButton.addTarget(self, action: #selector(onNextTap), for: .touchUpInside)
        footer.axis = .horizontal
        footer.spacing = 12
        footer.distribution = .fillEqually
        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.addArrangedSubview(prevButton)
        footer.addArrangedSubview(nextButton)
        view.addSubview(footer)

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            headerBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            headerBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            headerStack.topAnchor.constraint(equalTo: headerBar.topAnchor, constant: 8),
            headerStack.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: -8),
            headerStack.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 12),
            headerStack.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -12),

            progressBar.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 10),
            progressBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            progressBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            // 卡片一直铺到屏幕最底：滚动区自己吃掉底部安全区，「上一题 / 下一题」浮在卡片上。
            scrollView.topAnchor.constraint(equalTo: progressBar.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            card.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 12),
            card.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            card.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            card.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -32),
            // 卡片至少铺满滚动可视区：底部一直顶到屏幕边，不再露出页面底色。
            card.heightAnchor.constraint(greaterThanOrEqualTo: scrollView.frameLayoutGuide.heightAnchor),

            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            footer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8)
        ])
    }

    private func rebuildAll() {
        rebuildHeader()
        rebuildCard()
        updateProgress()
        updateFooter()
    }

    // MARK: - 顶栏

    private func rebuildHeader() {
        for v in headerStack.arrangedSubviews {
            headerStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        headerBar.zyCardStyle(pal, radius: 16)

        let icon = UIImageView(image: (isPractice ? ZYIcon.bolt : ZYIcon.timer)
            .image(size: 14, color: ZYTheme.subText(pal), weight: 1.8))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let label = ZYText.label(isPractice ? "即时判分" : "限时 " + String(max(1, total / 60)) + " 分钟",
                                 size: 12, color: ZYTheme.subText(pal))
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let left = UIStackView(arrangedSubviews: [icon, label])
        left.axis = .horizontal
        left.spacing = 4
        left.alignment = .center
        headerStack.addArrangedSubview(left)

        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        headerStack.addArrangedSubview(spacer)

        let time = ZYText.label("", size: 13, color: ZYTheme.text(pal))
        time.font = ZYText.mono(13)
        time.setContentHuggingPriority(.required, for: .horizontal)
        headerStack.addArrangedSubview(time)
        timeLabel = time
        updateTimeLabel()

        if showNavButton {
            let nav = ZYIconButton(.grid, pal: pal, size: 30)
            nav.addTarget(self, action: #selector(onNavTap), for: .touchUpInside)
            headerStack.addArrangedSubview(nav)
        }

        let save = ZYSmallButton("保存", icon: .share, pal: pal)
        save.addTarget(self, action: #selector(onSaveTap), for: .touchUpInside)
        headerStack.addArrangedSubview(save)

        if submitting {
            let skip = ZYSmallButton("跳过 AI", pal: pal)
            skip.isEnabled = !skipAI
            skip.addTarget(self, action: #selector(onSkipAITap), for: .touchUpInside)
            headerStack.addArrangedSubview(skip)
        }

        let submit = ZYSmallButton(submitting ? "交卷中…" : (isPractice ? "完成" : "交卷"),
                                   prominent: true, pal: pal)
        submit.isEnabled = !submitting
        submit.addTarget(self, action: #selector(onSubmitTap), for: .touchUpInside)
        headerStack.addArrangedSubview(submit)
    }

    private func updateTimeLabel() {
        guard let timeLabel = timeLabel else { return }
        timeLabel.text = Clock.mmss(isPractice ? elapsed : remaining)
        // 考试只剩最后一分钟时倒计时转红，提醒该交卷了。
        timeLabel.textColor = (!isPractice && remaining <= 60) ? pal.bad : ZYTheme.text(pal)
    }

    private func updateProgress() {
        progressBar.isHidden = session.isEmpty
        guard !session.isEmpty else { return }
        progressBar.setProgress(Double(min(index + 1, session.count)),
                                 total: Double(session.count), animated: false)
    }

    private func updateFooter() {
        prevButton.isEnabled = canGoPrev
        nextButton.isEnabled = canGoNext
        prevButton.restyle(pal)
        nextButton.restyle(pal)
    }

    // MARK: - 题卡

    private func rebuildCard() {
        for v in card.stack.arrangedSubviews {
            card.stack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        guard let q = currentQuestion else { return }

        let text = ZYTheme.text(pal)
        let sub = ZYTheme.subText(pal)

        // 第 N 题 / 题型 / 分值 / 标记
        let headRow = UIStackView()
        headRow.axis = .horizontal
        headRow.spacing = 8
        headRow.alignment = .center
        headRow.addArrangedSubview(ZYText.label("第 " + String(index + 1) + " 题", size: 15, weight: .bold,
                                                  color: pal.primary))
        headRow.addArrangedSubview(ZYTag(q.type.short, color: pal.primary))
        headRow.addArrangedSubview(ZYTag(String(format: "%.0f 分", q.score > 0 ? q.score : 5),
                                         color: pal.primary))
        let headSpacer = UIView()
        headSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        headRow.addArrangedSubview(headSpacer)
        let isFlagged = flagged.contains(q.id)
        let flagChip = ZYChip(isFlagged ? "已标记" : "标记", on: isFlagged, pal: pal)
        flagChip.setTitle(isFlagged ? "已标记" : "标记", for: .normal)
        flagChip.setContentHuggingPriority(.required, for: .horizontal)
        flagChip.addTarget(self, action: #selector(onFlagTap), for: .touchUpInside)
        headRow.addArrangedSubview(flagChip)
        card.add(headRow)

        // 题干 + 图片
        let stem = UILabel()
        stem.numberOfLines = 0
        stem.attributedText = Markup.attributed(q.question,
                                                font: UIFont.systemFont(ofSize: fontSize, weight: .medium),
                                                color: text, imageHint: false)
        card.add(stem)
        card.add(MarkupImageView(raw: q.question))

        // 作答区
        switch q.type {
        case .single, .multi:
            let box = UIStackView()
            box.axis = .vertical
            box.spacing = 8
            box.alignment = .fill
            for (i, option) in q.options.enumerated() {
                let letter = Grader.letters[min(i, Grader.letters.count - 1)]
                box.addArrangedSubview(optionRow(q, letter: letter, text: option,
                                                 chosen: chosenLetters(q).contains(letter)))
            }
            card.add(box)

        case .judge:
            let box = UIStackView()
            box.axis = .vertical
            box.spacing = 8
            box.alignment = .fill
            box.addArrangedSubview(optionRow(q, letter: "A", text: "正确", chosen: answer(q) == "true"))
            box.addArrangedSubview(optionRow(q, letter: "B", text: "错误", chosen: answer(q) == "false"))
            card.add(box)

        case .fill:
            let box = UIStackView()
            box.axis = .vertical
            box.spacing = 8
            box.alignment = .fill
            for i in 0..<blankCount(q) {
                let row = UIStackView()
                row.axis = .horizontal
                row.spacing = 8
                row.alignment = .center
                let tag = ZYText.label("第 " + String(i + 1) + " 空", size: 12, color: sub)
                tag.widthAnchor.constraint(equalToConstant: 52).isActive = true
                row.addArrangedSubview(tag)
                let field = UITextField()
                field.translatesAutoresizingMaskIntoConstraints = false
                field.placeholder = "填空"
                field.font = UIFont.systemFont(ofSize: 15)
                field.textColor = text
                field.backgroundColor = pal.surface2
                field.layer.cornerRadius = 10
                field.borderStyle = .none
                field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
                field.leftViewMode = .always
                field.text = blankText(q, i)
                field.tag = i
                field.isEnabled = !revealed.contains(q.id)
                field.addTarget(self, action: #selector(onBlankChange(_:)), for: .editingChanged)
                field.heightAnchor.constraint(equalToConstant: 40).isActive = true
                row.addArrangedSubview(field)
                box.addArrangedSubview(row)
            }
            card.add(box)

        case .shortAnswer:
            let tv = UITextView()
            tv.translatesAutoresizingMaskIntoConstraints = false
            tv.font = UIFont.systemFont(ofSize: 15)
            tv.textColor = text
            tv.backgroundColor = pal.surface2
            tv.layer.cornerRadius = 10
            tv.text = answer(q)
            tv.isEditable = !revealed.contains(q.id)
            tv.delegate = self
            tv.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
            card.add(tv)

        case .programming:
            let editor = CCodeEditorView(code: answer(q), stdinText: q.options.first ?? "",
                                         locked: revealed.contains(q.id), pal: pal)
            editor.onCodeChange = { [weak self] code in
                guard let self = self, let q = self.currentQuestion else { return }
                self.setAnswer(q, code)
            }
            card.add(editor)
        }

        // 确认本题并看解析
        if isPractice, !revealed.contains(q.id), needsConfirm(q) {
            let confirm = ZYButton("确认本题并看解析", style: .plain, icon: .check, pal: pal)
            confirm.isEnabled = !aiBusy.contains(q.id)
            confirm.addTarget(self, action: #selector(onConfirmTap), for: .touchUpInside)
            card.add(confirm)
        }

        if revealed.contains(q.id) {
            if aiBusy.contains(q.id) {
                let row = UIStackView()
                row.axis = .horizontal
                row.spacing = 8
                row.alignment = .center
                let spinner = UIActivityIndicatorView(style: .gray)
                spinner.translatesAutoresizingMaskIntoConstraints = false
                spinner.startAnimating()
                row.addArrangedSubview(spinner)
                row.addArrangedSubview(ZYText.label("🤖 AI 正在复核本题…", size: 12, color: sub))
                card.add(row)
            }
            card.add(feedbackCard(q))
        }

        if isPad {
            let section = handSection ?? makeHandSection()
            handSection = section
            card.add(section)
        }

        // 底部多留一截：浮在卡片上的「上一题 / 下一题」不会压住最后一行内容
        let bottomSpacer = UIView()
        bottomSpacer.translatesAutoresizingMaskIntoConstraints = false
        bottomSpacer.heightAnchor.constraint(equalToConstant: 88).isActive = true
        card.add(bottomSpacer)
    }

    private func optionRow(_ q: Question, letter: Character, text: String, chosen: Bool) -> QuizOptionRow {
        let row = QuizOptionRow(letter: String(letter),
                                text: Markup.attributed(text, font: UIFont.systemFont(ofSize: fontSize),
                                                       color: ZYTheme.text(pal)),
                                state: optionState(q, letter: letter, chosen: chosen),
                                chosen: chosen, pal: pal)
        row.isEnabled = !revealed.contains(q.id) && result == nil
        row.onTap = { [weak self] in self?.choose(q, letter) }
        return row
    }

    /// 判分卡：结果 / 得分 / 正确答案 / 我的作答 / 解析 / 命中关键词 / AI 提示 / AI 入口。
    private func feedbackCard(_ q: Question) -> UIView {
        let r = effectResult(q)
        let text = ZYTheme.text(pal)
        let sub = ZYTheme.subText(pal)

        let box = UIView()
        box.translatesAutoresizingMaskIntoConstraints = false
        box.backgroundColor = pal.surface2
        box.layer.cornerRadius = 12
        box.clipsToBounds = true

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 8
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: box.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -12)
        ])

        // 结果行
        let resultRow = UIStackView()
        resultRow.axis = .horizontal
        resultRow.spacing = 8
        resultRow.alignment = .center
        let iconName: ZYIcon = r.needManual ? .exclamation : (r.correct == true ? .check : .cross)
        let iconColor: UIColor = r.needManual ? pal.warn : (r.correct == true ? pal.ok : pal.bad)
        let icon = UIImageView(image: iconName.image(size: 18, color: iconColor, weight: 2))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.setContentHuggingPriority(.required, for: .horizontal)
        resultRow.addArrangedSubview(icon)
        let title = r.needManual ? "待人工批阅"
            : (r.correct == true ? "回答正确" : (r.partial ? "部分得分" : "回答错误"))
        resultRow.addArrangedSubview(ZYText.label(title, size: 15, weight: .bold, color: text))
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        resultRow.addArrangedSubview(spacer)
        if !r.needManual {
            resultRow.addArrangedSubview(ZYText.label(String(format: "%.1f / %.1f 分", r.got, r.full),
                                                      size: 13, weight: .bold, color: sub))
        }
        stack.addArrangedSubview(resultRow)

        if !r.note.isEmpty {
            stack.addArrangedSubview(ZYText.label(r.note, size: 13, color: sub))
        }

        stack.addArrangedSubview(answerLine("正确答案", r.answerDisplay, bold: true))
        stack.addArrangedSubview(answerLine("你的作答", r.userDisplay))

        if settings.practice.showExplanation, !q.explanation.isEmpty {
            let line = UIView()
            line.translatesAutoresizingMaskIntoConstraints = false
            line.backgroundColor = pal.line
            line.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
            stack.addArrangedSubview(line)
            stack.addArrangedSubview(ZYText.label("解析", size: 12, color: sub))
            let explanation = UILabel()
            explanation.numberOfLines = 0
            explanation.attributedText = Markup.attributed(q.explanation,
                                                           font: UIFont.systemFont(ofSize: 13), color: text)
            stack.addArrangedSubview(explanation)
        }

        if !r.matched.isEmpty {
            stack.addArrangedSubview(ZYText.label("命中关键词：" + r.matched.joined(separator: "、"),
                                                  size: 11, color: pal.ok))
        }

        if let hint = aiHint(q) {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 6
            row.alignment = .top
            let bulb = UIImageView(image: ZYIcon.exclamation.image(size: 13, color: pal.warn, weight: 1.8))
            bulb.translatesAutoresizingMaskIntoConstraints = false
            bulb.setContentHuggingPriority(.required, for: .horizontal)
            row.addArrangedSubview(bulb)
            row.addArrangedSubview(ZYText.label(hint, size: 11, color: pal.warn))
            stack.addArrangedSubview(row)
        }

        let aiRow = UIStackView()
        aiRow.axis = .horizontal
        aiRow.spacing = 8
        aiRow.alignment = .center
        let explain = ZYSmallButton(settings.ai.model.isEmpty ? "AI 讲解（先在设置里配置）" : "AI 讲解",
                                    icon: .sparkle, pal: pal)
        explain.addTarget(self, action: #selector(onAIExplainTap), for: .touchUpInside)
        aiRow.addArrangedSubview(explain)
        let gen = ZYSmallButton(genBusy ? "生成中…" : "AI 同类题", icon: .doc, pal: pal)
        gen.isEnabled = !genBusy
        gen.addTarget(self, action: #selector(onGenSimilarTap), for: .touchUpInside)
        aiRow.addArrangedSubview(gen)
        stack.addArrangedSubview(aiRow)

        return box
    }

    /// 判分卡里的「标签 + 内容」一行。
    private func answerLine(_ title: String, _ raw: String, bold: Bool = false) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 6
        row.alignment = .top
        let tag = ZYText.label(title, size: 12, color: ZYTheme.subText(pal))
        tag.setContentHuggingPriority(.required, for: .horizontal)
        row.addArrangedSubview(tag)
        let content = UILabel()
        content.numberOfLines = 0
        content.attributedText = Markup.attributed(raw,
                                                   font: UIFont.systemFont(ofSize: 13,
                                                                           weight: bold ? .semibold : .regular),
                                                   color: ZYTheme.text(pal))
        row.addArrangedSubview(content)
        return row
    }

    // MARK: - 手写区（iPad）

    private func makeHandSection() -> UIStackView {
        let box = UIStackView()
        box.axis = .vertical
        box.spacing = 8
        box.alignment = .fill
        box.translatesAutoresizingMaskIntoConstraints = false

        // 草稿 / 答题 + 清空本页
        let row1 = UIStackView()
        row1.axis = .horizontal
        row1.spacing = 10
        row1.alignment = .center
        handPageChips = HandwritingModel.Page.allCases.enumerated().map { pair in
            let chip = ZYChip(pair.element.rawValue, on: hand.page == pair.element, pal: pal)
            chip.setTitle(pair.element.rawValue, for: .normal)
            chip.tag = pair.offset
            chip.addTarget(self, action: #selector(onHandPageTap(_:)), for: .touchUpInside)
            return chip
        }
        handPageChips.forEach { row1.addArrangedSubview($0) }
        let hint = ZYText.label("双指拖动平移 · 捏合缩放", size: 11, color: ZYTheme.subText(pal))
        hint.setContentHuggingPriority(.defaultLow, for: .horizontal)
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row1.addArrangedSubview(hint)
        let spacer1 = UIView()
        spacer1.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row1.addArrangedSubview(spacer1)
        let clear = ZYSmallButton("清空本页", icon: .trash, pal: pal)
        clear.addTarget(self, action: #selector(onClearHandTap), for: .touchUpInside)
        row1.addArrangedSubview(clear)
        box.addArrangedSubview(row1)

        // 钢笔 / 橡皮 + 粗细滑杆
        let row2 = UIStackView()
        row2.axis = .horizontal
        row2.spacing = 10
        row2.alignment = .center
        handToolChips = HandwritingModel.Tool.allCases.enumerated().map { pair in
            let chip = ZYChip(pair.element.rawValue, on: hand.tool == pair.element, pal: pal)
            chip.setTitle(pair.element.rawValue, for: .normal)
            chip.tag = pair.offset
            chip.addTarget(self, action: #selector(onHandToolTap(_:)), for: .touchUpInside)
            return chip
        }
        handToolChips.forEach { row2.addArrangedSubview($0) }
        let slider = UISlider()
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.minimumValue = 2
        slider.maximumValue = 40
        slider.value = Float(hand.tool == .eraser ? hand.eraserWidth : hand.penWidth)
        slider.addTarget(self, action: #selector(onHandWidthChange(_:)), for: .valueChanged)
        slider.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true
        row2.addArrangedSubview(slider)
        handSlider = slider
        let width = ZYText.label(String(format: "%.0f", slider.value), size: 11, color: ZYTheme.subText(pal))
        width.font = ZYText.mono(11)
        width.widthAnchor.constraint(equalToConstant: 26).isActive = true
        row2.addArrangedSubview(width)
        handWidthLabel = width
        let spacer2 = UIView()
        spacer2.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row2.addArrangedSubview(spacer2)
        box.addArrangedSubview(row2)

        let canvas = HandwritingCanvasView(model: hand, page: hand.page,
                                           penOnly: settings.handPenOnly, pal: pal)
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.backgroundColor = pal.surface
        canvas.layer.cornerRadius = 12
        canvas.layer.borderWidth = 1
        canvas.layer.borderColor = pal.line.cgColor
        canvas.clipsToBounds = true
        canvas.heightAnchor.constraint(greaterThanOrEqualToConstant: 320).isActive = true
        handCanvas = canvas
        box.addArrangedSubview(canvas)

        return box
    }

    /// 手写工具条跟着模型走：切页 / 换工具后重画选中态与粗细。
    private func refreshHandUI() {
        for (i, chip) in handPageChips.enumerated() where i < HandwritingModel.Page.allCases.count {
            chip.on = HandwritingModel.Page.allCases[i] == hand.page
        }
        for (i, chip) in handToolChips.enumerated() where i < HandwritingModel.Tool.allCases.count {
            chip.on = HandwritingModel.Tool.allCases[i] == hand.tool
        }
        let w = hand.tool == .eraser ? hand.eraserWidth : hand.penWidth
        handSlider?.value = Float(w)
        handWidthLabel?.text = String(format: "%.0f", w)
    }

    // MARK: - 计时

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.onTick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func onTick() {
        // 卷子还没就绪（正在问要不要续答）时不计时：此时 total 还是 0，
        // 考试模式会当场判「已到点」而交一份空卷。
        guard result == nil, !submitting, !session.isEmpty else { return }
        elapsed += 1
        updateTimeLabel()
        if !isPractice, remaining == 0, settings.exam.autoSubmitOnTimeout { submit() }
    }

    /// 考试模式切屏提示：离开 App 时提醒一次。
    @objc private func onResignActive() {
        guard !isPractice, result == nil, !submitting, !session.isEmpty else { return }
        store.toast("已离开考试页面")
    }

    // MARK: - 翻题与标记

    private func goPrev() { if index > 0 { index -= 1 } }

    private func goNext() { if index + 1 < session.count { index += 1 } }

    private func jump(to i: Int) { if session.indices.contains(i) { index = i } }

    private func showCurrent() {
        rebuildCard()
        updateProgress()
        updateFooter()
        scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.adjustedContentInset.top), animated: false)
    }

    @objc private func onPrevTap() {
        goPrev()
        showCurrent()
    }

    @objc private func onNextTap() {
        goNext()
        showCurrent()
    }

    @objc private func onFlagTap() {
        guard let q = currentQuestion else { return }
        toggleFlag(q)
        rebuildCard()
    }

    private func toggleFlag(_ q: Question) {
        if flagged.contains(q.id) { flagged.remove(q.id) } else { flagged.insert(q.id) }
    }

    // MARK: - 作答

    private func answer(_ q: Question) -> String { answers[q.id] ?? "" }

    private func setAnswer(_ q: Question, _ text: String) { answers[q.id] = text }

    private func answered(_ q: Question) -> Bool {
        let v = answers[q.id] ?? ""
        if q.type == .fill {
            return v.components(separatedBy: "||").contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }
        return !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func chosenLetters(_ q: Question) -> Set<Character> {
        Set((answers[q.id] ?? "").filter { $0.isLetter })
    }

    private func blankCount(_ q: Question) -> Int {
        max(1, q.answer.components(separatedBy: "||").count)
    }

    /// 填空第 i 空的当前内容：多个空在同一个答案串里用 || 分隔。
    private func blankText(_ q: Question, _ i: Int) -> String {
        let parts = (answers[q.id] ?? "").components(separatedBy: "||")
        return i < parts.count ? parts[i] : ""
    }

    private func setBlank(_ q: Question, _ i: Int, _ v: String) {
        var parts = (answers[q.id] ?? "").components(separatedBy: "||")
        while parts.count <= i { parts.append("") }
        parts[i] = v
        setAnswer(q, parts.joined(separator: "||"))
    }

    @objc private func onBlankChange(_ sender: UITextField) {
        guard let q = currentQuestion else { return }
        setBlank(q, sender.tag, sender.text ?? "")
    }

    private func choose(_ q: Question, _ letter: Character) {
        guard !revealed.contains(q.id) else { return }
        switch q.type {
        case .single:
            setAnswer(q, String(letter))
            revealIfInstant(q)
        case .multi:
            var cur = chosenLetters(q)
            if cur.contains(letter) { cur.remove(letter) } else { cur.insert(letter) }
            setAnswer(q, String(cur.sorted()))
        case .judge:
            setAnswer(q, letter == "A" ? "true" : "false")
            revealIfInstant(q)
        default:
            break
        }
        rebuildCard()
    }

    private func revealIfInstant(_ q: Question) {
        if isPractice, settings.practice.instantFeedback { revealed.insert(q.id) }
    }

    // MARK: - 练习态即时反馈

    /// 多选 / 填空 / 大题必须点「确认本题」才判分；其余题型看是否开了即时判分。
    private func needsConfirm(_ q: Question) -> Bool {
        if q.type == .multi || q.type == .fill || q.type == .shortAnswer || q.type == .programming { return true }
        return !settings.practice.instantFeedback
    }

    @objc private func onConfirmTap() {
        guard let q = currentQuestion else { return }
        revealed.insert(q.id)
        runAIReview(q)
        rebuildCard()
    }

    /// 「确认本题」后：先亮本地判分，再让 AI 复核这一题，结论覆盖到判分卡并随交卷落库。
    private func runAIReview(_ q: Question) {
        let ua = answers[q.id] ?? ""
        let local = Grader(settings.grading).grade(q, ua)
        guard AIGrade.eligible(q, local, settings: settings) else { return }
        aiBusy.insert(q.id)
        AIGrade.reviewVerbose(q, userAnswer: ua, local: local, settings: settings) { [weak self] r, e in
            guard let self = self else { return }
            // 错题统一在交卷时按 overrides 收集，练习中不重复计数。
            if let r = r {
                self.aiOverrides[q.id] = r
            } else if let e = e {
                self.store.toast(e)   // 失败原因透出，不再静默
            }
            self.aiBusy.remove(q.id)
            self.rebuildCard()
        }
    }

    /// 本地判分；本题已由 AI 复核过就用 AI 的结果。
    private func effectResult(_ q: Question) -> GradeResult {
        if let r = aiOverrides[q.id] { return r }
        return Grader(settings.grading).grade(q, answers[q.id] ?? "")
    }

    /// 填空 / 大题没开 AI 复核时给一句引导，不再静默失效。
    private func aiHint(_ q: Question) -> String? {
        if q.type == .fill, !settings.grading.aiFill {
            return "填空 AI 复核未开启：设置 → 判分 打开后，语义对但写法不同的答案也能救回。"
        }
        if q.type == .shortAnswer, !settings.grading.aiShort {
            return "大题 AI 复核未开启：设置 → 判分 打开后按要点给分。"
        }
        return nil
    }

    /// 看解析后这个选项的批改态：0 中性 / 1 是正确答案 / 2 选错了。
    private func optionState(_ q: Question, letter: Character, chosen: Bool) -> Int {
        guard revealed.contains(q.id) else { return 0 }
        let ans = q.answer.uppercased()
        let isRight: Bool
        if q.type == .judge {
            isRight = ans == (letter == "A" ? "TRUE" : "FALSE")
        } else {
            isRight = ans.contains(letter)
        }
        if isRight { return 1 }
        return chosen ? 2 : 0
    }

    // MARK: - AI 入口

    /// AI 讲解：把题目、我的作答和展示用参考答案交给辅导页。
    @objc private func onAIExplainTap() {
        guard let q = currentQuestion else { return }
        let ctx = AIContext(question: q,
                            userAnswer: answers[q.id] ?? "",
                            label: "第 " + String(index + 1) + " 题",
                            answerText: effectResult(q).answerDisplay)
        present(UINavigationController(rootViewController: AITutorViewController(ctx: ctx)), animated: true, completion: nil)
    }

    /// AI 同类题：生成一道同考点同题型的新题，追加进「AI 同类题」试卷。
    @objc private func onGenSimilarTap() {
        guard let q = currentQuestion, !genBusy else { return }
        genBusy = true
        rebuildCard()
        AIGen.generate(q, settings: settings) { [weak self] outcome in
            guard let self = self else { return }
            self.genBusy = false
            switch outcome {
            case .success(let nq):
                _ = self.store.addSimilarQuestions([nq], subject: self.paper.subject)
                self.store.toast("已生成同类题，追加到试卷「AI 同类题」")
            case .failure(let error):
                self.store.toast("生成同类题失败：" + error.localizedDescription)
            }
            self.rebuildCard()
        }
    }

    // MARK: - 手写区动作

    @objc private func onHandPageTap(_ sender: UIButton) {
        let pages = HandwritingModel.Page.allCases
        guard sender.tag < pages.count else { return }
        hand.page = pages[sender.tag]
        handCanvas?.setPage(pages[sender.tag])
        refreshHandUI()
    }

    @objc private func onHandToolTap(_ sender: UIButton) {
        let tools = HandwritingModel.Tool.allCases
        guard sender.tag < tools.count else { return }
        hand.tool = tools[sender.tag]
        handCanvas?.reload()
        refreshHandUI()
    }

    /// 粗细滑杆作用于当前工具：橡皮宽度或笔尖宽度。
    @objc private func onHandWidthChange(_ sender: UISlider) {
        let v = Double(sender.value)
        if hand.tool == .eraser { hand.eraserWidth = v } else { hand.penWidth = v }
        handWidthLabel?.text = String(format: "%.0f", v)
    }

    @objc private func onClearHandTap() {
        hand.clearCurrent()
        handCanvas?.reload()
    }

    // MARK: - 顶栏动作

    @objc private func onSaveTap() {
        saveProgress()
    }

    @objc private func onSkipAITap() {
        guard submitting else { return }
        skipAI = true
        rebuildHeader()
    }

    @objc private func onSubmitTap() {
        requestSubmit()
    }

    @objc private func onNavTap() {
        let items = session.enumerated().map { pair in
            QuizNavSheetViewController.Item(number: pair.offset + 1,
                                            current: pair.offset == index,
                                            flagged: flagged.contains(pair.element.id),
                                            answered: answered(pair.element))
        }
        let sheet = QuizNavSheetViewController(items: items, pal: pal) { [weak self] i in
            self?.jump(to: i)
            self?.showCurrent()
        }
        present(UINavigationController(rootViewController: sheet), animated: true, completion: nil)
    }

    // MARK: - 交卷

    /// 「完成 / 交卷」按钮：考试模式按设置先弹确认。
    private func requestSubmit() {
        guard result == nil, !submitting else { return }
        if !isPractice, settings.exam.confirmSubmit {
            let a = UIAlertController(title: "确认交卷？",
                                      message: "还有 " + String(unansweredCount) + " 题未作答。",
                                      preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "交卷", style: .default) { [weak self] _ in self?.submit() })
            a.addAction(UIAlertAction(title: "继续作答", style: .cancel, handler: nil))
            present(a, animated: true, completion: nil)
        } else {
            submit()
        }
    }

    /// 交卷：先让 AI 复核主观题（结论以 override 一次性并入判分），再写记录、清进度。
    private func submit() {
        guard result == nil, !submitting else { return }
        submitting = true
        skipAI = false
        rebuildHeader()

        var p = paper
        p.questions = session
        let run = SubmitRun(paper: p, qs: session, ans: answers, startAt: startAt, usedSec: elapsed)

        var pending = 0
        for q in run.qs {
            let local = Grader(settings.grading).grade(q, run.ans[q.id] ?? "")
            if AIGrade.eligible(q, local, settings: settings) { pending += 1 }
        }
        if pending > 0 {
            store.toast("🤖 AI 正在复核 " + String(pending) + " 道主观题…")
        }
        reviewStep(run, 0)
    }

    private func reviewStep(_ run: SubmitRun, _ i: Int) {
        if skipAI || i >= run.qs.count {
            finishSubmit(run)
            return
        }
        let q = run.qs[i]
        let ua = run.ans[q.id] ?? ""
        let local = Grader(settings.grading).grade(q, ua)
        guard AIGrade.eligible(q, local, settings: settings) else {
            reviewStep(run, i + 1)
            return
        }
        AIGrade.reviewVerbose(q, userAnswer: ua, local: local, settings: settings) { [weak self] r, e in
            guard let self = self else { return }
            if let r = r {
                run.overrides[q.id] = r
            } else if run.firstError == nil {
                run.firstError = e
            }
            self.reviewStep(run, i + 1)
        }
    }

    private func finishSubmit(_ run: SubmitRun) {
        if let e = run.firstError { store.toast(e) }
        let rec = store.submit(paper: run.paper, mode: mode, answers: run.ans,
                               startAt: run.startAt, usedSec: run.usedSec, overrides: run.overrides)
        aiOverrides.merge(run.overrides) { a, _ in a }
        result = rec
        submitting = false
        stopTimer()
        rebuildHeader()
        store.toast(isPractice ? "练习完成，得分 " + String(format: "%.1f", rec.gotScore) : "已交卷")
        showResult(rec)
    }

    private func showResult(_ rec: ExamRecord) {
        let vc = ResultViewController(record: rec)
        vc.hidesBottomBarWhenPushed = true
        // 成绩单是交卷后的终点：返回题库 / 重新开做都走下面两个按钮。
        vc.navigationItem.hidesBackButton = true
        vc.onDone = { [weak self] in
            self?.navigationController?.popToRootViewController(animated: true)
        }
        vc.onRetry = { [weak self] in
            guard let self = self else { return }
            self.navigationController?.popViewController(animated: true)
            self.restart()
        }
        navigationController?.pushViewController(vc, animated: true)
    }

    /// 一次交卷的现场：AI 复核结果与首个失败原因都攒在这里。
    private final class SubmitRun {
        let paper: Paper
        let qs: [Question]
        let ans: [String: String]
        let startAt: Date
        let usedSec: Int
        var overrides: [String: GradeResult] = [:]
        var firstError: String?

        init(paper: Paper, qs: [Question], ans: [String: String], startAt: Date, usedSec: Int) {
            self.paper = paper
            self.qs = qs
            self.ans = ans
            self.startAt = startAt
            self.usedSec = usedSec
        }
    }

    // MARK: - 进度保存与恢复

    /// 保存当前作答进度（含手写画布），退出后可继续作答。
    private func saveProgress(quiet: Bool = false) {
        guard result == nil, !submitting, !session.isEmpty else { return }
        let a = Attempt(id: AppStore.attemptId(paper.id, mode),
                        paperId: paper.id, paperTitle: paper.title, mode: mode,
                        index: index, answers: answers, flagged: flagged, revealed: revealed,
                        elapsed: elapsed, total: total, startAt: startAt, aiOverrides: aiOverrides,
                        order: session.map { $0.id },
                        draft: hand.draftData, answerSheet: hand.answerData,
                        savedAt: Date())
        store.saveAttempt(a)
        if !quiet { store.toast("进度已保存，可从试卷列表继续作答") }
    }

    /// 有存档先弹窗问「继续作答 / 重新开始」，不再默默恢复。
    private func prepare() {
        guard session.isEmpty else { return }
        if let a = store.attempt(paper.id, mode), attemptIsValid(a) {
            resumeAttempt = a
            let alert = UIAlertController(
                title: "发现未完成的作答",
                message: "这套卷子上次保存过作答进度：可以继续作答，或清除进度重新开始。",
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "继续作答", style: .default) { [weak self] _ in
                self?.resumeSaved()
            })
            alert.addAction(UIAlertAction(title: "重新开始", style: .destructive) { [weak self] _ in
                self?.restartFresh()
            })
            alert.addAction(UIAlertAction(title: "返回", style: .cancel) { [weak self] _ in
                self?.cancelResume()
                self?.navigationController?.popViewController(animated: true)
            })
            present(alert, animated: true, completion: nil)
            return
        }
        prepareFresh()
        rebuildAll()
    }

    /// 进度与当前卷题目是否对得上（题目增删过则视为失效）。
    private func attemptIsValid(_ a: Attempt) -> Bool {
        !paper.questions.isEmpty && restoredOrder(a).count == paper.questions.count
    }

    /// 按保存时的题目顺序还原（乱序卷保持同一顺序）。
    private func restoredOrder(_ a: Attempt) -> [Question] {
        let byId = Dictionary(paper.questions.map { ($0.id, $0) },
                              uniquingKeysWith: { first, _ in first })
        return a.order.compactMap { byId[$0] }
    }

    private func resumeSaved() {
        if let a = resumeAttempt { restoreAttempt(a) }
        resumeAttempt = nil
        rebuildAll()
    }

    private func restartFresh() {
        store.deleteAttempt(AppStore.attemptId(paper.id, mode))
        resumeAttempt = nil
        prepareFresh()
        rebuildAll()
    }

    /// 弹窗里选「返回」：不动存档，直接离开。
    private func cancelResume() {
        resumeAttempt = nil
    }

    private func restoreAttempt(_ a: Attempt) {
        let restored = restoredOrder(a)
        session = restored
        answers = a.answers
        flagged = a.flagged
        revealed = a.revealed
        index = min(max(0, a.index), max(0, restored.count - 1))
        elapsed = a.elapsed
        total = a.total
        startAt = a.startAt
        aiOverrides = a.aiOverrides
        hand.restore(draft: a.draft, answer: a.answerSheet)
        handCanvas?.reload()
        refreshHandUI()
        store.toast("已恢复上次保存的进度，可继续作答")
    }

    private func prepareFresh() {
        startAt = Date()
        session = QuizViewController.buildSession(paper, practice: isPractice, settings: settings)
        let mins = isPractice ? max(1, paper.duration)
            : max(1, settings.exam.duration > 0 ? settings.exam.duration : paper.duration)
        total = mins * 60
        elapsed = 0
    }

    /// 成绩单上的「再练一次」：清空作答与存档，重新组卷。
    private func restart() {
        result = nil
        answers = [:]
        revealed = []
        flagged = []
        index = 0
        elapsed = 0
        aiOverrides = [:]
        hand.reset()
        store.deleteAttempt(AppStore.attemptId(paper.id, mode))
        startAt = Date()
        session = QuizViewController.buildSession(paper, practice: isPractice, settings: settings)
        rebuildAll()
        handCanvas?.reload()
        refreshHandUI()
        startTimer()
    }

    // MARK: - 组卷（乱序 + 选项重排并同步重映射答案）

    static func buildSession(_ paper: Paper, practice: Bool, settings: Settings) -> [Question] {
        var qs = paper.questions
        let shuffleQ = practice ? settings.practice.shuffleQuestions : settings.exam.shuffleQuestions
        let shuffleO = practice ? settings.practice.shuffleOptions : settings.exam.shuffleOptions
        if shuffleQ { qs.shuffle() }
        if shuffleO {
            qs = qs.map { q -> Question in
                guard q.type == .single || q.type == .multi, q.options.count > 1 else { return q }
                let n = q.options.count
                var order = Array(0..<n)
                order.shuffle()
                var out = q
                out.options = order.map { q.options[$0] }
                out.answer = remapAnswer(q.answer, order: order)
                return out
            }
        }
        return qs
    }

    static func remapAnswer(_ answer: String, order: [Int]) -> String {
        var mapped: [Character] = []
        for ch in answer.uppercased() {
            guard let oldIdx = Grader.letters.firstIndex(of: ch) else { continue }
            guard let newIdx = order.firstIndex(of: oldIdx), newIdx < Grader.letters.count else { continue }
            mapped.append(Grader.letters[newIdx])
        }
        return String(Set(mapped).sorted())
    }
}

// MARK: - 简答输入

extension QuizViewController: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        guard let q = currentQuestion else { return }
        setAnswer(q, textView.text)
    }
}

// MARK: - 选项行

/// 单选 / 多选 / 判断的选项行：字母角标 + 选项内容，批改态用颜色区分。
private final class QuizOptionRow: UIControl {
    var onTap: (() -> Void)?

    init(letter: String, text: NSAttributedString, state: Int, chosen: Bool, pal: Palette) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let tint: UIColor
        if state == 1 {
            tint = pal.ok
        } else if state == 2 {
            tint = pal.bad
        } else if chosen {
            tint = pal.primary
        } else {
            tint = pal.line
        }
        let tinted = state != 0 || chosen
        backgroundColor = tinted ? tint.withAlphaComponent(0.12) : pal.surface2
        layer.cornerRadius = 12
        layer.borderWidth = 1
        layer.borderColor = tint.cgColor
        clipsToBounds = true

        let badge = UILabel()
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.text = letter
        badge.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        badge.textAlignment = .center
        badge.textColor = tinted ? .white : ZYTheme.text(pal)
        badge.backgroundColor = tinted ? tint : pal.fill
        badge.layer.cornerRadius = 13
        badge.clipsToBounds = true

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.numberOfLines = 0
        label.attributedText = text

        addSubview(badge)
        addSubview(label)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 26),
            badge.heightAnchor.constraint(equalToConstant: 26),
            label.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
        ])
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    @objc private func handleTap() { onTap?() }

    override var isEnabled: Bool {
        didSet { alpha = isEnabled ? 1 : 0.6 }
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : (isEnabled ? 1 : 0.6) }
    }
}

// MARK: - 题号抽屉

/// 题号抽屉：格子按当前题 / 标记 / 已答 / 未答着色。
private final class QuizNavSheetViewController: UIViewController,
                                               UICollectionViewDataSource,
                                               UICollectionViewDelegate {
    struct Item {
        let number: Int
        let current: Bool
        let flagged: Bool
        let answered: Bool
    }

    private let items: [Item]
    private let pal: Palette
    private let onPick: (Int) -> Void
    private var collection: UICollectionView!

    init(items: [Item], pal: Palette, onPick: @escaping (Int) -> Void) {
        self.items = items
        self.pal = pal
        self.onPick = onPick
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "题号"
        view.backgroundColor = pal.bg

        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: 48, height: 40)
        layout.minimumInteritemSpacing = 10
        layout.minimumLineSpacing = 10
        layout.sectionInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.translatesAutoresizingMaskIntoConstraints = false
        collection.backgroundColor = .clear
        collection.dataSource = self
        collection.delegate = self
        collection.register(QuizNavCell.self, forCellWithReuseIdentifier: "cell")
        view.addSubview(collection)
        NSLayoutConstraint.activate([
            collection.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            collection.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collection.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        let close = ZYIcon.cross.image(size: 18, color: pal.primary, weight: 2)
            .withRenderingMode(.alwaysOriginal)
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: close, style: .plain,
                                                            target: self, action: #selector(onClose))
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.navigationBar.barStyle = pal.dark ? .black : .default
        navigationController?.navigationBar.barTintColor = pal.surface
        navigationController?.navigationBar.tintColor = pal.primary
        navigationController?.navigationBar.isTranslucent = false
    }

    @objc private func onClose() { dismiss(animated: true, completion: nil) }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView,
                        cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "cell", for: indexPath)
        (cell as? QuizNavCell)?.configure(items[indexPath.item], pal: pal)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        onPick(indexPath.item)
        dismiss(animated: true, completion: nil)
    }
}

private final class QuizNavCell: UICollectionViewCell {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 10
        contentView.clipsToBounds = true
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
        label.textAlignment = .center
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func configure(_ item: QuizNavSheetViewController.Item, pal: Palette) {
        label.text = String(item.number)
        if item.current {
            contentView.backgroundColor = pal.primary
            contentView.layer.borderWidth = 1
            contentView.layer.borderColor = UIColor.white.withAlphaComponent(0.5).cgColor
            label.textColor = .white
        } else {
            contentView.layer.borderWidth = 0
            if item.flagged {
                contentView.backgroundColor = pal.warn.withAlphaComponent(0.25)
            } else if item.answered {
                contentView.backgroundColor = pal.primary.withAlphaComponent(0.16)
            } else {
                contentView.backgroundColor = pal.fill
            }
            label.textColor = ZYTheme.text(pal)
        }
    }
}
