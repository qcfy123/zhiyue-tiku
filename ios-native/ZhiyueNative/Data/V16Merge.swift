import Foundation

/// 1.6.0 新增云端学习数据的合并策略（纯函数，便于双端一致性测试）。
enum V16Merge {

    static func mergeMerges(_ local: [String: QuestionMerge], _ remote: [QuestionMerge]) -> (map: [String: QuestionMerge], changed: Bool) {
        var out = local
        var changed = false
        for r in remote where !r.oldQuestionRef.isEmpty && !r.newQuestionRef.isEmpty {
            if let old = out[r.oldQuestionRef] {
                if r.mergedAt > old.mergedAt { out[r.oldQuestionRef] = r; changed = true }
            } else {
                out[r.oldQuestionRef] = r
                changed = true
            }
        }
        return (out, changed)
    }

    static func mergeKnowledge(_ local: KnowledgeData, _ remote: KnowledgeData) -> (data: KnowledgeData, changed: Bool) {
        var out = local
        var changed = false
        out.knowledgeSchemaVersion = max(out.knowledgeSchemaVersion, remote.knowledgeSchemaVersion)
        for rp in remote.points {
            guard !rp.id.isEmpty else { continue }
            if let i = out.points.firstIndex(where: { $0.id == rp.id }) {
                let lp = out.points[i]
                let lu = Clock.date(lp.updatedAt) ?? .distantPast
                let ru = Clock.date(rp.updatedAt) ?? .distantPast
                if ru > lu || (ru == lu && rp.deletedAt != nil && lp.deletedAt == nil) {
                    out.points[i] = rp
                    changed = true
                }
            } else {
                out.points.append(rp)
                changed = true
            }
        }
        for (ref, rl) in remote.links where !ref.isEmpty {
            if let ll = out.links[ref] {
                let lu = Clock.date(ll.updatedAt) ?? .distantPast
                let ru = Clock.date(rl.updatedAt) ?? .distantPast
                if ru > lu {
                    out.links[ref] = rl
                    changed = true
                }
                // 同时间戳不合并（A46）：删除关联后与旧设备同秒合并会把已删除关联加回来，
                // 保持本地版本，等下一次明确编辑用更新的 updatedAt 覆盖。
            } else {
                out.links[ref] = rl
                changed = true
            }
        }
        return (out, changed)
    }

    static func mergeAnalyses(_ local: [WrongAnswerAnalysis], _ remote: [WrongAnswerAnalysis]) -> (items: [WrongAnswerAnalysis], changed: Bool) {
        var out = local
        var changed = false
        for r in remote where !r.id.isEmpty {
            if let i = out.firstIndex(where: { $0.id == r.id }) {
                let lu = Clock.date(out[i].updatedAt) ?? .distantPast
                let ru = Clock.date(r.updatedAt) ?? .distantPast
                if ru > lu { out[i] = r; changed = true }
            } else {
                out.append(r)
                changed = true
            }
        }
        return (out, changed)
    }

    static func mergeExamPlans(_ local: ExamPlanData, _ remote: ExamPlanData) -> (data: ExamPlanData, changed: Bool) {
        var out = local
        var changed = false
        out.examPlanSchemaVersion = max(out.examPlanSchemaVersion, remote.examPlanSchemaVersion)
        for rp in remote.plans where !rp.id.isEmpty {
            if let i = out.plans.firstIndex(where: { $0.id == rp.id }) {
                let lu = Clock.date(out.plans[i].updatedAt) ?? .distantPast
                let ru = Clock.date(rp.updatedAt) ?? .distantPast
                if ru > lu { out.plans[i] = rp; changed = true }
            } else {
                out.plans.append(rp)
                changed = true
            }
        }
        if !remote.activePlanId.isEmpty && remote.activePlanId != out.activePlanId {
            let rActive = out.plans.first { $0.id == remote.activePlanId }
            let lActive = out.plans.first { $0.id == out.activePlanId }
            if let r = rActive {
                if let l = lActive {
                    let ru = Clock.date(r.updatedAt) ?? .distantPast
                    let lu = Clock.date(l.updatedAt) ?? .distantPast
                    if ru > lu { out.activePlanId = remote.activePlanId; changed = true }
                } else {
                    out.activePlanId = remote.activePlanId
                    changed = true
                }
            }
        }
        return (out, changed)
    }

    static func mergeNotifications(_ local: NotificationPrefs, _ remote: NotificationPrefs) -> (prefs: NotificationPrefs, changed: Bool) {
        let l = Clock.date(local.updatedAt) ?? .distantPast
        let r = Clock.date(remote.updatedAt) ?? .distantPast
        if r > l { return (remote, true) }
        return (local, false)
    }

    static func mergeAssets(_ local: AssetIndex, _ remote: AssetIndex) -> (index: AssetIndex, changed: Bool) {
        var out = local
        var changed = false
        out.assetSchemaVersion = max(out.assetSchemaVersion, remote.assetSchemaVersion)
        for rm in remote.items where !rm.assetId.isEmpty {
            if let i = out.items.firstIndex(where: { $0.assetId == rm.assetId }) {
                // 资源元数据按 createdAt 取新，避免旧远端覆盖本地较新信息（A36）。
                let l = out.items[i]
                let lc = Clock.date(l.createdAt) ?? .distantPast
                let rc = Clock.date(rm.createdAt) ?? .distantPast
                if rc > lc, l != rm { out.items[i] = rm; changed = true }
            } else {
                out.items.append(rm)
                changed = true
            }
        }
        return (out, changed)
    }
}
