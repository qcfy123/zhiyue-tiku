//
//  RecordsViewModel.swift
//  智阅题库 · 做题记录
//
//  科目筛选、平均得分率与删除都收在这里：视图只读状态、发动作。
//

import SwiftUI

@MainActor
@Observable
final class RecordsViewModel {
    private let store: AppStore

    /// 科目筛选；"" = 全部。
    var subjectFilter = ""

    init(store: AppStore) {
        self.store = store
    }

    var hasRecords: Bool { !store.records.isEmpty }

    var subjects: [String] {
        sortedSubjects(store.records.map { $0.subject })
    }

    var filtered: [ExamRecord] {
        subjectFilter.isEmpty ? store.records : store.records.filter { $0.subject == subjectFilter }
    }

    /// 平均得分率：按当前筛选出的记录算，没记录时为 0。
    var avg: Double {
        let list = filtered
        guard !list.isEmpty else { return 0 }
        let sum = list.reduce(0.0) { $0 + ($1.fullScore > 0 ? $1.gotScore / $1.fullScore : 0) }
        return sum / Double(list.count)
    }

    var avgText: String { String(format: "%.0f%%", avg * 100) }

    var wrongCount: Int { store.wrong.count }

    /// 删除一条作答记录。
    func delete(_ rec: ExamRecord) {
        store.deleteRecord(rec.id)
        store.toast("已删除该条作答记录")
    }

    // MARK: - 学习报告派生统计

    struct NamedRate: Identifiable {
        let name: String
        let total: Int
        let correct: Int
        var rate: Double { total > 0 ? Double(correct) / Double(total) : 0 }
        var id: String { name }
    }

    var totalQuestions: Int { store.totalQuestions }
    var favoriteCount: Int { store.study.userQuestionStates.values.filter(\.isFavorite).count }
    var masteredWrong: Int { store.wrong.filter(\.mastered).count }
    var unmasteredWrong: Int { store.wrong.count - masteredWrong }
    var reviewTotal: Int { store.study.reviewStates.count }
    var dueReview: Int { store.study.reviewStates.values.filter { ReviewScheduler.isDue($0) }.count }

    /// 去重后的已做题数（同一道题在多个记录里出现只算一次）。
    var doneQuestionCount: Int {
        var refs = Set<String>()
        for rec in store.records {
            if let rs = rec.source?.questionRefs {
                refs.formUnion(rs)
            } else {
                for it in rec.items { refs.insert(QuestionRef.make(rec.paperId, it.id)) }
            }
        }
        return refs.count
    }

    var subjectStats: [NamedRate] {
        var totals: [String: (Int, Int)] = [:]
        for rec in store.records {
            let name = rec.subject.isEmpty ? "未分类" : rec.subject
            let correct = rec.items.filter { $0.correct == true }.count
            // 待批阅题（correct 为 nil）不计入分母（A21）。
            let graded = rec.items.filter { $0.correct != nil }.count
            var cur = totals[name] ?? (0, 0)
            cur.0 += graded
            cur.1 += correct
            totals[name] = cur
        }
        return totals.map { NamedRate(name: $0.key, total: $0.value.0, correct: $0.value.1) }
            .sorted { $0.total > $1.total }
    }

    /// 知识点（标签）正确率：把记录里的每题映射回原题拿 tags；旧记录没有 source 时按 paperId + 题号还原。
    var tagStats: [NamedRate] {
        var questionTags: [String: [String]] = [:]
        for p in store.papers {
            for q in p.questions { questionTags[QuestionRef.make(p.id, q.id)] = q.tags }
        }
        var totals: [String: (Int, Int)] = [:]
        for rec in store.records {
            let refs = rec.source?.questionRefs
            for (i, item) in rec.items.enumerated() {
                let ref: String
                if let refs, i < refs.count { ref = refs[i] } else { ref = QuestionRef.make(rec.paperId, item.id) }
                let tags = questionTags[ref] ?? []
                for tag in tags {
                    var cur = totals[tag] ?? (0, 0)
                    cur.0 += 1
                    if item.correct == true { cur.1 += 1 }
                    totals[tag] = cur
                }
            }
        }
        return totals.map { NamedRate(name: $0.key, total: $0.value.0, correct: $0.value.1) }
            .sorted { $0.total != $1.total ? $0.total > $1.total : $0.rate > $1.rate }
    }
}
