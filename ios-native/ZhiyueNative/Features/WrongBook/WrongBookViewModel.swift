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
    /// 待重做的临时试卷；非 nil 时推入练习页。
    var redoPaper: Paper?

    init(store: AppStore) {
        self.store = store
    }

    // MARK: - 列表

    var items: [WrongItem] {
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
    var subjects: [String] {
        sortedSubjects(store.wrong.map { $0.subject }, extra: store.allSubjects)
    }

    var hasWrong: Bool { !store.wrong.isEmpty }

    /// 已选错题对应的题目；生成同类题与重做都按它取题。
    var selectedQuestions: [Question] {
        items.filter { selected.contains($0.id) }.map { $0.question }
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

    var selectAllTitle: String {
        selected.count == items.count && !items.isEmpty ? "取消全选" : "全选"
    }

    func toggleSelectAll() {
        selected = selected.count == items.count ? Set<String>() : Set(items.map { $0.id })
    }

    // MARK: - 重做

    /// 选中错题组成临时试卷，练习模式重做（交卷照常计入记录）。
    func startRedo(_ qs: [Question]) {
        guard !qs.isEmpty else { return }
        redoPaper = Paper(title: "错题重做（" + String(qs.count) + " 题）",
                          subject: subjectFilter,
                          duration: max(5, qs.count * 2),
                          summary: "来自错题集的重做练习",
                          questions: qs)
        selecting = false
        selected = []
    }

    func redoSelected() { startRedo(selectedQuestions) }

    /// 菜单里的重做：多选时重做选中题，否则重做当前列表。
    var redoMenuTitle: String { selecting ? "重做选中题" : "重做当前列表" }

    var canRedoFromMenu: Bool { !((selecting && selected.isEmpty) || items.isEmpty) }

    func redoFromMenu() {
        startRedo(selectedQuestions.isEmpty ? items.map { $0.question } : selectedQuestions)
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

    /// 单题重做用的临时试卷。
    var redoPaper: Paper {
        Paper(title: "错题重做",
              subject: item.subject,
              duration: 5,
              summary: "单题重做",
              questions: [item.question])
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
