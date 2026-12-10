//
//  WrongBookViewController.swift
//  智阅题库 · 错题集
//
//  筛选、多选、重做、批量出同类题都在这里（对应新版 WrongBookViewModel 的逻辑）。
//

import UIKit

private final class WrongCell: UITableViewCell {
    private let card = UIView()
    private let mark = UIView()
    private let markIcon = UIImageView()
    private let tags = UIStackView()
    private let questionLabel = UILabel()
    private let paperLabel = UILabel()
    private let timeLabel = UILabel()
    private let chevron = UIImageView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none

        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5)
        ])

        mark.translatesAutoresizingMaskIntoConstraints = false
        mark.layer.cornerRadius = 11
        mark.clipsToBounds = true
        markIcon.contentMode = .center
        markIcon.translatesAutoresizingMaskIntoConstraints = false
        mark.addSubview(markIcon)
        NSLayoutConstraint.activate([
            mark.widthAnchor.constraint(equalToConstant: 22),
            mark.heightAnchor.constraint(equalToConstant: 22),
            markIcon.centerXAnchor.constraint(equalTo: mark.centerXAnchor),
            markIcon.centerYAnchor.constraint(equalTo: mark.centerYAnchor)
        ])

        tags.axis = .horizontal
        tags.spacing = 6
        tags.alignment = .center

        questionLabel.numberOfLines = 3
        questionLabel.lineBreakMode = .byTruncatingTail

        paperLabel.font = UIFont.systemFont(ofSize: 11)
        paperLabel.numberOfLines = 1
        paperLabel.lineBreakMode = .byTruncatingTail
        paperLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        paperLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timeLabel.font = UIFont.systemFont(ofSize: 11)
        timeLabel.numberOfLines = 1
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let bottomSpacer = UIView()
        bottomSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let bottomRow = UIStackView(arrangedSubviews: [paperLabel, bottomSpacer, timeLabel])
        bottomRow.axis = .horizontal
        bottomRow.spacing = 8
        bottomRow.alignment = .center

        let col = UIStackView(arrangedSubviews: [tags, questionLabel, bottomRow])
        col.axis = .vertical
        col.spacing = 6
        col.alignment = .fill

        chevron.contentMode = .center
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [mark, col, chevron])
        row.axis = .horizontal
        row.spacing = 10
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func configure(_ item: WrongItem, selecting: Bool, checked: Bool, pal: Palette) {
        card.zyCardStyle(pal, radius: 14)

        mark.isHidden = !selecting
        mark.backgroundColor = checked ? pal.primary : .clear
        mark.layer.borderWidth = checked ? 0 : 1.5
        mark.layer.borderColor = ZYTheme.subText(pal).withAlphaComponent(0.5).cgColor
        markIcon.image = checked ? ZYIcon.check.image(size: 14, color: .white, weight: 2.4) : nil

        for v in tags.arrangedSubviews {
            tags.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        tags.addArrangedSubview(ZYTag(item.question.type.short, color: pal.primary))
        tags.addArrangedSubview(ZYTag("错 " + String(item.wrongCount) + " 次", color: pal.bad))
        if !item.subject.isEmpty {
            let subjectTag = ZYTag(item.subject, color: ZYTheme.subText(pal))
            subjectTag.lineBreakMode = .byTruncatingTail
            subjectTag.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            tags.addArrangedSubview(subjectTag)
        }
        if item.mastered { tags.addArrangedSubview(ZYTag("已掌握", color: pal.ok)) }
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tags.addArrangedSubview(spacer)

        questionLabel.attributedText = Markup.attributed(item.question.question,
                                                          font: UIFont.systemFont(ofSize: 15),
                                                          color: ZYTheme.text(pal))
        paperLabel.text = item.paperTitle
        paperLabel.textColor = ZYTheme.subText(pal)
        timeLabel.text = String(Clock.display(item.lastAt).prefix(16))
        timeLabel.textColor = ZYTheme.subText(pal)
        chevron.image = ZYIcon.chevronRight.image(size: 12, color: ZYTheme.subText(pal), weight: 2)
    }
}

class WrongBookViewController: ZYViewController {

    // MARK: - 状态

    /// 0 全部 / 1 未掌握 / 2 已掌握。
    private var filter = 0
    /// 科目筛选；"" = 全部。
    private var subjectFilter = ""
    /// 多选模式：批量重做 / 批量出同类题。
    private var selecting = false
    private var selected = Set<String>()
    /// 批量生成同类题进行中。
    private var genBusy = false
    /// 批量生成进度：已完成 / 总数。
    private var genDone = 0
    private var genTotal = 0

    // MARK: - 界面

    private let rootStack = UIStackView()
    private let segmented = UISegmentedControl(items: ["全部", "未掌握", "已掌握"])
    private let chipsScroll = UIScrollView()
    private let chipsStack = UIStackView()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyHost = UIView()
    private let selectBar = UIView()
    private let selectStack = UIStackView()
    private var built = false
    /// 左滑删除时系统自己收走那一行：删除动画期间不能刷列表（行数对不上会崩）。
    private var skipTableReload = false

    private let cellId = "WrongCell"

    // MARK: - 列表

    private var items: [WrongItem] {
        var list = store.wrong
        if !subjectFilter.isEmpty { list = list.filter { $0.subject == subjectFilter } }
        switch filter {
        case 1: list = list.filter { !$0.mastered }
        case 2: list = list.filter { $0.mastered }
        default: break
        }
        return list
    }

    /// 错题里出现过的科目（并上试卷科目，保证新设科目也能筛）。
    private var subjects: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for s in store.wrong.map({ $0.subject }) where !s.isEmpty && seen.insert(s).inserted { out.append(s) }
        for s in store.allSubjects where !s.isEmpty && seen.insert(s).inserted { out.append(s) }
        return out.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var hasWrong: Bool { !store.wrong.isEmpty }

    /// 已选错题对应的题目；生成同类题与重做都按它取题。
    private var selectedQuestions: [Question] {
        items.filter { selected.contains($0.id) }.map { $0.question }
    }

    private func filterTitle(_ f: Int) -> String {
        switch f {
        case 1: return "未掌握 " + String(store.unmastered)
        case 2: return "已掌握 " + String(store.wrong.count - store.unmastered)
        default: return "全部 " + String(store.wrong.count)
        }
    }

    private var selectAllTitle: String {
        selected.count == items.count && !items.isEmpty ? "取消全选" : "全选"
    }

    /// 菜单里的重做：多选时重做选中题，否则重做当前列表。
    private var redoMenuTitle: String { selecting ? "重做选中题" : "重做当前列表" }

    private var canRedoFromMenu: Bool { !((selecting && selected.isEmpty) || items.isEmpty) }

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "错题集"
        build()
        built = true
        applyTheme()
    }

    private func build() {
        rootStack.axis = .vertical
        rootStack.alignment = .fill
        rootStack.spacing = 0
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            rootStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])

        // 统计 + 科目筛选
        segmented.translatesAutoresizingMaskIntoConstraints = false
        segmented.addTarget(self, action: #selector(onFilter(_:)), for: .valueChanged)
        chipsScroll.showsHorizontalScrollIndicator = false
        chipsScroll.translatesAutoresizingMaskIntoConstraints = false
        chipsStack.axis = .horizontal
        chipsStack.spacing = 8
        chipsStack.alignment = .center
        chipsStack.translatesAutoresizingMaskIntoConstraints = false
        chipsScroll.addSubview(chipsStack)
        NSLayoutConstraint.activate([
            chipsScroll.heightAnchor.constraint(equalToConstant: 32),
            chipsStack.topAnchor.constraint(equalTo: chipsScroll.contentLayoutGuide.topAnchor),
            chipsStack.bottomAnchor.constraint(equalTo: chipsScroll.contentLayoutGuide.bottomAnchor),
            chipsStack.leadingAnchor.constraint(equalTo: chipsScroll.contentLayoutGuide.leadingAnchor, constant: 2),
            chipsStack.trailingAnchor.constraint(equalTo: chipsScroll.contentLayoutGuide.trailingAnchor, constant: -2),
            chipsStack.heightAnchor.constraint(equalTo: chipsScroll.frameLayoutGuide.heightAnchor)
        ])
        let header = UIStackView(arrangedSubviews: [segmented, chipsScroll])
        header.axis = .vertical
        header.spacing = 8
        header.alignment = .fill
        header.isLayoutMarginsRelativeArrangement = true
        header.layoutMargins = UIEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        rootStack.addArrangedSubview(header)

        // 错题列表
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(WrongCell.self, forCellReuseIdentifier: cellId)
        tableView.separatorStyle = .none
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 96
        tableView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 16, right: 0)
        rootStack.addArrangedSubview(tableView)
        rootStack.addArrangedSubview(emptyHost)

        // 多选底栏
        selectBar.translatesAutoresizingMaskIntoConstraints = false
        selectStack.axis = .vertical
        selectStack.spacing = 8
        selectStack.alignment = .fill
        selectStack.translatesAutoresizingMaskIntoConstraints = false
        selectBar.addSubview(selectStack)
        NSLayoutConstraint.activate([
            selectStack.topAnchor.constraint(equalTo: selectBar.topAnchor, constant: 9),
            selectStack.leadingAnchor.constraint(equalTo: selectBar.leadingAnchor, constant: 14),
            selectStack.trailingAnchor.constraint(equalTo: selectBar.trailingAnchor, constant: -14),
            selectStack.bottomAnchor.constraint(equalTo: selectBar.bottomAnchor, constant: -9)
        ])
        rootStack.addArrangedSubview(selectBar)
    }

    override func applyTheme() {
        guard built else { return }
        view.backgroundColor = pal.bg
        tableView.backgroundColor = pal.bg
        emptyHost.backgroundColor = pal.bg
        selectBar.backgroundColor = pal.surface

        segmented.tintColor = pal.primary
        for i in 0..<3 { segmented.setTitle(filterTitle(i), forSegmentAt: i) }
        segmented.selectedSegmentIndex = filter
        rebuildChips()
        rebuildEmpty()

        let empty = items.isEmpty
        tableView.isHidden = empty
        emptyHost.isHidden = !empty
        if !skipTableReload { tableView.reloadData() }
        refreshSelectBar()
        refreshNav()
    }

    private func rebuildChips() {
        let list = subjects
        chipsScroll.isHidden = list.isEmpty
        for v in chipsStack.arrangedSubviews {
            chipsStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        let all = ZYChip("全部科目", on: subjectFilter.isEmpty, pal: pal)
        all.setTitle("全部科目", for: .normal)
        all.tag = 0
        all.addTarget(self, action: #selector(onChip(_:)), for: .touchUpInside)
        chipsStack.addArrangedSubview(all)
        for (i, s) in list.enumerated() {
            let chip = ZYChip(s, on: subjectFilter == s, pal: pal)
            chip.setTitle(s, for: .normal)
            chip.tag = i + 1
            chip.addTarget(self, action: #selector(onChip(_:)), for: .touchUpInside)
            chipsStack.addArrangedSubview(chip)
        }
    }

    private func rebuildEmpty() {
        for v in emptyHost.subviews { v.removeFromSuperview() }
        let state = ZYEmptyState(icon: .check,
                                 title: "这里还是空的",
                                 hint: "答错的题会自动进错题集，可在设置里关闭自动收集",
                                 pal: pal)
        state.translatesAutoresizingMaskIntoConstraints = false
        emptyHost.addSubview(state)
        NSLayoutConstraint.activate([
            state.centerYAnchor.constraint(equalTo: emptyHost.centerYAnchor),
            state.leadingAnchor.constraint(equalTo: emptyHost.leadingAnchor, constant: 16),
            state.trailingAnchor.constraint(equalTo: emptyHost.trailingAnchor, constant: -16)
        ])
    }

    /// 多选底栏：全选 / 批量 AI 同类题 / 重做。
    private func refreshSelectBar() {
        selectBar.isHidden = !selecting
        for v in selectStack.arrangedSubviews {
            selectStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        guard selecting else { return }
        if genBusy {
            let bar = ZYProgressBar(pal: pal)
            selectStack.addArrangedSubview(bar)
            bar.setProgress(Double(genDone), total: Double(genTotal), animated: false)
        }
        let all = ZYSmallButton(selectAllTitle, pal: pal)
        all.addTarget(self, action: #selector(onSelectAll), for: .touchUpInside)
        let count = ZYText.label("已选 " + String(selected.count) + " 题", size: 12, color: ZYTheme.subText(pal))
        let gen = ZYSmallButton(genBusy
                                ? "生成中 " + String(genDone) + "/" + String(genTotal)
                                : "AI 同类题",
                                icon: .sparkle, pal: pal)
        gen.isEnabled = !(selected.isEmpty || genBusy)
        gen.alpha = gen.isEnabled ? 1 : 0.45
        gen.addTarget(self, action: #selector(onBatchGenerate), for: .touchUpInside)
        let redo = ZYSmallButton("重做", icon: .refresh, prominent: true, pal: pal)
        redo.isEnabled = !selected.isEmpty
        redo.alpha = redo.isEnabled ? 1 : 0.45
        redo.addTarget(self, action: #selector(onRedoSelected), for: .touchUpInside)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [all, spacer, count, gen, redo])
        row.axis = .horizontal
        row.spacing = 10
        row.alignment = .center
        selectStack.addArrangedSubview(row)
    }

    private func refreshNav() {
        if hasWrong {
            navigationItem.leftBarButtonItem = UIBarButtonItem(title: selecting ? "取消" : "选择",
                                                                style: .plain, target: self,
                                                                action: #selector(onToggleSelecting))
        } else {
            navigationItem.leftBarButtonItem = nil
        }
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: moreImage().withRenderingMode(.alwaysTemplate),
                                                             style: .plain, target: self, action: #selector(onMenu))
    }

    private func moreImage() -> UIImage {
        let size = CGSize(width: 22, height: 22)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            UIColor.black.setFill()
            for i in 0..<3 {
                UIBezierPath(ovalIn: CGRect(x: 2 + CGFloat(i) * 7, y: 9, width: 4, height: 4)).fill()
            }
        }
    }

    // MARK: - 多选

    /// 进入 / 退出多选；退出时清空已选，避免残留的选中态误导下一次批量操作。
    @objc private func onToggleSelecting() {
        selecting.toggle()
        if !selecting { selected = [] }
        applyTheme()
    }

    @objc private func onSelectAll() {
        selected = selected.count == items.count ? Set<String>() : Set(items.map { $0.id })
        tableView.reloadData()
        refreshSelectBar()
    }

    // MARK: - 筛选

    @objc private func onFilter(_ sender: UISegmentedControl) {
        filter = sender.selectedSegmentIndex
        applyTheme()
    }

    @objc private func onChip(_ sender: UIButton) {
        let list = subjects
        let index = sender.tag
        subjectFilter = (index > 0 && index <= list.count) ? list[index - 1] : ""
        applyTheme()
    }

    // MARK: - 重做

    /// 选中错题组成临时试卷，练习模式重做（交卷照常计入记录）。
    private func startRedo(_ qs: [Question]) {
        guard !qs.isEmpty else { return }
        let paper = Paper(title: "错题重做（" + String(qs.count) + " 题）",
                          subject: subjectFilter,
                          duration: max(5, qs.count * 2),
                          summary: "来自错题集的重做练习",
                          questions: qs)
        selecting = false
        selected = []
        applyTheme()
        let vc = QuizViewController(paper: paper, mode: "practice")
        vc.hidesBottomBarWhenPushed = true
        navigationController?.pushViewController(vc, animated: true)
    }

    @objc private func onRedoSelected() { startRedo(selectedQuestions) }

    private func redoFromMenu() {
        startRedo(selectedQuestions.isEmpty ? items.map { $0.question } : selectedQuestions)
    }

    // MARK: - 错题操作

    @objc private func onMenu() {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        let redo = UIAlertAction(title: redoMenuTitle, style: .default) { [weak self] _ in
            self?.redoFromMenu()
        }
        redo.isEnabled = canRedoFromMenu
        sheet.addAction(redo)
        sheet.addAction(UIAlertAction(title: "清理已掌握", style: .default) { [weak self] _ in
            guard let me = self else { return }
            let n = me.store.clearMastered()
            me.store.toast("已清理 " + String(n) + " 条已掌握")
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel, handler: nil))
        sheet.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(sheet, animated: true, completion: nil)
    }

    // MARK: - 批量 AI 同类题

    @objc private func onBatchGenerate() {
        let qs = selectedQuestions
        guard !genBusy, !qs.isEmpty else { return }
        genBusy = true
        genDone = 0
        genTotal = qs.count
        refreshSelectBar()
        generateStep(qs, 0, [], 0)
    }

    /// 逐题生成后汇总进「AI 同类题」试卷；进度写进 genDone / genTotal 供底栏显示。
    private func generateStep(_ qs: [Question], _ index: Int, _ made: [Question], _ fail: Int) {
        guard index < qs.count else {
            finishGenerate(made, fail)
            return
        }
        AIGen.generate(qs[index], settings: store.settings) { [weak self] result in
            guard let me = self else { return }
            var made = made
            var fail = fail
            switch result {
            case .success(let q): made.append(q)
            case .failure: fail += 1
            }
            me.genDone = index + 1
            me.refreshSelectBar()
            // 下一题排到下一个主队列循环：缺 Key 时回调是同步的，避免逐层压栈。
            DispatchQueue.main.async { me.generateStep(qs, index + 1, made, fail) }
        }
    }

    private func finishGenerate(_ made: [Question], _ fail: Int) {
        genBusy = false
        if !made.isEmpty {
            _ = store.addSimilarQuestions(made, subject: subjectFilter)
            store.toast("已生成 " + String(made.count) + " 道同类题"
                        + (fail > 0 ? "（" + String(fail) + " 道失败）" : "")
                        + "，见试卷「AI 同类题」")
        } else {
            store.toast("同类题生成失败：请检查 设置 → AI 辅导 的 Key 与模型名")
        }
        selecting = false
        selected = []
        applyTheme()
    }
}

extension WrongBookViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        items.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: cellId, for: indexPath)
        let list = items
        if let cell = cell as? WrongCell, indexPath.row < list.count {
            let item = list[indexPath.row]
            cell.configure(item, selecting: selecting, checked: selected.contains(item.id), pal: pal)
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let list = items
        guard indexPath.row < list.count else { return }
        let item = list[indexPath.row]
        if selecting {
            if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
            tableView.reloadData()
            refreshSelectBar()
        } else {
            navigationController?.pushViewController(WrongDetailViewController(item: item), animated: true)
        }
    }

    /// 左滑：标为已掌握 / 从错题集移除。
    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let list = items
        guard indexPath.row < list.count else { return nil }
        let item = list[indexPath.row]
        let toggle = UIContextualAction(style: .normal,
                                         title: item.mastered ? "标为未掌握" : "标为已掌握") { [weak self] _, _, done in
            done(true)
            self?.store.toggleMastered(item)
        }
        let remove = UIContextualAction(style: .destructive, title: "从错题集移除") { [weak self] _, _, done in
            guard let me = self else { done(false); return }
            // 先改数据源再收行：系统按删除动画收掉这一行，随后补一次刷新兜底。
            me.skipTableReload = true
            me.store.removeWrong(item)
            me.skipTableReload = false
            done(true)
            DispatchQueue.main.async { me.tableView.reloadData() }
        }
        return UISwipeActionsConfiguration(actions: [remove, toggle])
    }
}
