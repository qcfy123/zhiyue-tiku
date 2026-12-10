//
//  AIHubViewController.swift
//  智阅题库 · AI 辅导入口（题库页左上角）
//
//  历史会话列表（哪些题用过 AI 提问 + 自由会话）：点进去继续聊，右上角新建会话。
//  列表、行文案、删除、新建自由会话、找回题目都在这里（对应新版 AIHubViewModel）。
//

import UIKit

private final class SessionCell: UITableViewCell {
    private let card = UIView()
    private let iconWrap = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()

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

        iconWrap.translatesAutoresizingMaskIntoConstraints = false
        iconWrap.layer.cornerRadius = 20
        iconWrap.clipsToBounds = true
        iconView.contentMode = .center
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconWrap.addSubview(iconView)
        NSLayoutConstraint.activate([
            iconWrap.widthAnchor.constraint(equalToConstant: 40),
            iconWrap.heightAnchor.constraint(equalToConstant: 40),
            iconView.centerXAnchor.constraint(equalTo: iconWrap.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconWrap.centerYAnchor)
        ])

        titleLabel.font = UIFont.systemFont(ofSize: 15, weight: .medium)
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        metaLabel.font = UIFont.systemFont(ofSize: 11)
        metaLabel.numberOfLines = 1

        let col = UIStackView(arrangedSubviews: [titleLabel, metaLabel])
        col.axis = .vertical
        col.spacing = 3
        col.alignment = .fill

        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [iconWrap, col, spacer])
        row.axis = .horizontal
        row.spacing = 12
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func configure(_ s: ChatSession, title: String, meta: String, pal: Palette) {
        card.zyCardStyle(pal, radius: 14)
        iconWrap.backgroundColor = pal.primary.withAlphaComponent(0.14)
        iconView.image = (s.kind == "free" ? ZYIcon.sparkle : ZYIcon.book).image(size: 17, color: pal.primary, weight: 2)
        titleLabel.text = title
        titleLabel.textColor = ZYTheme.text(pal)
        metaLabel.text = meta
        metaLabel.textColor = ZYTheme.subText(pal)
    }
}

class AIHubViewController: ZYViewController {

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyHost = UIView()
    private var built = false
    /// 左滑删除时系统自己收走那一行：删除动画期间不能刷列表（行数对不上会崩）。
    private var skipTableReload = false

    private let cellId = "SessionCell"

    // MARK: - 读取

    /// 全部 AI 会话（题目讲解 + 自由会话），按最近更新排序。
    private var sessions: [ChatSession] { store.sessions }

    /// 行标题：会话自带标题优先，老数据没标题时按类型兜底。
    private func rowTitle(_ s: ChatSession) -> String {
        let t = s.title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return t }
        return s.kind == "free" ? "自由会话" : "题目讲解"
    }

    /// 行副标题：聊过几轮 + 最近更新时间。
    private func rowMeta(_ s: ChatSession) -> String {
        String(s.turns.filter { $0.role == "assistant" }.count) + " 轮 · "
            + String(Clock.display(s.updatedAt).prefix(16))
    }

    /// 题目会话的讲解上下文；自由会话或题目已删掉时返回 nil（按原 key 继续聊）。
    private func context(for s: ChatSession) -> AIContext? {
        guard let q = resolve(s) else { return nil }
        return AIContext(question: q, userAnswer: "", label: "题目讲解", answerText: "")
    }

    /// 找回会话对应的题目：优先用存下来的快照，老数据按 key 里的题号去题库 / 错题集找。
    private func resolve(_ s: ChatSession) -> Question? {
        if s.kind == "free" { return nil }
        if let q = s.question { return q }
        let qid = String(s.id.prefix(while: { $0 != "·" }))
        guard !qid.isEmpty else { return nil }
        for p in store.papers {
            if let q = p.questions.first(where: { $0.id == qid }) { return q }
        }
        if let w = store.wrong.first(where: { $0.question.id == qid }) { return w.question }
        return nil
    }

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "AI 辅导"
        build()
        built = true
        applyTheme()
    }

    private func build() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(SessionCell.self, forCellReuseIdentifier: cellId)
        tableView.separatorStyle = .none
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 72
        tableView.translatesAutoresizingMaskIntoConstraints = false
        emptyHost.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        view.addSubview(emptyHost)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            emptyHost.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            emptyHost.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyHost.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyHost.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }

    override func applyTheme() {
        guard built else { return }
        view.backgroundColor = pal.bg
        tableView.backgroundColor = pal.bg
        emptyHost.backgroundColor = pal.bg
        let empty = sessions.isEmpty
        tableView.isHidden = empty
        emptyHost.isHidden = !empty
        if empty { rebuildEmpty() }
        if !skipTableReload { tableView.reloadData() }
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: ZYIcon.pencil.image(size: 22, color: pal.primary, weight: 2).withRenderingMode(.alwaysTemplate),
            style: .plain, target: self, action: #selector(onNewFree))
    }

    private func rebuildEmpty() {
        for v in emptyHost.subviews { v.removeFromSuperview() }
        let state = ZYEmptyState(icon: .sparkle,
                                 title: "还没有 AI 会话",
                                 hint: "在题目里点「AI 讲解」发起提问，或点右上角新建自由会话。\n对话自动保存，随时回来接着聊。",
                                 pal: pal)
        let button = ZYButton("新建会话", style: .plain, pal: pal, fontSize: 15)
        button.addTarget(self, action: #selector(onNewFree), for: .touchUpInside)
        let col = UIStackView(arrangedSubviews: [state, button])
        col.axis = .vertical
        col.spacing = 12
        col.alignment = .center
        col.translatesAutoresizingMaskIntoConstraints = false
        emptyHost.addSubview(col)
        NSLayoutConstraint.activate([
            col.centerYAnchor.constraint(equalTo: emptyHost.centerYAnchor),
            col.leadingAnchor.constraint(equalTo: emptyHost.leadingAnchor, constant: 16),
            col.trailingAnchor.constraint(equalTo: emptyHost.trailingAnchor, constant: -16)
        ])
    }

    // MARK: - 动作

    @objc private func onNewFree() {
        navigationController?.pushViewController(AITutorViewController(sessionKey: store.newFreeChatId()), animated: true)
    }

    private func open(_ s: ChatSession) {
        if let ctx = context(for: s) {
            navigationController?.pushViewController(AITutorViewController(ctx: ctx), animated: true)
        } else {
            // 自由会话，或题目已删掉的老会话：按原 key 继续聊。
            navigationController?.pushViewController(AITutorViewController(sessionKey: s.id), animated: true)
        }
    }
}

extension AIHubViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sessions.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: cellId, for: indexPath)
        let list = sessions
        if let cell = cell as? SessionCell, indexPath.row < list.count {
            let s = list[indexPath.row]
            cell.configure(s, title: rowTitle(s), meta: rowMeta(s), pal: pal)
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let list = sessions
        guard indexPath.row < list.count else { return }
        open(list[indexPath.row])
    }

    /// 左滑删除会话。
    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let list = sessions
        guard indexPath.row < list.count else { return nil }
        let s = list[indexPath.row]
        let del = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
            guard let me = self else { done(false); return }
            // 先改数据源再收行：系统按删除动画收掉这一行，随后补一次刷新兜底。
            me.skipTableReload = true
            me.store.clearChat(s.id)
            me.skipTableReload = false
            done(true)
            DispatchQueue.main.async { me.tableView.reloadData() }
        }
        return UISwipeActionsConfiguration(actions: [del])
    }
}
