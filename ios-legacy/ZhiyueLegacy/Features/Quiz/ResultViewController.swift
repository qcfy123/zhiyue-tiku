//
//  ResultViewController.swift
//  智阅题库 · 旧版（iOS 12）· 成绩单
//
//  得分卡 + 统计卡 + 逐题明细（每题可发起 AI 讲解、AI 出同类题）+ 再练一次 / 返回。
//  记录只读不写：反查题目、讲解上下文与出题动作都照新版 ResultViewModel 移植。
//

import UIKit

final class ResultViewController: ZYViewController {

    private let record: ExamRecord
    /// 回到题库（pop 到根）。
    var onDone: (() -> Void)?
    /// 重新开做。
    var onRetry: (() -> Void)?

    /// 正在生成同类题的题目 id；空串 = 空闲（同一时间只跑一个）。
    private var genBusyId = ""

    private var scroll: UIScrollView!
    private var stack: UIStackView!
    private var built = false
    /// store 每次写盘 / toast 收起都会发通知：主题没变就不重画。
    private var themeKey = ""

    init(record: ExamRecord) {
        self.record = record
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    // MARK: - 读取

    /// 得分率：满分为 0 时按 0 算，避免除零。
    private var pct: Double { record.fullScore > 0 ? record.gotScore / record.fullScore : 0 }

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "成绩单"
        let made = makeScrollStack(spacing: 14, inset: UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16))
        scroll = made.scroll
        stack = made.stack
        built = true
        themeKey = currentThemeKey
        rebuild()
    }

    override func applyTheme() {
        guard built else { return }
        let key = currentThemeKey
        guard key != themeKey else { return }
        themeKey = key
        rebuild()
    }

    private var currentThemeKey: String {
        pal.id + "|" + String(store.settings.fontSize)
    }

    private func rebuild() {
        guard built else { return }
        let offset = scroll.contentOffset
        for v in stack.arrangedSubviews {
            stack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        stack.addArrangedSubview(scoreCard())
        stack.addArrangedSubview(statCard())
        stack.addArrangedSubview(detailCard())
        if onRetry != nil || onDone != nil {
            stack.addArrangedSubview(actionsView())
        }
        scroll.layoutIfNeeded()
        scroll.setContentOffset(offset, animated: false)
    }

    // MARK: - 得分卡 / 统计卡

    private func scoreCard() -> UIView {
        let hero = ResultHeroView(start: pal.gradStart, end: pal.gradEnd)
        let box = UIStackView()
        box.axis = .vertical
        box.spacing = 8
        box.alignment = .fill
        box.translatesAutoresizingMaskIntoConstraints = false
        hero.addSubview(box)
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: hero.topAnchor, constant: 18),
            box.leadingAnchor.constraint(equalTo: hero.leadingAnchor, constant: 16),
            box.trailingAnchor.constraint(equalTo: hero.trailingAnchor, constant: -16),
            box.bottomAnchor.constraint(equalTo: hero.bottomAnchor, constant: -18)
        ])

        let title = ZYText.label(record.paperTitle, size: 15,
                                 color: UIColor.white.withAlphaComponent(0.9))
        title.textAlignment = .center
        box.addArrangedSubview(title)

        let score = ZYText.label(String(format: "%.1f", record.gotScore) + " / "
                                    + String(format: "%.0f", record.fullScore),
                                 size: 40, weight: .bold, color: .white)
        score.textAlignment = .center
        box.addArrangedSubview(score)

        let rate = ZYText.label(String(format: "得分率 %.0f%%", pct * 100), size: 13,
                                color: UIColor.white.withAlphaComponent(0.85))
        rate.textAlignment = .center
        box.addArrangedSubview(rate)

        if record.pending > 0 {
            let pill = ZYText.label(String(record.pending) + " 题待人工批阅", size: 12, color: .white)
            pill.textAlignment = .center
            pill.backgroundColor = UIColor.white.withAlphaComponent(0.22)
            pill.layer.cornerRadius = 13
            pill.clipsToBounds = true
            let wrap = UIView()
            wrap.translatesAutoresizingMaskIntoConstraints = false
            wrap.addSubview(pill)
            NSLayoutConstraint.activate([
                pill.centerXAnchor.constraint(equalTo: wrap.centerXAnchor),
                pill.topAnchor.constraint(equalTo: wrap.topAnchor),
                pill.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
                pill.heightAnchor.constraint(equalToConstant: 26),
                pill.widthAnchor.constraint(greaterThanOrEqualToConstant: 120)
            ])
            box.addArrangedSubview(wrap)
        }
        return hero
    }

    private func statCard() -> UIView {
        let card = ZYCard(pal: pal, radius: 14, inset: 12, spacing: 0)
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 0
        row.distribution = .fillEqually
        row.addArrangedSubview(stat(String(record.correctCount), "正确"))
        row.addArrangedSubview(stat(String(record.wrongCount), "错误"))
        row.addArrangedSubview(stat(String(record.pending), "待批"))
        row.addArrangedSubview(stat(Clock.mmss(record.usedSec), "用时"))
        row.addArrangedSubview(stat(record.mode == "exam" ? "考试" : "练习", "模式"))
        card.add(row)
        return card
    }

    private func stat(_ value: String, _ label: String) -> UIView {
        let box = UIStackView()
        box.axis = .vertical
        box.spacing = 4
        box.alignment = .fill
        let v = ZYText.label(value, size: 17, weight: .semibold, color: ZYTheme.text(pal))
        v.textAlignment = .center
        let l = ZYText.label(label, size: 12, color: ZYTheme.subText(pal))
        l.textAlignment = .center
        box.addArrangedSubview(v)
        box.addArrangedSubview(l)
        return box
    }

    // MARK: - 逐题明细

    private func detailCard() -> UIView {
        let card = ZYCard(pal: pal, radius: 14, inset: 16, spacing: 10)
        card.add(ZYText.label("逐题明细", size: 17, weight: .semibold, color: ZYTheme.text(pal)))
        for (i, item) in record.items.enumerated() {
            card.add(itemRow(i, item))
        }
        return card
    }

    private func itemRow(_ i: Int, _ it: RecordItem) -> UIView {
        let text = ZYTheme.text(pal)
        let sub = ZYTheme.subText(pal)

        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 10
        row.alignment = .top

        let num = ZYText.label(String(i + 1), size: 12, weight: .bold, color: text)
        num.textAlignment = .center
        num.backgroundColor = pal.fill
        num.layer.cornerRadius = 11
        num.clipsToBounds = true
        num.widthAnchor.constraint(equalToConstant: 22).isActive = true
        num.heightAnchor.constraint(equalToConstant: 22).isActive = true
        row.addArrangedSubview(num)

        let mid = UIStackView()
        mid.axis = .vertical
        mid.spacing = 3
        mid.alignment = .fill
        let question = UILabel()
        question.numberOfLines = 2
        question.attributedText = Markup.attributed(it.question, font: UIFont.systemFont(ofSize: 15),
                                                    color: text)
        mid.addArrangedSubview(question)
        let meta = UIStackView()
        meta.axis = .horizontal
        meta.spacing = 6
        meta.alignment = .center
        meta.addArrangedSubview(ZYText.label(it.type.short, size: 11, color: sub))
        meta.addArrangedSubview(ZYText.label(String(format: "%.1f/%.0f", it.got, it.full), size: 11,
                                            color: sub))
        if !it.note.isEmpty {
            let note = ZYText.label(it.note, size: 11, color: sub)
            note.numberOfLines = 1
            note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            meta.addArrangedSubview(note)
        }
        mid.addArrangedSubview(meta)
        row.addArrangedSubview(mid)

        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(spacer)

        let iconName: ZYIcon = it.correct == true ? .check : (it.correct == false ? .cross : .exclamation)
        let iconColor: UIColor = it.correct == true ? pal.ok : (it.correct == false ? pal.bad : pal.warn)
        let icon = UIImageView(image: iconName.image(size: 16, color: iconColor, weight: 2))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.setContentHuggingPriority(.required, for: .horizontal)
        row.addArrangedSubview(icon)

        let busy = genBusyId == it.id
        let ask = ZYIconButton(.sparkle, pal: pal, size: 30)
        ask.tag = i
        ask.addTarget(self, action: #selector(onAskAI(_:)), for: .touchUpInside)
        row.addArrangedSubview(ask)
        let gen = ZYIconButton(.plus, pal: pal, size: 30)
        gen.tag = i
        gen.isEnabled = !busy
        gen.addTarget(self, action: #selector(onGenSimilar(_:)), for: .touchUpInside)
        row.addArrangedSubview(gen)

        return row
    }

    // MARK: - 底部按钮

    private func actionsView() -> UIView {
        let box = UIStackView()
        box.axis = .vertical
        box.spacing = 10
        box.alignment = .fill
        if onRetry != nil {
            let retry = ZYButton("再练一次", style: .plain, icon: .refresh, pal: pal)
            retry.addTarget(self, action: #selector(onRetryTap), for: .touchUpInside)
            box.addArrangedSubview(retry)
        }
        if onDone != nil {
            let done = ZYButton("返回", style: .prominent, pal: pal)
            done.addTarget(self, action: #selector(onDoneTap), for: .touchUpInside)
            box.addArrangedSubview(done)
        }
        return box
    }

    @objc private func onRetryTap() { onRetry?() }

    @objc private func onDoneTap() { onDone?() }

    // MARK: - 题目反查

    /// 记录里带了交卷时的选项 / 答案快照就优先用快照；没有（旧记录）才回题库反查。
    /// 选项乱序的卷子回看时也能正确对照，AI 讲解不会指错选项。
    private func question(for it: RecordItem) -> Question {
        if !it.options.isEmpty || !it.answer.isEmpty || !it.explanation.isEmpty {
            return Question(id: it.id,
                            type: it.type,
                            question: it.question,
                            options: it.options,
                            answer: it.answer.isEmpty ? it.answerDisplay : it.answer,
                            score: it.full,
                            explanation: it.explanation)
        }
        if let p = store.papers.first(where: { $0.id == record.paperId }),
           let q = p.questions.first(where: { $0.id == it.id }) { return q }
        for p in store.papers {
            if let q = p.questions.first(where: { $0.id == it.id }) { return q }
        }
        return Question(id: it.id,
                        type: it.type,
                        question: it.question,
                        options: [],
                        answer: it.answerDisplay,
                        score: it.full,
                        explanation: "")
    }

    // MARK: - 动作

    /// 发起 AI 讲解：题目 + 我的作答 + 展示用参考答案一起交给讲解页。
    @objc private func onAskAI(_ sender: UIButton) {
        let i = sender.tag
        guard i < record.items.count else { return }
        let it = record.items[i]
        let ctx = AIContext(question: question(for: it),
                            userAnswer: it.userAnswer,
                            label: "第 " + String(i + 1) + " 题",
                            answerText: it.answerDisplay)
        present(UINavigationController(rootViewController: AITutorViewController(ctx: ctx)),
                animated: true, completion: nil)
    }

    /// AI 同类题：生成后追加到「AI 同类题」试卷，成败都用 toast 告知。
    @objc private func onGenSimilar(_ sender: UIButton) {
        let i = sender.tag
        guard genBusyId.isEmpty, i < record.items.count else { return }
        let q = question(for: record.items[i])
        genBusyId = q.id
        rebuild()
        AIGen.generate(q, settings: store.settings) { [weak self] outcome in
            guard let self = self else { return }
            self.genBusyId = ""
            switch outcome {
            case .success(let nq):
                _ = self.store.addSimilarQuestions([nq], subject: self.record.subject)
                self.store.toast("已生成同类题，追加到试卷「AI 同类题」")
            case .failure(let error):
                self.store.toast("生成同类题失败：" + error.localizedDescription)
            }
            self.rebuild()
        }
    }
}

// MARK: - 得分卡渐变底

/// 成绩单顶部的大色块：主题渐变 + 圆角。
private final class ResultHeroView: UIView {
    private let gradient = CAGradientLayer()

    init(start: UIColor, end: UIColor) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        gradient.colors = [start.cgColor, end.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.insertSublayer(gradient, at: 0)
        layer.cornerRadius = 14
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = bounds
    }
}
