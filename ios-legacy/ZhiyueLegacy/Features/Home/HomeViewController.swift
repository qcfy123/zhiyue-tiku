//
//  HomeViewController.swift
//  智阅题库 · 旧版（iOS 12）· 题库首页 / 试卷详情
//
//  统计卡 + 科目筛选 + 试卷列表；iOS 12 没有 contextMenu，
//  「设置科目 / 删除试卷」改成长按弹出的操作表，左滑只清作答进度。
//

import UIKit

// MARK: - 标签自动换行

/// 一排小标签：放不下自动折行。
final class ZYTagFlowRow: UIView {
    private var items: [UIView] = []
    private let hSpacing: CGFloat
    private let vSpacing: CGFloat
    private var widthHint: CGFloat
    private var laidOutWidth: CGFloat = -1

    init(_ items: [UIView] = [], width: CGFloat, hSpacing: CGFloat = 6, vSpacing: CGFloat = 6) {
        self.items = []
        self.widthHint = width
        self.hSpacing = hSpacing
        self.vSpacing = vSpacing
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setItems(items, width: width)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func setItems(_ newItems: [UIView], width: CGFloat) {
        items.forEach { $0.removeFromSuperview() }
        items = newItems
        widthHint = width
        laidOutWidth = -1
        for v in newItems {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func place(width: CGFloat, apply: Bool) -> CGFloat {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for v in items {
            let s = v.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            if x > 0, x + s.width > width {
                y += rowHeight + vSpacing
                x = 0
                rowHeight = 0
            }
            if apply { v.frame = CGRect(x: x, y: y, width: s.width, height: s.height) }
            x += s.width + hSpacing
            rowHeight = max(rowHeight, s.height)
        }
        return y + rowHeight
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: place(width: widthHint, apply: false))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        if abs(bounds.width - laidOutWidth) > 0.5 {
            laidOutWidth = bounds.width
            widthHint = bounds.width
            invalidateIntrinsicContentSize()
        }
        _ = place(width: bounds.width, apply: true)
    }
}

// MARK: - 首页

/// 题库首页。
final class HomeViewController: ZYViewController {
    private enum Row {
        case stat
        case empty
        case chips
        case noSubject
        case paper(Paper)
    }

    private var tableView: UITableView!
    private var rows: [Row] = []
    /// 试卷科目筛选；"" = 全部。
    private var subjectFilter = ""

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "智阅题库"

        let tv = UITableView(frame: .zero, style: .plain)
        tv.translatesAutoresizingMaskIntoConstraints = false
        tv.separatorStyle = .none
        tv.rowHeight = UITableView.automaticDimension
        tv.estimatedRowHeight = 120
        tv.showsVerticalScrollIndicator = false
        tv.contentInset = UIEdgeInsets(top: 6, left: 0, bottom: 24, right: 0)
        tv.dataSource = self
        tv.delegate = self
        tv.register(HomeCardCell.self, forCellReuseIdentifier: "card")
        view.addSubview(tv)
        NSLayoutConstraint.activate([
            tv.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tv.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            tv.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            tv.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        tableView = tv

        tv.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(onLongPress(_:))))
        applyTheme()
    }

    override func applyTheme() {
        guard tableView != nil else { return }
        tableView.backgroundColor = pal.bg
        installNavItems()
        reload()
    }

    // MARK: - 数据

    private var filteredPapers: [Paper] {
        subjectFilter.isEmpty ? store.papers : store.papers.filter { $0.subject == subjectFilter }
    }

    /// 这套卷子有没有保存过作答进度：决定左滑「清除作答」和卡片上的进度提示。
    private func hasAttempt(_ paper: Paper) -> Bool {
        store.attempt(paper.id, "practice") != nil || store.attempt(paper.id, "exam") != nil
    }

    private func rebuildRows() {
        var out: [Row] = [.stat]
        if store.papers.isEmpty {
            out.append(.empty)
        } else {
            if !store.allSubjects.isEmpty { out.append(.chips) }
            let list = filteredPapers
            if list.isEmpty { out.append(.noSubject) }
            for p in list { out.append(.paper(p)) }
        }
        rows = out
    }

    private func reload() {
        rebuildRows()
        tableView.reloadData()
    }

    private func installNavItems() {
        let ai = UIButton(type: .system)
        ai.setImage(ZYIcon.sparkle.image(size: 14, color: pal.gradStart, weight: 2), for: .normal)
        ai.setTitle("AI", for: .normal)
        ai.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .bold)
        ai.setTitleColor(pal.gradEnd, for: .normal)
        ai.imageEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
        ai.addTarget(self, action: #selector(openAI), for: .touchUpInside)
        navigationItem.leftBarButtonItem = UIBarButtonItem(customView: ai)

        let importButton = UIButton(type: .system)
        importButton.setImage(ZYIcon.share.image(size: 18, color: pal.primary, weight: 2), for: .normal)
        importButton.addTarget(self, action: #selector(openImport), for: .touchUpInside)
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: importButton)
    }

    // MARK: - 动作

    @objc private func openAI() {
        navigationController?.pushViewController(AIHubViewController(), animated: true)
    }

    @objc private func openImport() {
        navigationController?.pushViewController(ImportViewController(), animated: true)
    }

    @objc private func loadSamples() {
        let samples = SampleBank.papers()
        for p in samples { store.addPaper(p) }
        store.toast("已载入 " + String(samples.count) + " 套示例试卷")
    }

    @objc private func onAllChip() {
        subjectFilter = ""
        reload()
    }

    @objc private func onSubjectChip(_ sender: ZYChip) {
        subjectFilter = sender.currentTitle ?? ""
        reload()
    }

    /// 长按试卷卡片：设置科目 / 删除试卷。
    @objc private func onLongPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        let point = g.location(in: tableView)
        guard let ip = tableView.indexPathForRow(at: point),
              case .paper(let p) = rows[ip.row] else { return }
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "设置科目", style: .default) { [weak self] _ in
            self?.askSubject(p)
        })
        sheet.addAction(UIAlertAction(title: "删除这套试卷", style: .destructive) { [weak self] _ in
            self?.confirmDelete(p)
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = tableView
            pop.sourceRect = CGRect(x: point.x, y: point.y, width: 1, height: 1)
        }
        present(sheet, animated: true, completion: nil)
    }

    private func askSubject(_ paper: Paper) {
        let a = UIAlertController(title: "设置科目",
                                  message: "科目用于试卷 / 错题 / 记录的分类筛选；留空表示清除科目。",
                                  preferredStyle: .alert)
        a.addTextField { tf in
            tf.placeholder = "如：数学 / 语文 / 物理"
            tf.text = paper.subject
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
        }
        a.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak a] _ in
            let s = (a?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespaces)
            self?.setSubject(s, for: paper)
        })
        a.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        present(a, animated: true, completion: nil)
    }

    /// 给试卷归类科目；留空表示清除科目。
    private func setSubject(_ subject: String, for paper: Paper) {
        store.setPaperSubject(paper.id, subject)
        store.toast(subject.isEmpty
                    ? "已清除「" + paper.title + "」的科目"
                    : "「" + paper.title + "」科目已设为 " + subject)
    }

    private func confirmDelete(_ paper: Paper) {
        let a = UIAlertController(title: "删除这套试卷？",
                                  message: "题库文件删除后不可恢复，错题集与记录不受影响。",
                                  preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
            self?.store.deletePaper(paper.id)
            self?.store.toast("已删除：" + paper.title)
        })
        a.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        present(a, animated: true, completion: nil)
    }

    /// 清掉这套卷全部已保存进度（练习 + 考试一起）。
    private func clearAttempts(_ paper: Paper) {
        store.deleteAttempts(for: paper.id)
        store.toast("已清除「" + paper.title + "」保存的作答进度")
    }

    // MARK: - 行内容

    private func statCard() -> UIView {
        let hero = HeroCardView(pal: pal)
        let title = ZYText.label("自动批改 · 离线可用", size: 17, weight: .semibold, color: .white)
        let stats: [(String, String)] = [
            (String(store.papers.count), "试卷"),
            (String(store.totalQuestions), "题目"),
            (String(store.records.count), "做题次数"),
            (String(format: "%.0f%%", store.accuracy * 100), "平均正确率"),
            (String(store.wrong.count), "错题")
        ]
        let h = UIStackView(arrangedSubviews: stats.map { heroStat(value: $0.0, label: $0.1) })
        h.axis = .horizontal
        h.distribution = .fillEqually
        h.spacing = 0
        let v = UIStackView(arrangedSubviews: [title, h])
        v.axis = .vertical
        v.spacing = 12
        pin(v, to: hero, insets: UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))
        return hero
    }

    private func heroStat(value: String, label: String) -> UIView {
        let v = ZYText.label(value, size: 17, weight: .bold, color: .white, lines: 1)
        v.textAlignment = .center
        v.adjustsFontSizeToFitWidth = true
        v.minimumScaleFactor = 0.7
        let l = ZYText.label(label, size: 11, color: UIColor.white.withAlphaComponent(0.8), lines: 1)
        l.textAlignment = .center
        l.adjustsFontSizeToFitWidth = true
        l.minimumScaleFactor = 0.7
        let s = UIStackView(arrangedSubviews: [v, l])
        s.axis = .vertical
        s.spacing = 2
        return s
    }

    private func emptyCard() -> UIView {
        let empty = ZYEmptyState(icon: .doc,
                                 title: "题库还是空的",
                                 hint: "点右上角导入 JSON / CSV，或直接载入内置示例题库",
                                 pal: pal)
        let load = ZYButton("载入示例题库", style: .prominent, pal: pal)
        load.addTarget(self, action: #selector(loadSamples), for: .touchUpInside)
        let v = UIStackView(arrangedSubviews: [empty, load])
        v.axis = .vertical
        v.spacing = 4
        return v
    }

    private func chipsRow() -> UIView {
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsHorizontalScrollIndicator = false
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.heightAnchor.constraint(equalToConstant: 32),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        let all = ZYChip("全部", on: subjectFilter.isEmpty, pal: pal)
        all.addTarget(self, action: #selector(onAllChip), for: .touchUpInside)
        stack.addArrangedSubview(all)
        for s in store.allSubjects {
            let chip = ZYChip(s, on: subjectFilter == s, pal: pal)
            chip.addTarget(self, action: #selector(onSubjectChip(_:)), for: .touchUpInside)
            stack.addArrangedSubview(chip)
        }
        return scroll
    }

    private func paperCard(_ paper: Paper, width: CGFloat) -> UIView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 8

        let titleLabel = ZYText.label(paper.title, size: 16, weight: .semibold, color: ZYTheme.text(pal))
        let chev = UIImageView(image: ZYIcon.chevronRight.image(size: 12, color: ZYTheme.subText(pal), weight: 2))
        chev.setContentHuggingPriority(.required, for: .horizontal)
        let head = UIStackView(arrangedSubviews: [titleLabel, chev])
        head.axis = .horizontal
        head.alignment = .top
        head.spacing = 8
        stack.addArrangedSubview(head)

        if !paper.summary.isEmpty {
            stack.addArrangedSubview(ZYText.label(paper.summary, size: 13, color: ZYTheme.subText(pal), lines: 2))
        }

        stack.addArrangedSubview(ZYTagFlowRow(paperTags(paper), width: width))

        var counts: [QType: Int] = [:]
        for q in paper.questions { counts[q.type, default: 0] += 1 }
        var typeTags: [UIView] = []
        for t in QType.allCases {
            if let n = counts[t], n > 0 {
                typeTags.append(ZYTag(t.short + " " + String(n), color: ZYTheme.subText(pal)))
            }
        }
        if !typeTags.isEmpty {
            stack.addArrangedSubview(ZYTagFlowRow(typeTags, width: width))
        }

        if hasAttempt(paper) {
            let icon = UIImageView(image: ZYIcon.refresh.image(size: 12, color: pal.warn, weight: 2))
            let note = ZYText.label("有已保存的作答进度，进入后可继续作答", size: 11, color: pal.warn)
            let row = UIStackView(arrangedSubviews: [icon, note])
            row.axis = .horizontal
            row.alignment = .center
            row.spacing = 4
            stack.addArrangedSubview(row)
        }
        return stack
    }

    /// 试卷属性小标签：科目 / 题数 / 满分 / 建议时长。
    private func paperTags(_ paper: Paper) -> [UIView] {
        var out: [UIView] = []
        if !paper.subject.isEmpty { out.append(ZYTag(paper.subject, color: pal.primary)) }
        out.append(ZYTag(String(paper.questions.count) + " 题", color: ZYTheme.subText(pal)))
        out.append(ZYTag("满分 " + String(format: "%.0f", paper.totalScore), color: ZYTheme.subText(pal)))
        out.append(ZYTag("建议 " + String(paper.duration) + " 分钟", color: ZYTheme.subText(pal)))
        return out
    }
}

// MARK: - 列表

extension HomeViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "card", for: indexPath) as! HomeCardCell
        let width = tableView.bounds.width - 60
        switch rows[indexPath.row] {
        case .stat:
            cell.setContent(statCard(), pal: pal, styled: true)
        case .empty:
            cell.setContent(emptyCard(), pal: pal, styled: true)
        case .chips:
            cell.setContent(chipsRow(), pal: pal, styled: false, inset: 4)
        case .noSubject:
            let note = ZYText.label("该科目下暂无试卷，长按试卷卡片可设置科目", size: 13, color: ZYTheme.subText(pal))
            cell.setContent(note, pal: pal, styled: false, inset: 4)
        case .paper(let p):
            cell.setContent(paperCard(p, width: width), pal: pal, styled: true)
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard case .paper(let p) = rows[indexPath.row] else { return }
        navigationController?.pushViewController(PaperDetailViewController(paper: p), animated: true)
    }

    /// 有已保存作答进度的试卷才出现「清除作答」左滑按钮。
    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard case .paper(let p) = rows[indexPath.row], hasAttempt(p) else { return nil }
        let clear = UIContextualAction(style: .destructive, title: "清除作答") { [weak self] _, _, done in
            self?.clearAttempts(p)
            done(true)
        }
        let config = UISwipeActionsConfiguration(actions: [clear])
        config.performsFirstActionWithFullSwipe = false
        return config
    }
}

// MARK: - 试卷详情

final class PaperDetailViewController: ZYViewController {
    /// 传进来时的试卷：库里的那份被删后仍能显示，不会崩。
    private let snapshot: Paper
    private var stack: UIStackView!

    init(paper: Paper) {
        snapshot = paper
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "试卷详情"
        stack = makeScrollStack(spacing: 14,
                                inset: UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16)).stack
        applyTheme()
    }

    override func applyTheme() {
        guard stack != nil else { return }
        refresh()
    }

    /// 试卷可能被改过（科目 / 题目），优先取库里的最新一份。
    private var paper: Paper {
        store.papers.first(where: { $0.id == snapshot.id }) ?? snapshot
    }

    /// 有已保存进度时按钮改成「继续…」。
    private func hasAttempt(_ mode: String) -> Bool {
        store.attempt(paper.id, mode) != nil
    }

    private func refresh() {
        stack.arrangedSubviews.forEach {
            stack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let p = paper
        let width = view.bounds.width - 64

        let head = ZYCard(pal: pal, radius: 14, inset: 16, spacing: 8)
        head.add(ZYText.label(p.title, size: 20, weight: .bold, color: ZYTheme.text(pal)))
        if !p.summary.isEmpty {
            head.add(ZYText.label(p.summary, size: 15, color: ZYTheme.subText(pal)))
        }
        head.add(ZYTagFlowRow(detailTags(p), width: width))
        stack.addArrangedSubview(head)

        let practice = ZYButton(hasAttempt("practice") ? "继续练习（有已保存进度）" : "开始练习（即时判分 + 解析）",
                                style: .prominent, icon: .pencil, pal: pal)
        practice.addTarget(self, action: #selector(startPractice), for: .touchUpInside)
        stack.addArrangedSubview(practice)

        let exam = ZYButton(hasAttempt("exam") ? "继续考试（有已保存进度）" : "开始考试（限时 + 交卷统一判分）",
                            style: .plain, icon: .timer, pal: pal)
        exam.addTarget(self, action: #selector(startExam), for: .touchUpInside)
        stack.addArrangedSubview(exam)

        let preview = ZYCard(pal: pal, radius: 14, inset: 16, spacing: 8)
        preview.add(ZYText.label("题目预览", size: 17, weight: .semibold, color: ZYTheme.text(pal)))
        for (i, q) in p.questions.enumerated() {
            preview.add(questionRow(number: i + 1, q: q))
        }
        stack.addArrangedSubview(preview)

        let delete = ZYButton("删除这套试卷", style: .danger, icon: .trash, pal: pal)
        delete.addTarget(self, action: #selector(confirmDelete), for: .touchUpInside)
        stack.addArrangedSubview(delete)
    }

    private func detailTags(_ p: Paper) -> [UIView] {
        var out: [UIView] = []
        if !p.subject.isEmpty { out.append(ZYTag(p.subject, color: pal.primary)) }
        out.append(ZYTag(String(p.questions.count) + " 题", color: ZYTheme.subText(pal)))
        out.append(ZYTag("满分 " + String(format: "%.0f", p.totalScore), color: ZYTheme.subText(pal)))
        out.append(ZYTag("建议 " + String(p.duration) + " 分钟", color: ZYTheme.subText(pal)))
        return out
    }

    private func questionRow(number: Int, q: Question) -> UIView {
        let num = ZYText.label(String(number), size: 12, weight: .bold, color: ZYTheme.text(pal), lines: 1)
        num.textAlignment = .center
        num.backgroundColor = pal.fill
        num.layer.cornerRadius = 10
        num.clipsToBounds = true
        NSLayoutConstraint.activate([
            num.widthAnchor.constraint(equalToConstant: 20),
            num.heightAnchor.constraint(equalToConstant: 20)
        ])
        let text = UILabel()
        text.translatesAutoresizingMaskIntoConstraints = false
        text.numberOfLines = 2
        text.attributedText = Markup.attributed(q.question, font: UIFont.systemFont(ofSize: 15),
                                                color: ZYTheme.text(pal))
        let meta = ZYText.label(q.type.short + " · " + String(format: "%.0f", q.score) + " 分",
                                size: 11, color: ZYTheme.subText(pal))
        let col = UIStackView(arrangedSubviews: [text, meta])
        col.axis = .vertical
        col.spacing = 3
        let row = UIStackView(arrangedSubviews: [num, col])
        row.axis = .horizontal
        row.alignment = .top
        row.spacing = 8
        return row
    }

    // MARK: - 动作

    @objc private func startPractice() { pushQuiz("practice") }

    @objc private func startExam() { pushQuiz("exam") }

    private func pushQuiz(_ mode: String) {
        let vc = QuizViewController(paper: paper, mode: mode)
        vc.hidesBottomBarWhenPushed = true
        navigationController?.pushViewController(vc, animated: true)
    }

    @objc private func confirmDelete() {
        alert("确认删除？", "", actions: [
            UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
                guard let self = self else { return }
                self.store.deletePaper(self.paper.id)
                self.navigationController?.popViewController(animated: true)
            },
            UIAlertAction(title: "取消", style: .cancel, handler: nil)
        ])
    }
}

// MARK: - 私有视图

/// 主题色渐变卡（统计卡）。
private final class HeroCardView: UIView {
    private let grad = CAGradientLayer()

    init(pal: Palette) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        grad.colors = [pal.gradStart.cgColor, pal.gradEnd.cgColor]
        grad.startPoint = CGPoint(x: 0, y: 0)
        grad.endPoint = CGPoint(x: 1, y: 1)
        layer.insertSublayer(grad, at: 0)
        layer.cornerRadius = 14
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func layoutSubviews() {
        super.layoutSubviews()
        grad.frame = bounds
    }
}

/// 圆角卡片单元：每次配置都重建内容。
private final class HomeCardCell: UITableViewCell {
    private let card = UIView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func setContent(_ view: UIView, pal: Palette, styled: Bool, inset: CGFloat = 14) {
        card.subviews.forEach { $0.removeFromSuperview() }
        if styled {
            card.zyCardStyle(pal, radius: 14)
        } else {
            card.backgroundColor = .clear
            card.layer.borderWidth = 0
            card.layer.shadowOpacity = 0
        }
        view.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: card.topAnchor, constant: inset),
            view.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: inset),
            view.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -inset),
            view.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -inset)
        ])
    }
}
