//
//  RecordsViewController.swift
//  智阅题库 · 旧版（iOS 12）· 做题记录
//
//  科目筛选 + 统计 + 记录列表；左滑删除一条记录，点进去是只读成绩单。
//

import UIKit

/// 做题记录。
final class RecordsViewController: ZYViewController {
    private enum Row {
        case empty
        case chips
        case summary
        case noSubject
        case record(ExamRecord)
    }

    private var tableView: UITableView!
    private var rows: [Row] = []
    /// 科目筛选；"" = 全部。
    private var subjectFilter = ""

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "做题记录"

        let tv = UITableView(frame: .zero, style: .plain)
        tv.translatesAutoresizingMaskIntoConstraints = false
        tv.separatorStyle = .none
        tv.rowHeight = UITableView.automaticDimension
        tv.estimatedRowHeight = 110
        tv.showsVerticalScrollIndicator = false
        tv.contentInset = UIEdgeInsets(top: 6, left: 0, bottom: 24, right: 0)
        tv.dataSource = self
        tv.delegate = self
        tv.register(RecordsCardCell.self, forCellReuseIdentifier: "card")
        view.addSubview(tv)
        NSLayoutConstraint.activate([
            tv.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tv.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            tv.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            tv.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        tableView = tv
        applyTheme()
    }

    override func applyTheme() {
        guard tableView != nil else { return }
        tableView.backgroundColor = pal.bg
        reload()
    }

    // MARK: - 数据

    private var subjects: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for s in store.records.map({ $0.subject }) where !s.isEmpty && seen.insert(s).inserted {
            out.append(s)
        }
        return out.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var filtered: [ExamRecord] {
        subjectFilter.isEmpty ? store.records : store.records.filter { $0.subject == subjectFilter }
    }

    /// 平均得分率：按当前筛选出的记录算，没记录时为 0。
    private var avg: Double {
        let list = filtered
        guard !list.isEmpty else { return 0 }
        let sum = list.reduce(0.0) { $0 + ($1.fullScore > 0 ? $1.gotScore / $1.fullScore : 0) }
        return sum / Double(list.count)
    }

    private var avgText: String { String(format: "%.0f%%", avg * 100) }

    private func rebuildRows() {
        var out: [Row] = []
        if store.records.isEmpty {
            out.append(.empty)
        } else {
            if !subjects.isEmpty { out.append(.chips) }
            out.append(.summary)
            let list = filtered
            if list.isEmpty { out.append(.noSubject) }
            for r in list { out.append(.record(r)) }
        }
        rows = out
    }

    private func reload() {
        rebuildRows()
        tableView.reloadData()
    }

    // MARK: - 动作

    @objc private func onAllChip() {
        subjectFilter = ""
        reload()
    }

    @objc private func onSubjectChip(_ sender: ZYChip) {
        subjectFilter = sender.currentTitle ?? ""
        reload()
    }

    /// 删除一条作答记录。
    private func delete(_ rec: ExamRecord) {
        store.deleteRecord(rec.id)
        store.toast("已删除该条作答记录")
    }

    // MARK: - 行内容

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
        for s in subjects {
            let chip = ZYChip(s, on: subjectFilter == s, pal: pal)
            chip.addTarget(self, action: #selector(onSubjectChip(_:)), for: .touchUpInside)
            stack.addArrangedSubview(chip)
        }
        return scroll
    }

    private func summaryCard() -> UIView {
        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.zyCardStyle(pal, radius: 14)
        let h = UIStackView(arrangedSubviews: [
            stat(value: String(filtered.count), label: "记录"),
            stat(value: avgText, label: "平均得分率"),
            stat(value: String(store.wrong.count), label: "错题数")
        ])
        h.axis = .horizontal
        h.distribution = .fillEqually
        h.spacing = 0
        pin(h, to: card, insets: UIEdgeInsets(top: 12, left: 16, bottom: 12, right: 16))
        return card
    }

    private func stat(value: String, label: String) -> UIView {
        let v = ZYText.label(value, size: 17, weight: .bold, color: ZYTheme.text(pal), lines: 1)
        v.textAlignment = .center
        v.adjustsFontSizeToFitWidth = true
        v.minimumScaleFactor = 0.7
        let l = ZYText.label(label, size: 11, color: ZYTheme.subText(pal), lines: 1)
        l.textAlignment = .center
        l.adjustsFontSizeToFitWidth = true
        l.minimumScaleFactor = 0.7
        let s = UIStackView(arrangedSubviews: [v, l])
        s.axis = .vertical
        s.spacing = 3
        return s
    }

    private func recordCard(_ rec: ExamRecord, width: CGFloat) -> UIView {
        let ring = ScoreRingView(pal: pal, pct: rec.fullScore > 0 ? rec.gotScore / rec.fullScore : 0)

        let title = ZYText.label(rec.paperTitle, size: 15, weight: .semibold, color: ZYTheme.text(pal), lines: 1)

        var tags: [UIView] = [ZYTag(rec.mode == "exam" ? "考试" : "练习", color: pal.primary)]
        if !rec.subject.isEmpty {
            tags.append(ZYTag(rec.subject, color: ZYTheme.subText(pal)))
        }
        tags.append(ZYText.label(String(format: "%.1f/%.0f 分", rec.gotScore, rec.fullScore),
                                 size: 11, color: ZYTheme.subText(pal), lines: 1))
        tags.append(ZYText.label("对 " + String(rec.correctCount) + " 错 " + String(rec.wrongCount),
                                 size: 11, color: ZYTheme.subText(pal), lines: 1))
        // 环 46 + 箭头 12 + 两处间距 24。
        let flow = ZYTagFlowRow(tags, width: width - 82)

        let time = ZYText.label(Clock.display(rec.endAt) + " · 用时 " + Clock.mmss(rec.usedSec),
                                size: 11, color: ZYTheme.subText(pal))
        let col = UIStackView(arrangedSubviews: [title, flow, time])
        col.axis = .vertical
        col.spacing = 4

        let chev = UIImageView(image: ZYIcon.chevronRight.image(size: 12, color: ZYTheme.subText(pal), weight: 2))
        chev.setContentHuggingPriority(.required, for: .horizontal)
        chev.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [ring, col, chev])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        return row
    }
}

// MARK: - 列表

extension RecordsViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "card", for: indexPath) as! RecordsCardCell
        let width = tableView.bounds.width - 60
        switch rows[indexPath.row] {
        case .empty:
            let empty = ZYEmptyState(icon: .chart,
                                     title: "还没有做题记录",
                                     hint: "做完一套题交卷后，成绩会留在这里（最多保留 60 条）",
                                     pal: pal)
            cell.setContent(empty, pal: pal, styled: true)
        case .chips:
            cell.setContent(chipsRow(), pal: pal, styled: false, inset: 4)
        case .summary:
            cell.setContent(summaryCard(), pal: pal, styled: false, inset: 0)
        case .noSubject:
            let note = ZYText.label("该科目下暂无记录", size: 13, color: ZYTheme.subText(pal))
            cell.setContent(note, pal: pal, styled: false, inset: 4)
        case .record(let rec):
            cell.setContent(recordCard(rec, width: width), pal: pal, styled: true)
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard case .record(let rec) = rows[indexPath.row] else { return }
        navigationController?.pushViewController(ResultViewController(record: rec), animated: true)
    }

    /// 左滑删除这条作答记录。
    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard case .record(let rec) = rows[indexPath.row] else { return nil }
        let del = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
            self?.delete(rec)
            done(true)
        }
        let config = UISwipeActionsConfiguration(actions: [del])
        config.performsFirstActionWithFullSwipe = true
        return config
    }
}

// MARK: - 私有视图

/// 得分环：渐变弧 + 中间百分比。
private final class ScoreRingView: UIView {
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private let grad = CAGradientLayer()
    private let label = UILabel()
    private let pct: CGFloat

    init(pal: Palette, pct: Double) {
        self.pct = CGFloat(min(1, max(0, pct)))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 46),
            heightAnchor.constraint(equalToConstant: 46)
        ])

        track.fillColor = UIColor.clear.cgColor
        track.lineWidth = 5
        track.strokeColor = pal.primary.withAlphaComponent(0.16).cgColor
        layer.addSublayer(track)

        // 弧本身只当渐变的遮罩用：颜色画成不透明，alpha 决定渐变显示多少。
        arc.fillColor = UIColor.clear.cgColor
        arc.lineWidth = 5
        arc.lineCap = .round
        arc.strokeColor = UIColor.white.cgColor
        arc.strokeEnd = self.pct
        grad.colors = [pal.gradStart.cgColor, pal.gradEnd.cgColor]
        grad.startPoint = CGPoint(x: 0, y: 0)
        grad.endPoint = CGPoint(x: 1, y: 1)
        grad.mask = arc
        layer.addSublayer(grad)

        label.text = String(format: "%.0f", self.pct * 100)
        label.font = UIFont.systemFont(ofSize: 13, weight: .bold)
        label.textColor = pal.primary
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max(0, min(bounds.width, bounds.height) / 2 - 2.5)
        let path = UIBezierPath(arcCenter: center, radius: radius,
                                startAngle: -.pi / 2, endAngle: -.pi / 2 + 2 * .pi, clockwise: true)
        track.path = path.cgPath
        arc.path = path.cgPath
        grad.frame = bounds
    }
}

/// 圆角卡片单元：每次配置都重建内容。
private final class RecordsCardCell: UITableViewCell {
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
