//
//  WrongBookViewModel.swift
//  智阅题库 · 错题集
//
//  筛选、多选、重做、批量出同类题都收在这里：视图只读状态、发动作，
//  凡是读写 AppStore 的地方都不进视图。
//

import SwiftUI

@MainActor
@Observable
final class WrongBookViewModel {
    private let store: AppStore

    /// 0 全部 / 1 未掌握 / 2 已掌握。
    var filter = 0
    /// 科目筛选；"" = 全部。
    var subjectFilter = ""
    /// 多选模式：批量重做 / 批量出同类题 / 批量删除。
    var selecting = false
    var selected = Set<String>()
    /// 批量生成同类题进行中。
    var genBusy = false
    /// 批量生成进度：已完成 / 总数。
    var genDone = 0
    var genTotal = 0
    /// 批量 AI 错题分析进度。
    var analysisBusy = false
    var analysisDone = 0
    var analysisTotal = 0
    /// 待重做的临时练习；非 nil 时推入答题页。
    var redoRun: BuiltPractice?

    init(store: AppStore) {
        self.store = store
    }

    // MARK: - 列表（按版本号缓存）

    /// 错题筛选结果缓存：只有错题库版本或筛选条件变了才重新过滤。
    @ObservationIgnored private var itemsCache: [WrongItem] = []
    @ObservationIgnored private var itemsRevision = -1
    @ObservationIgnored private var itemsFilter = -1
    @ObservationIgnored private var itemsSubject = "\u{0}"
    /// 科目列表缓存：错题库或试卷库版本变了才重算。
    @ObservationIgnored private var subjectsCache: [String] = []
    @ObservationIgnored private var subjectsWrongRevision = -1
    @ObservationIgnored private var subjectsPapersRevision = -1

    var items: [WrongItem] {
        let rev = store.wrongRevision
        if itemsRevision != rev || itemsFilter != filter || itemsSubject != subjectFilter {
            var list = store.wrong
            if !subjectFilter.isEmpty { list = list.filter { $0.subject == subjectFilter } }
            switch filter {
            case 1: list = list.filter { !$0.mastered }
            case 2: list = list.filter { $0.mastered }
            default: break
            }
            itemsCache = list
            itemsRevision = rev
            itemsFilter = filter
            itemsSubject = subjectFilter
        }
        return itemsCache
    }

    /// 错题里出现过的科目（并上试卷科目，保证新设科目也能筛）。
    var subjects: [String] {
        let wr = store.wrongRevision
        let pr = store.papersRevision
        if subjectsWrongRevision != wr || subjectsPapersRevision != pr {
            subjectsCache = sortedSubjects(store.wrong.map { $0.subject }, extra: store.allSubjects)
            subjectsWrongRevision = wr
            subjectsPapersRevision = pr
        }
        return subjectsCache
    }

    var hasWrong: Bool { !store.wrong.isEmpty }

    /// 已选错题对应的题目；生成同类题与重做都按它取题。
    /// 跨筛选保留的已选项也算数（与「已选 N 题」和批量删除的口径一致）。
    var selectedQuestions: [Question] {
        guard !selected.isEmpty else { return [] }
        return store.wrong.filter { selected.contains($0.id) }.map { $0.question }
    }

    func filterTitle(_ f: Int) -> String {
        switch f {
        case 1: return "未掌握 " + String(store.unmastered)
        case 2: return "已掌握 " + String(store.wrong.count - store.unmastered)
        default: return "全部 " + String(store.wrong.count)
        }
    }

    // MARK: - 多选

    func isSelected(_ item: WrongItem) -> Bool { selected.contains(item.id) }

    func toggleSelection(_ item: WrongItem) {
        if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
    }

    /// 进入 / 退出多选；退出时清空已选，避免残留的选中态误导下一次批量操作。
    func toggleSelecting() {
        selecting.toggle()
        if !selecting { selected = [] }
    }

    /// 当前筛选可见的错题是否已全部选中（不能拿 selected.count 和 items.count 比：
    /// selected 里可能留着其他筛选条件下的勾选）。
    private var allVisibleSelected: Bool {
        let ids = items.map(\.id)
        return !ids.isEmpty && ids.allSatisfy { selected.contains($0) }
    }

    var selectAllTitle: String { allVisibleSelected ? "取消全选" : "全选" }

    /// 全选 / 取消全选只动当前筛选可见的 ID，保留其他筛选下的已选项。
    func toggleSelectAll() {
        let ids = items.map(\.id)
        guard !ids.isEmpty else { return }
        if ids.allSatisfy({ selected.contains($0) }) {
            selected.subtract(ids)
        } else {
            selected.formUnion(ids)
        }
    }

    // MARK: - 重做

    /// 选中错题组成临时练习，练习模式重做（交卷照常计入记录，原始 paperId / questionId 不丢）。
    func startRedo(refs: [String]) {
        let wanted = Set(refs)
        guard !wanted.isEmpty else { return }
        let all = QuestionSearchEngine.build(papers: store.papers, study: store.study,
                                             wrong: store.wrong, records: store.records)
        let picked = all.filter { wanted.contains($0.ref) }
        guard let run = PracticeBuilder.build(items: picked, kind: "wrong",
                                              title: "错题重做（" + String(picked.count) + " 题）") else { return }
        redoRun = run
        selecting = false
        selected = []
    }

    func redoSelected() {
        guard !selected.isEmpty else { return }
        startRedo(refs: Array(selected))
    }

    /// 菜单里的重做：多选时重做选中题，否则重做当前列表。
    var redoMenuTitle: String { selecting ? "重做选中题" : "重做当前列表" }

    var canRedoFromMenu: Bool { !((selecting && selected.isEmpty) || items.isEmpty) }

    func redoFromMenu() {
        let refs = selected.isEmpty ? items.map { QuestionRef.make($0.paperId, $0.question.id) } : Array(selected)
        startRedo(refs: refs)
    }

    // MARK: - 错题操作

    func toggleMastered(_ item: WrongItem) { store.toggleMastered(item) }

    func remove(_ item: WrongItem) { store.removeWrong(item) }

    /// 批量删除选中的错题：删完退出多选并提示条数（调用前由视图二次确认）。
    func removeSelected() {
        let n = store.removeWrong(ids: selected)
        selected = []
        selecting = false
        store.toast(n > 0 ? "已删除 " + String(n) + " 条错题" : "没有可删除的错题")
    }

    func clearMastered() {
        let n = store.clearMastered()
        store.toast("已清理 " + String(n) + " 条已掌握")
    }

    // MARK: - 批量 AI 同类题

    /// 批量分析选中错题（顺序调用，避免并发限流；最多 20 题/批）。
    func batchAnalyze() {
        let targets = items.filter { selected.contains($0.id) }
        guard !analysisBusy, !targets.isEmpty else { return }
        if SecretStore.aiKey.isEmpty {
            store.toast("请先在设置 → AI 辅导 配置 API Key 与模型")
            return
        }
        if store.settings.ai.model.trimmingCharacters(in: .whitespaces).isEmpty {
            store.toast("请先在设置 → AI 辅导 选择模型")
            return
        }
        let batch = Array(targets.prefix(20))
        analysisBusy = true
        analysisDone = 0
        analysisTotal = batch.count
        Task { @MainActor in
            var ok = 0
            var fail = 0
            for w in batch {
                let ref = QuestionRef.make(w.paperId, w.question.id)
                let res = await self.store.analyzeWrong(questionRef: ref, userAnswer: w.userAnswer)
                switch res {
                case .success: ok += 1
                case .failure: fail += 1
                }
                self.analysisDone += 1
            }
            self.analysisBusy = false
            var msg = "AI 分析完成：" + String(ok) + " 题"
            if fail > 0 { msg += "，失败 " + String(fail) + " 题" }
            if targets.count > batch.count { msg += "（本次最多分析前 20 题）" }
            self.store.toast(msg)
            self.selecting = false
            self.selected = []
        }
    }

    /// 逐题生成后汇总进「AI 同类题」试卷；进度写进 genDone / genTotal 供底栏显示。
    func batchGenerate() {
        let qs = selectedQuestions
        guard !genBusy, !qs.isEmpty else { return }
        genBusy = true
        genDone = 0
        genTotal = qs.count
        Task { @MainActor in
            defer { self.genBusy = false }
            var made: [Question] = []
            var fail = 0
            for q in qs {
                do {
                    made.append(try await AIGen.generate(q, settings: self.store.settings))
                } catch {
                    fail += 1
                }
                self.genDone += 1
            }
            if !made.isEmpty {
                _ = self.store.addSimilarQuestions(made, subject: self.subjectFilter)
                self.store.toast("已生成 " + String(made.count) + " 道同类题"
                                 + (fail > 0 ? "（" + String(fail) + " 道失败）" : "")
                                 + "，见试卷「AI 同类题」")
            } else {
                self.store.toast("同类题生成失败：请检查 设置 → AI 辅导 的 Key 与模型名")
            }
            self.selecting = false
            self.selected = []
        }
    }
}

/// 错题详情：只管这一道题的讲解、出同类题与掌握状态。
@MainActor
@Observable
final class WrongDetailViewModel {
    private let store: AppStore
    let item: WrongItem
    /// 单题生成同类题进行中。
    var genBusy = false

    init(item: WrongItem, store: AppStore) {
        self.item = item
        self.store = store
    }

    var settings: Settings { store.settings }

    var fontSize: CGFloat { CGFloat(store.settings.fontSize) }

    /// 给人看的参考答案（判断题写「正确 / 错误」，填空题展开多空多备选）。
    var answerText: String { Grader(store.settings.grading).displayAnswer(item.question) }

    /// 没填模型名时按钮上直接说明，免得点了才报错。
    var aiTitle: String { store.settings.ai.model.isEmpty ? "AI 讲解（先在设置里配置）" : "AI 讲解" }

    func makeAIContext() -> AIContext {
        AIContext(question: item.question, userAnswer: item.userAnswer, label: "错题", answerText: answerText)
    }

    /// 单题重做用的临时试卷：题号用 questionRef，原始 paperId / questionId 通过 source 保留。
    var redoPaper: Paper {
        let ref = QuestionRef.make(item.paperId, item.question.id)
        var q = item.question
        q.id = ref
        return Paper(title: "错题重做",
                     subject: item.subject,
                     duration: 5,
                     summary: "单题重做",
                     questions: [q])
    }

    var redoSource: PracticeSource {
        PracticeSource(kind: "wrong", questionRefs: [QuestionRef.make(item.paperId, item.question.id)])
    }

    /// 标为已掌握 / 未掌握，并给出提示。
    func toggleMastered() {
        store.toggleMastered(item)
        let now = store.wrong.first { $0.id == item.id }
        store.toast((now?.mastered ?? false) ? "已标为掌握" : "已标为未掌握")
    }

    /// 单题 AI 同类题：生成后追加进「AI 同类题」试卷。
    func genSimilar() {
        guard !genBusy else { return }
        genBusy = true
        Task { @MainActor in
            defer { self.genBusy = false }
            do {
                let nq = try await AIGen.generate(self.item.question, settings: self.store.settings)
                _ = self.store.addSimilarQuestions([nq], subject: self.item.subject)
                self.store.toast("已生成同类题，追加到试卷「AI 同类题」")
            } catch {
                self.store.toast("生成同类题失败：" + error.localizedDescription)
            }
        }
    }
}
