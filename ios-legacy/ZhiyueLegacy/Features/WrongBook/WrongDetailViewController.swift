//
//  WrongDetailViewController.swift
//  智阅题库 · 错题详情
//
//  只读 item + 排版；讲解、出同类题、掌握状态都在这里（对应新版 WrongDetailViewModel）。
//

import UIKit

class WrongDetailViewController: ZYViewController {

    private let item: WrongItem
    /// 单题生成同类题进行中。
    private var genBusy = false

    private var scroll: UIScrollView!
    private var stack: UIStackView!
    private let imageView: MarkupImageView
    private var built = false

    init(item: WrongItem) {
        self.item = item
        imageView = MarkupImageView(raw: item.question.question)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    // MARK: - 读取

    private var fontSize: CGFloat { CGFloat(store.settings.fontSize) }

    /// 给人看的参考答案（判断题写「正确 / 错误」，填空题展开多空多备选）。
    private var answerText: String { Grader(store.settings.grading).displayAnswer(item.question) }

    /// 没填模型名时按钮上直接说明，免得点了才报错。
    private var aiTitle: String { store.settings.ai.model.isEmpty ? "AI 讲解（先在设置里配置）" : "AI 讲解" }

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "错题详情"
        let made = makeScrollStack(spacing: 14, inset: UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16))
        scroll = made.scroll
        stack = made.stack
        built = true
        applyTheme()
    }

    override func applyTheme() { rebuild() }

    private func rebuild() {
        guard built else { return }
        let offset = scroll.contentOffset
        for v in stack.arrangedSubviews {
            stack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let text = ZYTheme.text(pal)
        let sub = ZYTheme.subText(pal)

        // 题型 / 错误次数 / 得分
        let tagRow = UIStackView()
        tagRow.axis = .horizontal
        tagRow.spacing = 6
        tagRow.alignment = .center
        tagRow.addArrangedSubview(ZYTag(item.question.type.short, color: pal.primary))
        tagRow.addArrangedSubview(ZYTag("错 " + String(item.wrongCount) + " 次", color: pal.bad))
        tagRow.addArrangedSubview(ZYTag(String(format: "得分 %.1f/%.0f", item.got, item.full), color: pal.warn))
        let tagSpacer = UIView()
        tagSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tagRow.addArrangedSubview(tagSpacer)
        stack.addArrangedSubview(tagRow)

        // 题干 + 图片
        let question = UILabel()
        question.numberOfLines = 0
        question.attributedText = Markup.attributed(item.question.question,
                                                    font: UIFont.systemFont(ofSize: fontSize, weight: .medium),
                                                    color: text, imageHint: false)
        stack.addArrangedSubview(question)
        stack.addArrangedSubview(imageView)

        // 选项
        if !item.question.options.isEmpty {
            let options = UIStackView()
            options.axis = .vertical
            options.spacing = 8
            options.alignment = .fill
            for (i, option) in item.question.options.enumerated() {
                // 选项超过 26 个时夹住下标，避免越界崩溃。
                let letter = String(Grader.letters[min(i, Grader.letters.count - 1)])
                let l = ZYText.label(letter, size: fontSize, weight: .semibold, color: pal.primary)
                l.setContentHuggingPriority(.required, for: .horizontal)
                let t = UILabel()
                t.numberOfLines = 0
                t.attributedText = Markup.attributed(option,
                                                     font: UIFont.systemFont(ofSize: fontSize),
                                                     color: text)
                let row = UIStackView(arrangedSubviews: [l, t])
                row.axis = .horizontal
                row.spacing = 8
                row.alignment = .top
                options.addArrangedSubview(row)
            }
            stack.addArrangedSubview(options)
        }

        // 正确答案 / 我的作答
        let answerCard = ZYCard(pal: pal, radius: 12, inset: 12, spacing: 6)
        answerCard.add(ZYText.label("正确答案", size: 12, color: sub))
        let answer = UILabel()
        answer.numberOfLines = 0
        answer.attributedText = Markup.attributed(answerText,
                                                  font: UIFont.systemFont(ofSize: 15, weight: .semibold),
                                                  color: pal.ok)
        answerCard.add(answer)
        answerCard.add(ZYText.label("你的作答", size: 12, color: sub))
        let mine = UILabel()
        mine.numberOfLines = 0
        mine.attributedText = Markup.attributed(item.userAnswer.isEmpty ? "（未作答）" : item.userAnswer,
                                                font: UIFont.systemFont(ofSize: 15),
                                                color: pal.bad)
        answerCard.add(mine)
        stack.addArrangedSubview(answerCard)

        // 解析
        if !item.question.explanation.isEmpty {
            let card = ZYCard(pal: pal, radius: 12, inset: 12, spacing: 6)
            card.add(ZYText.label("解析", size: 12, color: sub))
            let explanation = UILabel()
            explanation.numberOfLines = 0
            explanation.attributedText = Markup.attributed(item.question.explanation,
                                                           font: UIFont.systemFont(ofSize: 13),
                                                           color: text)
            card.add(explanation)
            stack.addArrangedSubview(card)
        }

        // AI 讲解 / AI 同类题 / 重做本题
        let ai = ZYSmallButton(aiTitle, icon: .sparkle, pal: pal)
        ai.addTarget(self, action: #selector(onAIExplain), for: .touchUpInside)
        let gen = ZYSmallButton(genBusy ? "生成中…" : "AI 同类题", icon: .sparkle, pal: pal)
        gen.isEnabled = !genBusy
        gen.alpha = genBusy ? 0.45 : 1
        gen.addTarget(self, action: #selector(onGenSimilar), for: .touchUpInside)
        let redo = ZYSmallButton("重做本题", icon: .refresh, pal: pal)
        redo.addTarget(self, action: #selector(onRedo), for: .touchUpInside)
        stack.addArrangedSubview(makeButtonRow([ai, gen, redo]))

        // 掌握状态 / 移除
        let toggle = ZYButton(item.mastered ? "标为未掌握" : "标为已掌握", style: .plain, pal: pal, fontSize: 14)
        toggle.addTarget(self, action: #selector(onToggleMastered), for: .touchUpInside)
        let remove = ZYButton("移除", style: .danger, pal: pal, fontSize: 14)
        remove.addTarget(self, action: #selector(onRemove), for: .touchUpInside)
        let actRow = UIStackView(arrangedSubviews: [toggle, remove])
        actRow.axis = .horizontal
        actRow.spacing = 10
        actRow.distribution = .fillEqually
        stack.addArrangedSubview(actRow)

        stack.addArrangedSubview(ZYText.label("来源：" + item.paperTitle, size: 11, color: sub))

        view.layoutIfNeeded()
        scroll.contentOffset = offset
    }

    /// 一排小按钮：窄屏上放不下时可以横向滑动，不压字。
    private func makeButtonRow(_ views: [UIView]) -> UIView {
        let row = UIStackView(arrangedSubviews: views)
        row.axis = .horizontal
        row.spacing = 8
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        let scrollView = UIScrollView()
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(row)
        NSLayoutConstraint.activate([
            scrollView.heightAnchor.constraint(equalToConstant: 32),
            row.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            row.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])
        return scrollView
    }

    // MARK: - 动作

    @objc private func onAIExplain() {
        let ctx = AIContext(question: item.question, userAnswer: item.userAnswer, label: "错题", answerText: answerText)
        present(UINavigationController(rootViewController: AITutorViewController(ctx: ctx)), animated: true, completion: nil)
    }

    /// 单题 AI 同类题：生成后追加进「AI 同类题」试卷。
    @objc private func onGenSimilar() {
        guard !genBusy else { return }
        genBusy = true
        rebuild()
        AIGen.generate(item.question, settings: store.settings) { [weak self] result in
            guard let me = self else { return }
            me.genBusy = false
            switch result {
            case .success(let nq):
                _ = me.store.addSimilarQuestions([nq], subject: me.item.subject)
                me.store.toast("已生成同类题，追加到试卷「AI 同类题」")
            case .failure(let error):
                me.store.toast("生成同类题失败：" + error.localizedDescription)
            }
            me.rebuild()
        }
    }

    /// 单题重做用的临时试卷。
    @objc private func onRedo() {
        let paper = Paper(title: "错题重做",
                          subject: item.subject,
                          duration: 5,
                          summary: "单题重做",
                          questions: [item.question])
        let vc = QuizViewController(paper: paper, mode: "practice")
        vc.hidesBottomBarWhenPushed = true
        navigationController?.pushViewController(vc, animated: true)
    }

    /// 标为已掌握 / 未掌握，并给出提示。
    @objc private func onToggleMastered() {
        store.toggleMastered(item)
        let now = store.wrong.first { $0.id == item.id }
        store.toast((now?.mastered ?? false) ? "已标为掌握" : "已标为未掌握")
        navigationController?.popViewController(animated: true)
    }

    @objc private func onRemove() {
        store.removeWrong(item)
        navigationController?.popViewController(animated: true)
    }
}
