//
//  AITutorViewController.swift
//  智阅题库 · AI 讲解 / 自由会话
//
//  气泡、输入条与自动滚动；会话状态与全部动作（回填历史、流式提问、清空、写回 AppStore）
//  都在本类里，逻辑照新版 AITutorViewModel 移植。
//

import UIKit

/// 一条气泡：一条消息一格；流式回复时原地追加文本（打字机效果）。
private struct TutorBubble {
    let id = UUID()
    var mine: Bool
    var text: String
    var failed = false
}

/// 气泡视图：我的靠右染主题色，失败的染警示色，其余走卡片底色。
private final class TutorBubbleView: UIView {
    private let bubble = UIView()
    private let label = UILabel()

    init(mine: Bool) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        label.numberOfLines = 0
        label.font = UIFont.systemFont(ofSize: 15)
        label.translatesAutoresizingMaskIntoConstraints = false
        bubble.translatesAutoresizingMaskIntoConstraints = false
        bubble.layer.cornerRadius = 14
        bubble.clipsToBounds = true
        bubble.addSubview(label)
        addSubview(bubble)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 9),
            label.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -9),
            label.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -12),
            bubble.topAnchor.constraint(equalTo: topAnchor),
            bubble.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        if mine {
            NSLayoutConstraint.activate([
                bubble.trailingAnchor.constraint(equalTo: trailingAnchor),
                bubble.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 44)
            ])
        } else {
            NSLayoutConstraint.activate([
                bubble.leadingAnchor.constraint(equalTo: leadingAnchor),
                bubble.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -44)
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    func apply(_ b: TutorBubble, pal: Palette) {
        label.text = b.text.isEmpty ? " " : b.text
        bubble.layer.borderWidth = 0
        if b.failed {
            label.textColor = pal.bad
            bubble.backgroundColor = pal.bad.withAlphaComponent(0.16)
        } else if b.mine {
            label.textColor = .white
            bubble.backgroundColor = pal.primary
        } else {
            label.textColor = ZYTheme.text(pal)
            bubble.backgroundColor = pal.surface
            bubble.layer.borderWidth = 1
            bubble.layer.borderColor = pal.line.cgColor
        }
    }
}

class AITutorViewController: ZYViewController {

    // MARK: - 状态

    private var bubbles: [TutorBubble] = []
    private var busy = false
    /// 只存 user / assistant，供写回 AppStore（与网页版一样不落 system）。
    private var transcript: [AIChatMessage] = []
    /// 已聊过几轮（按 assistant 条数算）。
    private var rounds = 0

    /// 题目讲解上下文；自由会话为 nil。
    private let ctx: AIContext?
    /// 自由会话 id（AppStore.newFreeChatId() 或历史会话续聊）。
    private let freeId: String?

    private let cfg: AICfg
    private let modelName: String
    /// 发给模型的完整上下文：system + 已聊过的每一轮。
    private var history: [AIChatMessage] = []
    private var started = false

    // MARK: - 界面

    private let rootStack = UIStackView()
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let bubbleStack = UIStackView()
    private let inputBar = UIView()
    private let inputLine = UIView()
    private let textView = UITextView()
    private let placeholder = UILabel()
    private let sendButton = UIButton(type: .custom)
    private let spinner = UIActivityIndicatorView(style: .gray)
    private var bubbleViews: [TutorBubbleView] = []
    private var headerCard: UIView?
    private var headerLabel: UILabel?
    private var headerQuestion: UILabel?
    private var hintLabel: UILabel?
    private var busyRow: UIStackView?
    private var busyLabel: UILabel?
    private var bottomConstraint: NSLayoutConstraint?
    private var built = false

    // MARK: - 初始化

    init(ctx: AIContext) {
        let s = AppStore.shared.settings
        self.ctx = ctx
        self.freeId = nil
        cfg = s.ai
        modelName = s.ai.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let head = s.ai.system.trimmingCharacters(in: .whitespacesAndNewlines)
        var sys = head.isEmpty ? AICfg.defaultSystem : head
        sys += "\n\n当前题目：\n" + AITutorViewController.block(ctx)
        history = [AIChatMessage("system", sys)]
        super.init(nibName: nil, bundle: nil)
    }

    init(sessionKey: String) {
        let s = AppStore.shared.settings
        self.ctx = nil
        self.freeId = sessionKey
        cfg = s.ai
        modelName = s.ai.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let head = s.ai.system.trimmingCharacters(in: .whitespacesAndNewlines)
        history = [AIChatMessage("system", head.isEmpty ? AICfg.defaultSystem : head)]
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    /// 自由会话（无题目上下文）：不自动发第一问。
    private var isFree: Bool { ctx == nil }

    /// 会话 key：题目会话 = 题号 + 题干前 40 字；自由会话 = free|UUID。
    private var chatKey: String {
        if let ctx = ctx { return AppStore.aiChatKey(ctx.question) }
        return freeId ?? ""
    }

    /// 导航标题：续聊时带上「上次聊过几轮」。
    private var titleText: String {
        let base = isFree ? "AI 会话" : "AI 讲解"
        return rounds > 0 ? base + "（上次聊过 " + String(rounds) + " 轮）" : base
    }

    /// API Key 存在钥匙串里：用的时候再读，初始化阶段不碰钥匙串。
    private var key: String { SecretStore.aiKey }

    /// 与网页版 aiQuestionBlock 对齐：题型 / 题干 / 选项 / 参考答案 / 解析 / 我的作答。
    static func block(_ c: AIContext) -> String {
        var out: [String] = []
        out.append("【题型】" + c.question.type.short)
        out.append("【题干】" + Markup.plain(c.question.question))
        if !c.question.options.isEmpty {
            let opts = c.question.options.enumerated().map { pair -> String in
                let letter = Grader.letters[min(pair.offset, Grader.letters.count - 1)]
                return String(letter) + ". " + Markup.plain(pair.element)
            }
            out.append("【选项】" + opts.joined(separator: " / "))
        }
        let answer = Markup.plain(c.answerText.isEmpty ? c.question.answer : c.answerText)
        out.append("【参考答案】" + answer)
        if !c.question.explanation.isEmpty {
            out.append("【解析】" + Markup.plain(c.question.explanation))
        }
        out.append("【我的作答】" + (c.userAnswer.isEmpty ? "（未作答）" : Markup.plain(c.userAnswer)))
        return out.joined(separator: "\n")
    }

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        build()
        built = true
        hydrate()
        start()
        applyTheme()
    }

    /// 上次聊过的内容回填：只补一次，且不触发自动讲解。
    private func hydrate() {
        guard !started else { return }
        let saved = store.chatTurns(chatKey)
        guard !saved.isEmpty else { return }
        for m in saved where m.role == "user" || m.role == "assistant" {
            appendBubble(TutorBubble(mine: m.role == "user", text: m.content))
            history.append(m)
            transcript.append(m)
        }
        rounds = transcript.filter { $0.role == "assistant" }.count
        started = true
        refreshHint()
    }

    /// 首次进入：缺 Key / 缺模型名先给出提示，题目会话再自动发第一问。
    private func start() {
        guard !started else { return }
        started = true
        if key.isEmpty {
            appendBubble(TutorBubble(mine: false, text: "还没有配置 API Key。打开「设置 → AI 辅导」，填好接口格式、模型名和 Key 之后回来点一次「AI 讲解」。", failed: true))
            return
        }
        if modelName.isEmpty {
            appendBubble(TutorBubble(mine: false, text: "还没有填模型名。打开「设置 → AI 辅导」填一个，例如 gpt-4o-mini / deepseek-chat / qwen-plus。", failed: true))
            return
        }
        if isFree {
            appendBubble(TutorBubble(mine: false, text: "自由会话已就绪，直接在下方输入你的问题。"))
            return
        }
        send("请讲解这道题：先点明考点，再逐步推理，最后指出我这次作答错在哪里、以后怎么避免。")
    }

    // MARK: - 动作

    /// 发一句提问：先落用户气泡，再流式接收回复，回复写回 transcript。
    private func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !busy else { return }
        textView.text = ""
        textViewDidChange(textView)
        appendBubble(TutorBubble(mine: true, text: t))
        history.append(AIChatMessage("user", t))
        transcript.append(AIChatMessage("user", t))
        // 提问先存一次：回复还没回来就退出，会话里也留得住这句。
        persist()
        let slot = bubbles.count
        appendBubble(TutorBubble(mine: false, text: ""))
        busy = true
        refreshBusy()
        let client = AIClient(cfg: cfg, key: key)
        let msgs = history
        var acc = ""
        client.chat(msgs, onDelta: { [weak self] d in
            acc += d
            guard let me = self, slot < me.bubbles.count else { return }
            me.bubbles[slot].text = acc
            me.refreshBubble(slot)
        }, completion: { [weak self] result in
            guard let me = self else { return }
            // 聊到一半被清空过：气泡没了就不再往里写，但忙碌态必须照常收掉。
            if slot < me.bubbles.count {
                switch result {
                case .success:
                    let final = acc.trimmingCharacters(in: .whitespacesAndNewlines)
                    if final.isEmpty {
                        me.bubbles[slot].text = "模型这次没有返回内容，可以再问一次。"
                        me.bubbles[slot].failed = true
                    } else {
                        me.history.append(AIChatMessage("assistant", final))
                        me.transcript.append(AIChatMessage("assistant", final))
                        me.rounds = me.transcript.filter { $0.role == "assistant" }.count
                        me.persist()
                    }
                case .failure(let error):
                    me.bubbles[slot].text = "⚠️ " + error.localizedDescription
                    me.bubbles[slot].failed = true
                }
                me.refreshBubble(slot)
            }
            me.busy = false
            me.refreshBusy()
            me.refreshChrome()
        })
    }

    /// 清空本对话：气泡与 transcript 一起清，system 保留，AppStore 里的会话也删掉。
    private func clearChat() {
        bubbles.removeAll()
        transcript.removeAll()
        rounds = 0
        started = false
        if let sys = history.first, sys.role == "system" {
            history = [sys]
        } else {
            history = []
        }
        store.clearChat(chatKey)
        for v in bubbleViews {
            bubbleStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        bubbleViews.removeAll()
        refreshHint()
        refreshChrome()
    }

    /// 写回 AppStore：题目会话带题目快照，自由会话用第一句提问当标题。
    private func persist() {
        guard !transcript.isEmpty else { return }
        if let ctx = ctx {
            store.saveChat(chatKey, transcript, kind: "question",
                           title: String(Markup.plain(ctx.question.question).prefix(30)),
                           question: ctx.question)
        } else {
            let firstUser = transcript.first { $0.role == "user" }?.content ?? ""
            store.saveChat(chatKey, transcript, kind: "free",
                           title: String(firstUser.prefix(20)))
        }
    }

    // MARK: - 界面搭建

    private func build() {
        rootStack.axis = .vertical
        rootStack.alignment = .fill
        rootStack.spacing = 0
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootStack)
        let bottom = rootStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottom
        ])
        bottomConstraint = bottom

        // 对话区
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        scroll.showsVerticalScrollIndicator = false
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -14),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -28)
        ])
        rootStack.addArrangedSubview(scroll)

        // 顶部题目上下文
        if let ctx = ctx {
            let card = UIView()
            card.translatesAutoresizingMaskIntoConstraints = false
            card.zyCardStyle(pal, radius: 10)
            let l = ZYText.label(ctx.label + " · " + ctx.question.type.short, size: 11, color: ZYTheme.subText(pal))
            let q = UILabel()
            q.numberOfLines = 3
            q.attributedText = Markup.attributed(ctx.question.question,
                                                 font: UIFont.systemFont(ofSize: 13),
                                                 color: ZYTheme.text(pal))
            let inner = UIStackView(arrangedSubviews: [l, q])
            inner.axis = .vertical
            inner.spacing = 4
            inner.alignment = .fill
            inner.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(inner)
            NSLayoutConstraint.activate([
                inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
                inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
                inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
                inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10)
            ])
            stack.addArrangedSubview(card)
            headerCard = card
            headerLabel = l
            headerQuestion = q
        }

        let hint = ZYText.label("接着上次的对话继续问，历史已恢复。", size: 11, color: ZYTheme.subText(pal))
        hint.isHidden = true
        stack.addArrangedSubview(hint)
        hintLabel = hint

        bubbleStack.axis = .vertical
        bubbleStack.spacing = 12
        bubbleStack.alignment = .fill
        stack.addArrangedSubview(bubbleStack)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        let busyText = ZYText.label("思考中…", size: 12, color: ZYTheme.subText(pal))
        let row = UIStackView(arrangedSubviews: [spinner, busyText])
        row.axis = .horizontal
        row.spacing = 8
        row.alignment = .center
        row.isHidden = true
        stack.addArrangedSubview(row)
        busyRow = row
        busyLabel = busyText

        // 输入条
        inputBar.translatesAutoresizingMaskIntoConstraints = false
        inputBar.backgroundColor = pal.surface
        inputLine.translatesAutoresizingMaskIntoConstraints = false
        inputLine.backgroundColor = pal.line
        inputBar.addSubview(inputLine)
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.font = UIFont.systemFont(ofSize: 15)
        textView.backgroundColor = pal.surface2
        textView.layer.cornerRadius = 12
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        textView.delegate = self
        inputBar.addSubview(textView)
        placeholder.text = "继续追问…"
        placeholder.font = UIFont.systemFont(ofSize: 15)
        placeholder.textColor = ZYTheme.subText(pal)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        inputBar.addSubview(placeholder)
        sendButton.translatesAutoresizingMaskIntoConstraints = false
        sendButton.layer.cornerRadius = 18
        sendButton.clipsToBounds = true
        sendButton.backgroundColor = pal.primary
        sendButton.addTarget(self, action: #selector(onSend), for: .touchUpInside)
        inputBar.addSubview(sendButton)
        NSLayoutConstraint.activate([
            inputLine.topAnchor.constraint(equalTo: inputBar.topAnchor),
            inputLine.leadingAnchor.constraint(equalTo: inputBar.leadingAnchor),
            inputLine.trailingAnchor.constraint(equalTo: inputBar.trailingAnchor),
            inputLine.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
            textView.topAnchor.constraint(equalTo: inputBar.topAnchor, constant: 10),
            textView.bottomAnchor.constraint(equalTo: inputBar.bottomAnchor, constant: -10),
            textView.leadingAnchor.constraint(equalTo: inputBar.leadingAnchor, constant: 12),
            textView.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -8),
            textView.heightAnchor.constraint(equalToConstant: 38),
            placeholder.leadingAnchor.constraint(equalTo: textView.leadingAnchor, constant: 13),
            placeholder.topAnchor.constraint(equalTo: textView.topAnchor, constant: 8),
            sendButton.trailingAnchor.constraint(equalTo: inputBar.trailingAnchor, constant: -12),
            sendButton.centerYAnchor.constraint(equalTo: inputBar.centerYAnchor),
            sendButton.widthAnchor.constraint(equalToConstant: 36),
            sendButton.heightAnchor.constraint(equalToConstant: 36)
        ])
        rootStack.addArrangedSubview(inputBar)

        let press = UILongPressGestureRecognizer(target: self, action: #selector(onLongPress(_:)))
        scroll.addGestureRecognizer(press)

        NotificationCenter.default.addObserver(self, selector: #selector(onKeyboard(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification,
                                               object: nil)
    }

    override func applyTheme() {
        guard built else { return }
        view.backgroundColor = pal.bg
        scroll.backgroundColor = pal.bg
        if let card = headerCard { card.zyCardStyle(pal, radius: 10) }
        headerLabel?.textColor = ZYTheme.subText(pal)
        if let q = headerQuestion, let ctx = ctx {
            q.attributedText = Markup.attributed(ctx.question.question,
                                                 font: UIFont.systemFont(ofSize: 13),
                                                 color: ZYTheme.text(pal))
        }
        hintLabel?.textColor = ZYTheme.subText(pal)
        busyLabel?.textColor = ZYTheme.subText(pal)
        for (i, v) in bubbleViews.enumerated() where i < bubbles.count {
            v.apply(bubbles[i], pal: pal)
        }
        inputBar.backgroundColor = pal.surface
        inputLine.backgroundColor = pal.line
        textView.backgroundColor = pal.surface2
        textView.textColor = ZYTheme.text(pal)
        placeholder.textColor = ZYTheme.subText(pal)
        sendButton.backgroundColor = pal.primary
        sendButton.setImage(arrowUpImage(size: 18, color: .white), for: .normal)
        refreshChrome()
        refreshSendButton()
    }

    // MARK: - 刷新

    private func appendBubble(_ b: TutorBubble) {
        bubbles.append(b)
        let v = TutorBubbleView(mine: b.mine)
        v.apply(b, pal: pal)
        bubbleStack.addArrangedSubview(v)
        bubbleViews.append(v)
        refreshChrome()
        scrollToBottom()
    }

    private func refreshBubble(_ slot: Int) {
        guard slot < bubbleViews.count, slot < bubbles.count else { return }
        bubbleViews[slot].apply(bubbles[slot], pal: pal)
        scrollToBottom()
    }

    private func refreshHint() {
        hintLabel?.isHidden = rounds == 0
    }

    private func refreshBusy() {
        busyRow?.isHidden = !busy
        if busy { spinner.startAnimating() } else { spinner.stopAnimating() }
        refreshSendButton()
    }

    private func refreshSendButton() {
        let empty = textView.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        sendButton.isEnabled = !(busy || empty)
        sendButton.alpha = sendButton.isEnabled ? 1 : 0.45
    }

    private func refreshChrome() {
        navigationItem.title = titleText
        let trash = UIBarButtonItem(image: ZYIcon.trash.image(size: 22, color: pal.primary, weight: 2)
                                        .withRenderingMode(.alwaysTemplate),
                                    style: .plain, target: self, action: #selector(onClearTap))
        trash.isEnabled = !bubbles.isEmpty
        navigationItem.rightBarButtonItem = trash
        // 题目里弹出来的讲解页是模态的：左上角给关闭键；会话中心推入的走系统返回键。
        if presentingViewController != nil, navigationController?.viewControllers.first === self {
            navigationItem.leftBarButtonItem = UIBarButtonItem(image: ZYIcon.cross.image(size: 22, color: pal.primary, weight: 2)
                                                                .withRenderingMode(.alwaysTemplate),
                                                                style: .plain, target: self, action: #selector(onClose))
        }
    }

    private func scrollToBottom() {
        scroll.layoutIfNeeded()
        let y = scroll.contentSize.height - scroll.bounds.height + scroll.contentInset.bottom
        if y > 0 { scroll.setContentOffset(CGPoint(x: 0, y: y), animated: false) }
    }

    private func arrowUpImage(size: CGFloat, color: UIColor) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        return renderer.image { _ in
            let path = UIBezierPath()
            path.lineWidth = 2.4
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            color.setStroke()
            path.move(to: CGPoint(x: size * 0.5, y: size * 0.8))
            path.addLine(to: CGPoint(x: size * 0.5, y: size * 0.22))
            path.move(to: CGPoint(x: size * 0.26, y: size * 0.46))
            path.addLine(to: CGPoint(x: size * 0.5, y: size * 0.22))
            path.addLine(to: CGPoint(x: size * 0.74, y: size * 0.46))
            path.stroke()
        }
    }

    // MARK: - 交互

    @objc private func onSend() { send(textView.text) }

    @objc private func onClose() { dismiss(animated: true, completion: nil) }

    @objc private func onClearTap() {
        let clear = UIAlertAction(title: "清空", style: .destructive) { [weak self] _ in self?.clearChat() }
        let cancel = UIAlertAction(title: "取消", style: .cancel, handler: nil)
        alert("清空本对话？", "只清除本会话的 AI 聊天记录，题目和作答不受影响。", actions: [clear, cancel])
    }

    /// 长按气泡复制全文。
    @objc private func onLongPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        let p = g.location(in: bubbleStack)
        for (i, v) in bubbleViews.enumerated() where v.frame.contains(p) {
            guard i < bubbles.count else { return }
            UIPasteboard.general.string = bubbles[i].text
            return
        }
    }

    @objc private func onKeyboard(_ n: Notification) {
        guard let value = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue,
              let dur = n.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double else { return }
        let frame = view.convert(value.cgRectValue, from: nil)
        let overlap = max(0, view.bounds.maxY - frame.minY)
        bottomConstraint?.constant = -max(0, overlap - view.safeAreaInsets.bottom)
        UIView.animate(withDuration: dur) { self.view.layoutIfNeeded() }
    }
}

extension AITutorViewController: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        placeholder.isHidden = !textView.text.isEmpty
        refreshSendButton()
    }
}
