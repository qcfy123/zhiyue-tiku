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
    /// 批量任务失败数量与可取消任务句柄。
    var analysisFailed = 0
    var genFailed = 0
    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var genTask: Task<Void, Never>?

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

    /// 错题被其他窗口删除后清理失效选中项（029）；由视图在数据变化时调用，避免渲染期间改状态。
    func pruneSelection() {
        let alive = Set(store.wrong.map(\.id))
        if !selected.isSubset(of: alive) { selected.formIntersection(alive) }
    }

    func isSelected(_ item: WrongItem) -> Bool { selected.contains(item.id) }

    var batchBusy: Bool { genBusy || analysisBusy }

    func toggleSelection(_ item: WrongItem) {
        guard !batchBusy else { return }
        if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
    }

    /// 进入 / 退出多选；退出时清空已选，避免残留的选中态误导下一次批量操作。
    func toggleSelecting() {
        guard !batchBusy else { return }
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
        guard !batchBusy else { return }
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
        let wanted = Set(refs.map { store.resolveRef($0) })
        guard !wanted.isEmpty else { return }
        let all = store.searchItems()
        let picked = all.filter { wanted.contains(store.resolveRef($0.ref)) || wanted.contains($0.ref) }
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

    /// 批量分析选中错题：稳定使用已选的全部题目（不随筛选变化），逐题进度、可取消（027 / 031 / 049）。
    func batchAnalyze() {
        let targets = store.wrong.filter { selected.contains($0.id) }
        guard !analysisBusy, !genBusy, !targets.isEmpty else { return }
        if SecretStore.aiKey.isEmpty {
            store.toast("请先在设置 → AI 辅导 配置 API Key 与模型")
            return
        }
        if store.settings.ai.model.trimmingCharacters(in: .whitespaces).isEmpty {
            store.toast("请先在设置 → AI 辅导 选择模型")
            return
        }
        analysisBusy = true
        analysisDone = 0
        analysisTotal = targets.count
        analysisFailed = 0
        analysisTask?.cancel()
        analysisTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.analysisBusy = false
                self.analysisTask = nil
            }
            var ok = 0
            var fail = 0
            for w in targets {
                if Task.isCancelled { break }
                let ref = QuestionRef.make(w.paperId, w.question.id)
                let res = await self.store.analyzeWrong(questionRef: ref, userAnswer: w.userAnswer)
                if Task.isCancelled { break }
                switch res {
                case .success: ok += 1
                case .failure: fail += 1
                }
                self.analysisDone += 1
                self.analysisFailed = fail
            }
            guard !Task.isCancelled else {
                self.store.toast("已取消批量 AI 分析：完成 " + String(ok) + " 题")
                return
            }
            var msg = "AI 分析完成：" + String(ok) + " 题"
            if fail > 0 { msg += "，失败 " + String(fail) + " 题" }
            self.store.toast(msg)
            self.selecting = false
            self.selected = []
        }
    }

    /// 取消批量分析 / 批量同类题（049）。
    func cancelBatch() {
        if analysisBusy { analysisTask?.cancel() }
        if genBusy { genTask?.cancel() }
    }

    /// 逐题生成后汇总进「AI 同类题」试卷；进度写进 genDone / genTotal，可取消（049 / 071）。
    func batchGenerate() {
        let picked = store.wrong.filter { selected.contains($0.id) }
        let qs = picked.map { $0.question }
        guard !genBusy, !analysisBusy, !qs.isEmpty else { return }
        // 科目取所选题目自身（唯一时），不再受当前 subjectFilter 影响（071）。
        let subjects = Set(picked.map { $0.subject }.filter { !$0.isEmpty })
        let subject = subjects.count == 1 ? (subjects.first ?? "") : ""
        genBusy = true
        genDone = 0
        genTotal = qs.count
        genFailed = 0
        genTask?.cancel()
        genTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.genBusy = false
                self.genTask = nil
            }
            var made: [Question] = []
            var fail = 0
            for q in qs {
                if Task.isCancelled { break }
                do {
                    made.append(try await AIGen.generate(q, settings: self.store.settings))
                } catch {
                    fail += 1
                }
                self.genDone += 1
                self.genFailed = fail
            }
            if Task.isCancelled {
                if !made.isEmpty {
                    _ = self.store.addSimilarQuestions(made, subject: subject)
                }
                self.store.toast("已取消批量同类题：已生成 " + String(made.count) + " 道")
                return
            }
            if !made.isEmpty {
                _ = self.store.addSimilarQuestions(made, subject: subject)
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
        AIContext(question: item.question, userAnswer: item.userAnswer, label: "错题",
                  answerText: answerText, paperId: item.paperId)
    }

    /// 单题重做用的临时试卷：题号用规范 questionRef，原始 paperId / questionId 通过 source 保留（045 / 104）。
    var redoPaper: Paper {
        let ref = store.resolveRef(QuestionRef.make(item.paperId, item.question.id))
        var q = item.question
        q.id = ref
        return Paper(title: "错题重做",
                     subject: item.subject,
                     duration: 5,
                     summary: "单题重做",
                     questions: [q])
    }

    var redoSource: PracticeSource {
        let ref = store.resolveRef(QuestionRef.make(item.paperId, item.question.id))
        return PracticeSource(kind: "wrong", questionRefs: [ref])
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
