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
}
