import Foundation
import UIKit

// MARK: - 1.6.0 资源、完整备份、数据检查与合并

struct BackupOutcome {
    var data: Data
    var fileName: String
    var record: BackupRecord
    var warnings: [String]
}

private struct BackupZipJob: @unchecked Sendable {
    var payload: DataPayload
    var metas: [AssetMeta]
    var fileName: String
    var url: URL
    var appVersion: String
    var platform: String
    var now: Date
}

private struct BackupZipResult: @unchecked Sendable {
    var data: Data?
    var assetCount: Int
    var warnings: [String]
    var error: String?
}

private struct RestoreParseResult: @unchecked Sendable {
    var payload: DataPayload?
    var stagingURL: URL?
    var validationError: String?
    var stagingError: String?
}

/// 备份 / 恢复中不触碰主线程状态的纯文件与 ZIP 工作，可放到后台线程执行。
private enum BackupWorker {

    static func makeZip(_ job: BackupZipJob) -> BackupZipResult {
        var warnings: [String] = []
        var pairs: [(meta: AssetMeta, data: Data)] = []
        for meta in job.metas {
            guard let d = AssetStore.read(relativePath: meta.path) else {
                warnings.append("资源文件缺失，未写入备份：" + meta.assetId)
                continue
            }
            pairs.append((meta, d))
        }
        var payload = job.payload
        payload.assets = AssetIndex(assetSchemaVersion: payload.assets.assetSchemaVersion,
                                    items: pairs.map { $0.meta })
        let zip = BackupArchive.makeZip(payload: payload, assets: pairs, appVersion: job.appVersion,
                                        platform: job.platform, now: job.now)
        do {
            try zip.write(to: job.url, options: .atomic)
        } catch {
            return BackupZipResult(data: nil, assetCount: pairs.count, warnings: warnings,
                                   error: error.localizedDescription)
        }
        return BackupZipResult(data: zip, assetCount: pairs.count, warnings: warnings, error: nil)
    }

    static func parseAndStage(_ data: Data) -> RestoreParseResult {
        let parsed: (payload: DataPayload, manifest: BackupManifest, files: [String: Data])
        do {
            parsed = try BackupArchive.parseAndValidate(data)
        } catch {
            return RestoreParseResult(payload: nil, stagingURL: nil,
                                      validationError: error.localizedDescription, stagingError: nil)
        }
        let fm = FileManager.default
        let staging = DataFile.directory.appendingPathComponent(".restore-staging-" + UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let photosDir = staging.appendingPathComponent("photos", isDirectory: true)
            for meta in parsed.payload.assets.items {
                guard AssetStore.isValidRelativePath(meta.path), let d = parsed.files[meta.path] else {
                    throw BackupError.invalid("资源数据缺失：" + meta.path)
                }
                let target = staging.appendingPathComponent(meta.path)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try d.write(to: target, options: .atomic)
                if !meta.originalName.isEmpty, PhotoStore.url(meta.originalName) != nil {
                    try fm.createDirectory(at: photosDir, withIntermediateDirectories: true)
                    try d.write(to: photosDir.appendingPathComponent(meta.originalName), options: .atomic)
                }
            }
            return RestoreParseResult(payload: parsed.payload, stagingURL: staging,
                                      validationError: nil, stagingError: nil)
        } catch {
            try? fm.removeItem(at: staging)
            return RestoreParseResult(payload: nil, stagingURL: nil,
                                      validationError: nil, stagingError: error.localizedDescription)
        }
    }
}

extension AppStore {

    // MARK: 目录

    var backupsDir: URL {
        let d = DataFile.directory.appendingPathComponent("backups", isDirectory: true)
        if !FileManager.default.fileExists(atPath: d.path) {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return d
    }

    var backupHistoryURL: URL { backupsDir.appendingPathComponent("index.json") }

    func loadBackupHistory() {
        guard let d = try? Data(contentsOf: backupHistoryURL),
              let list = try? JSONDecoder().decode([BackupRecord].self, from: d) else {
            backupHistory = []
            return
        }
        backupHistory = list.sorted { $0.createdAt > $1.createdAt }
    }

    private func saveBackupHistory() {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? e.encode(backupHistory) {
            try? d.write(to: backupHistoryURL, options: .atomic)
        }
    }

    // MARK: 资源

    private func category(forOwnerType ownerType: String, role: String) -> String {
        if ownerType == "wrong_photo" || role == "answerPhoto" { return "answers" }
        if ownerType == "question" || role == "questionImage" || role == "explanationImage" { return "questions" }
        return "attachments"
    }

    /// 保存一份资源文件并登记索引；返回资源元数据。persist=false 时由调用方统一保存。
    @discardableResult
    func registerAsset(data: Data, mimeType: String, ownerType: String, ownerRef: String,
                       role: String, category: String? = nil, originalName: String = "",
                       persist: Bool = true) -> AssetMeta? {
        guard !data.isEmpty else { return nil }
        let sha = HashUtil.sha256Hex(data)
        if let exist = assets.items.first(where: { m in
            m.sha256 == sha && m.role == role && m.originalName == originalName
                && (ownerType != "wrong_photo" || m.ownerRef == ownerRef)
        }) {
            return exist
        }
        let assetId = "asset-" + UUID().uuidString
        let cat = category ?? self.category(forOwnerType: ownerType, role: role)
        let path = "assets/" + cat + "/" + assetId + "." + AssetStore.ext(forMime: mimeType)
        guard AssetStore.write(data: data, relativePath: path) else { return nil }
        var meta = AssetMeta(assetId: assetId, path: path, ownerType: ownerType, ownerRef: ownerRef,
                             role: role, mimeType: mimeType, size: data.count, sha256: sha,
                             createdAt: Clock.iso(), originalName: originalName)
        if mimeType.hasPrefix("image/"), let img = UIImage(data: data) {
            meta.width = Int(img.size.width)
            meta.height = Int(img.size.height)
        }
        assets.items.append(meta)
        AssetStore.setIndex(assets.items)
        if persist {
            touchStudy()
            save()
        }
        return meta
    }

    func assetData(_ assetId: String) -> Data? {
        guard let meta = assets.meta(assetId) else { return nil }
        return AssetStore.read(relativePath: meta.path)
    }

    func deleteAsset(_ assetId: String) {
        guard let i = assets.items.firstIndex(where: { $0.assetId == assetId }) else { return }
        let meta = assets.items[i]
        AssetStore.delete(relativePath: meta.path)
        if !meta.originalName.isEmpty { PhotoStore.delete(meta.originalName) }
        AssetStore.invalidateCache(assetId: assetId)
        assets.items.remove(at: i)
        AssetStore.setIndex(assets.items)
        touchStudy()
        save()
    }

    /// 旧数据迁移：把题目/解析里的 base64 图片抽成资源；把错题照片登记为资源。
    func migrateLegacyAssetsIfNeeded() {
        var workingPapers = papers
        var papersChanged = false
        var assetsChanged = false
        for pi in workingPapers.indices {
            for qi in workingPapers[pi].questions.indices {
                let ref = QuestionRef.make(workingPapers[pi].id, workingPapers[pi].questions[qi].id)
                var q = workingPapers[pi].questions[qi]
                let beforeQ = q.question
                let beforeE = q.explanation
                let mq = AssetExtractor.migrate(in: q.question) { mime, data in
                    let meta = registerAsset(data: data, mimeType: mime, ownerType: "question",
                                             ownerRef: ref, role: "questionImage",
                                             category: "questions", persist: false)
                    if meta != nil { assetsChanged = true }
                    return meta?.assetId
                }
                let me = AssetExtractor.migrate(in: q.explanation) { mime, data in
                    let meta = registerAsset(data: data, mimeType: mime, ownerType: "question",
                                             ownerRef: ref, role: "explanationImage",
                                             category: "questions", persist: false)
                    if meta != nil { assetsChanged = true }
                    return meta?.assetId
                }
                if mq.text != beforeQ || me.text != beforeE {
                    q.question = mq.text
                    q.explanation = me.text
                    workingPapers[pi].questions[qi] = q
                    workingPapers[pi].updatedAt = Clock.iso()
                    papersChanged = true
                }
            }
        }
        if papersChanged { papers = workingPapers }
        var photosChanged = false
        for w in wrong {
            let ref = QuestionRef.make(w.paperId, w.question.id)
            for name in w.photos {
                if assets.items.contains(where: { $0.ownerType == "wrong_photo" && $0.originalName == name }) { continue }
                guard let u = PhotoStore.url(name), let d = try? Data(contentsOf: u), !d.isEmpty else { continue }
                let meta = registerAsset(data: d, mimeType: "image/jpeg", ownerType: "wrong_photo",
                                         ownerRef: ref, role: "answerPhoto", category: "answers",
                                         originalName: name, persist: false)
                if meta != nil { assetsChanged = true; photosChanged = true }
            }
        }
        _ = photosChanged
        if assetsChanged {
            AssetStore.setIndex(assets.items)
            touchStudy()
        }
        if papersChanged || assetsChanged { save() }
    }

    // MARK: 完整备份

    /// 在主线程准备备份任务（迁移旧资源、筛出存在的资源、生成文件名），重活由 BackupWorker 完成。
    private func prepareBackup() -> (job: BackupZipJob, warnings: [String]) {
        migrateLegacyAssetsIfNeeded()
        var metas: [AssetMeta] = []
        var warnings: [String] = []
        for meta in assets.items.sorted(by: { $0.path < $1.path }) {
            guard AssetStore.isValidRelativePath(meta.path) else {
                warnings.append("跳过非法资源路径：" + meta.path)
                continue
            }
            guard AssetStore.exists(relativePath: meta.path) else {
                warnings.append("资源文件缺失，未写入备份：" + meta.assetId)
                continue
            }
            metas.append(meta)
        }
        let payload = DataPayload(papers: papers, wrong: wrong, records: records, settings: settings,
                                  chats: chats, attempts: attempts, study: study, assets: assets,
                                  knowledge: knowledge, aiAnalyses: aiAnalyses, examPlans: examPlans,
                                  notifications: notifications, questionMerges: questionMerges,
                                  importTemplates: importTemplates)
        let now = Date()
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd-HHmmss"
        let fileName = "zhiyue-backup-" + df.string(from: now) + ".zip"
        let url = backupsDir.appendingPathComponent(fileName)
        let job = BackupZipJob(payload: payload, metas: metas, fileName: fileName, url: url,
                               appVersion: "1.6.0", platform: "ios", now: now)
        return (job, warnings)
    }

    private func finishBackup(auto: Bool, note: String, job: BackupZipJob,
                              warnings: [String], result: BackupZipResult) -> BackupOutcome? {
        if let err = result.error {
            backupNotice = "备份写入失败：" + err
            return nil
        }
        guard let zip = result.data else {
            backupNotice = "备份写入失败"
            return nil
        }
        let record = BackupRecord(id: "backup-" + UUID().uuidString, fileName: job.fileName,
                                  createdAt: Clock.iso(job.now), size: zip.count, appVersion: job.appVersion,
                                  platform: job.platform, note: note, auto: auto,
                                  counts: BackupManifestCounts(papers: job.payload.papers.count,
                                                               wrong: job.payload.wrong.count,
                                                               records: job.payload.records.count,
                                                               aiAnalyses: job.payload.aiAnalyses.count,
                                                               examPlans: job.payload.examPlans.plans.count,
                                                               knowledgePoints: job.payload.knowledge.points.count,
                                                               assets: result.assetCount))
        backupHistory.insert(record, at: 0)
        // 历史列表上限，手动备份不删除文件，只裁剪自动备份
        if backupHistory.count > 100 { backupHistory = Array(backupHistory.prefix(100)) }
        if auto {
            let keep = max(1, min(20, settings.backup.keepCount))
            let autos = backupHistory.filter { $0.auto }.sorted { $0.createdAt > $1.createdAt }
            if autos.count > keep {
                for old in autos.dropFirst(keep) {
                    try? FileManager.default.removeItem(at: backupsDir.appendingPathComponent(old.fileName))
                    backupHistory.removeAll { $0.id == old.id }
                }
            }
        }
        saveBackupHistory()
        backupNotice = "已创建完整备份：" + job.fileName + "（" + String(zip.count / 1024) + " KB）"
        return BackupOutcome(data: zip, fileName: job.fileName, record: record,
                             warnings: warnings + result.warnings)
    }

    func createBackup(auto: Bool = false, note: String = "") -> BackupOutcome? {
        let prep = prepareBackup()
        let res = BackupWorker.makeZip(prep.job)
        return finishBackup(auto: auto, note: note, job: prep.job, warnings: prep.warnings, result: res)
    }

    /// 后台线程生成完整备份 ZIP，完成后回主线程更新备份历史与提示，避免阻塞界面。
    func createBackupAsync(auto: Bool = false, note: String = "") async -> BackupOutcome? {
        let prep = prepareBackup()
        let job = prep.job
        let res = await Task.detached(priority: .userInitiated) { BackupWorker.makeZip(job) }.value
        return finishBackup(auto: auto, note: note, job: job, warnings: prep.warnings, result: res)
    }

    /// 自动备份：同一天最多一次；ZIP 生成放到后台，避免阻塞主线程与后台切换。
    @discardableResult
    func autoBackupIfNeeded(now: Date = Date()) async -> Bool {
        guard settings.backup.autoEnabled else { return false }
        let today = Clock.dayKey(now)
        if backupHistory.contains(where: { $0.auto && Clock.dayKey(Clock.date($0.createdAt) ?? .distantPast) == today }) {
            return false
        }
        return await createBackupAsync(auto: true, note: "自动备份") != nil
    }

    func deleteBackupRecord(_ id: String) {
        guard let i = backupHistory.firstIndex(where: { $0.id == id }) else { return }
        let rec = backupHistory[i]
        try? FileManager.default.removeItem(at: backupsDir.appendingPathComponent(rec.fileName))
        backupHistory.remove(at: i)
        saveBackupHistory()
    }

    func readBackupArchiveData(_ id: String) -> Data? {
        guard let rec = backupHistory.first(where: { $0.id == id }) else { return nil }
        return try? Data(contentsOf: backupsDir.appendingPathComponent(rec.fileName))
    }

    /// 从 ZIP 完整备份恢复：先校验、落盘到临时目录，再替换资源与应用数据。
    func restoreBackupZip(_ data: Data) -> String {
        finishRestore(BackupWorker.parseAndStage(data))
    }

    /// 后台线程解析校验 ZIP 并暂存资源，完成后回主线程替换资源与数据。
    func restoreBackupZipAsync(_ data: Data) async -> String {
        let res = await Task.detached(priority: .userInitiated) { BackupWorker.parseAndStage(data) }.value
        return finishRestore(res)
    }

    private func finishRestore(_ res: RestoreParseResult) -> String {
        if let e = res.validationError { return e }
        guard let payload = res.payload, let staging = res.stagingURL else {
            return "恢复失败，原数据未修改：" + (res.stagingError ?? "未知错误")
        }
        let fm = FileManager.default
        let assetsDir = DataFile.directory.appendingPathComponent("assets", isDirectory: true)
        let stagedAssets = staging.appendingPathComponent("assets")
        let oldAssets = staging.appendingPathComponent("old-assets", isDirectory: true)
        do {
            // 先把旧资源目录挪到暂存区，再把新资源移入；失败时回滚旧目录，避免失败路径丢失现有资源
            var backedUpOld = false
            if fm.fileExists(atPath: assetsDir.path) {
                try fm.moveItem(at: assetsDir, to: oldAssets)
                backedUpOld = true
            }
            if fm.fileExists(atPath: stagedAssets.path) {
                do {
                    try fm.moveItem(at: stagedAssets, to: assetsDir)
                } catch {
                    if backedUpOld { try? fm.moveItem(at: oldAssets, to: assetsDir) }
                    throw error
                }
            }
            // 错题拍照原文件回填 photos/
            let stagedPhotos = staging.appendingPathComponent("photos", isDirectory: true)
            if let names = try? fm.contentsOfDirectory(atPath: stagedPhotos.path) {
                for name in names {
                    guard let u = PhotoStore.url(name),
                          let d = try? Data(contentsOf: stagedPhotos.appendingPathComponent(name)) else { continue }
                    try? d.write(to: u, options: .atomic)
                }
            }
        } catch {
            try? fm.removeItem(at: staging)
            return "恢复失败，原数据未修改：" + error.localizedDescription
        }
        try? fm.removeItem(at: staging)
        papers = payload.papers
        wrong = payload.wrong
        records = payload.records
        chats = payload.chats
        attempts = payload.attempts
        settings = payload.settings
        study = payload.study
        touchStudy()
        assets = payload.assets
        knowledge = payload.knowledge
        aiAnalyses = payload.aiAnalyses
        examPlans = payload.examPlans
        notifications = payload.notifications
        questionMerges = payload.questionMerges
        importTemplates = payload.importTemplates
        ensureDefaultCollections()
        ensureDefaultNotifications()
        refreshExamPlanStatuses()
        AssetStore.setIndex(assets.items)
        if !settings.sync.davPass.isEmpty {
            SecretStore.webdavPassword = settings.sync.davPass
            settings.sync.davPass = ""
        }
        save()
        let summary = "已从完整备份恢复 " + String(papers.count) + " 套试卷 / " + String(wrong.count)
            + " 条错题 / " + String(records.count) + " 条记录 / " + String(assets.items.count) + " 个资源"
        backupNotice = summary
        return summary
    }

    // MARK: 数据检查

    func runDataCheck() -> DataCheckReport {
        let missing = Set(assets.items.filter { !AssetStore.exists(relativePath: $0.path) }.map { $0.assetId })
        return DedupCheck.check(papers: papers, wrong: wrong, records: records, study: study,
                                knowledge: knowledge, merges: questionMerges, assets: assets,
                                missingAssetFiles: missing)
    }

    /// 自动修复单条可修复问题；返回是否修复成功。
    @discardableResult
    func applyDataFix(_ issue: DataIssue) -> Bool {
        switch issue.code {
        case "score_invalid", "invalid_tag", "answer_type_mismatch",
             "single_answer_out_of_range", "multi_answer_out_of_range":
            var working = papers
            guard let pi = working.firstIndex(where: { $0.id == issue.paperId }) else { return false }
            guard let qi = working[pi].questions.firstIndex(where: { $0.id == issue.questionId }) else { return false }
            var q = working[pi].questions[qi]
            switch issue.code {
            case "score_invalid":
                guard q.score <= 0 else { return false }
                q.score = 5
            case "invalid_tag":
                let before = q.tags
                q.tags = q.tags.filter { !DedupCheck.isInvalidTag($0) }
                guard q.tags.count != before.count else { return false }
            default:
                guard q.type == .single || q.type == .multi else { return false }
                let letters = DedupCheck.normalizedAnswerLetters(q.answer)
                let n = q.options.count
                var valid = letters.filter { Int($0.asciiValue ?? 65) - 65 < n }
                if q.type == .single { valid = Array(valid.prefix(1)) }
                guard !valid.isEmpty else { return false }
                let fixed = String(valid.sorted())
                guard fixed != q.answer else { return false }
                q.answer = fixed
            }
            working[pi].questions[qi] = q
            working[pi].updatedAt = Clock.iso()
            papers = working
            save()
            return true
        case "orphan_asset":
            guard let meta = assets.meta(issue.assetId) else { return false }
            let stillUsed = isAssetReferenced(meta.assetId)
            guard !stillUsed else { return false }
            deleteAsset(meta.assetId)
            return true
        case "dangling_study_ref":
            let ref = issue.questionRef
            var changed = false
            if study.userQuestionStates.removeValue(forKey: ref) != nil { changed = true }
            let badKeys = study.collectionItems.filter { $0.value.questionRef == ref && $0.value.deletedAt == nil }.map { $0.key }
            for k in badKeys {
                study.collectionItems.removeValue(forKey: k)
                changed = true
            }
            if knowledge.links.removeValue(forKey: ref) != nil { changed = true }
            if changed { touchStudy(); save() }
            return changed
        case "dangling_review_ref":
            let ref = issue.questionRef
            var changed = false
            if study.reviewStates.removeValue(forKey: ref) != nil { changed = true }
            let before = study.reviewEvents.count
            study.reviewEvents.removeAll { $0.questionRef == ref }
            if study.reviewEvents.count != before { changed = true }
            if changed { touchStudy(); save() }
            return changed
        default:
            return false
        }
    }

    private func isAssetReferenced(_ assetId: String) -> Bool {
        let needle = "asset://" + assetId
        for p in papers {
            for q in p.questions where q.question.contains(needle) || q.explanation.contains(needle) { return true }
        }
        for w in wrong where w.question.question.contains(needle) || w.question.explanation.contains(needle) { return true }
        for r in records {
            for it in r.items where it.question.contains(needle) || it.explanation.contains(needle) { return true }
        }
        for a in aiAnalyses {
            if let q = a.questionSnapshot, q.question.contains(needle) || q.explanation.contains(needle) { return true }
        }
        return false
    }

    // MARK: 重复题合并（显式确认后执行，保留映射）

    @discardableResult
    func mergeDuplicateGroup(_ group: DedupGroup, keepRef: String) -> Int {
        let keep = resolveRef(keepRef)
        guard group.items.count >= 2, group.items.contains(where: { $0.ref == keepRef || $0.ref == keep }) else { return 0 }
        let now = Clock.iso()
        var mergedCount = 0
        var workingPapers = papers
        var workingWrong = wrong
        for item in group.items {
            let oldRaw = item.ref
            let old = resolveRef(oldRaw)
            if old == keep { continue }
            // 记录映射
            questionMerges[oldRaw] = QuestionMerge(oldQuestionRef: oldRaw, newQuestionRef: keep, mergedAt: now)
            if old != oldRaw { questionMerges[old] = QuestionMerge(oldQuestionRef: old, newQuestionRef: keep, mergedAt: now) }

            // 用户题目状态
            if let oldState = study.userQuestionStates[old] ?? study.userQuestionStates[oldRaw] {
                var ns = StudyMerge.mergeState(study.userQuestionStates[keep], oldState)
                let kp = QuestionRef.parse(keep)
                ns.id = keep
                ns.paperId = kp?.paperId ?? ns.paperId
                ns.questionId = kp?.questionId ?? ns.questionId
                ns.updatedAt = now
                if ns.isEmpty { study.userQuestionStates.removeValue(forKey: keep) }
                else { study.userQuestionStates[keep] = ns }
                study.userQuestionStates.removeValue(forKey: old)
                study.userQuestionStates.removeValue(forKey: oldRaw)
            }
            // 专题成员
            let oldItemKeys = study.collectionItems.filter { $0.value.questionRef == old || $0.value.questionRef == oldRaw }.map { $0.key }
            for key in oldItemKeys {
                guard let ci = study.collectionItems[key], ci.deletedAt == nil else { continue }
                let newKey = ci.collectionId + "|" + keep
                if var existing = study.collectionItems[newKey] {
                    if existing.deletedAt != nil {
                        existing.deletedAt = nil
                        existing.updatedAt = now
                        study.collectionItems[newKey] = existing
                    }
                } else {
                    study.collectionItems[newKey] = CollectionItem(collectionId: ci.collectionId, questionRef: keep,
                                                                   addedAt: ci.addedAt, updatedAt: now)
                }
                if var oldItem = study.collectionItems[key] {
                    oldItem.deletedAt = now
                    oldItem.updatedAt = now
                    study.collectionItems[key] = oldItem
                }
            }
            // 复习状态与事件
            for i in study.reviewEvents.indices where study.reviewEvents[i].questionRef == old || study.reviewEvents[i].questionRef == oldRaw {
                study.reviewEvents[i].questionRef = keep
            }
            let keepEvents = study.reviewEvents.filter { $0.questionRef == keep }
            if let replayed = ReviewScheduler.replay(events: keepEvents) {
                study.reviewStates[keep] = replayed
            } else if let oldSt = study.reviewStates[old] ?? study.reviewStates[oldRaw], study.reviewStates[keep] == nil {
                var st = oldSt
                st.questionRef = keep
                st.updatedAt = now
                study.reviewStates[keep] = st
            }
            study.reviewStates.removeValue(forKey: old)
            study.reviewStates.removeValue(forKey: oldRaw)
            // 知识点关联
            let oldLink = knowledge.links[old] ?? knowledge.links[oldRaw]
            if let ol = oldLink {
                var ids = knowledge.links[keep]?.knowledgePointIds ?? []
                for id in ol.knowledgePointIds where !ids.contains(id) { ids.append(id) }
                let src = (knowledge.links[keep]?.source == "manual" || ol.source == "manual") ? "manual" : ol.source
                knowledge.links[keep] = QuestionKnowledgeLink(questionRef: keep, knowledgePointIds: ids,
                                                               source: src, confidence: 1.0, updatedAt: now)
                knowledge.links.removeValue(forKey: old)
                knowledge.links.removeValue(forKey: oldRaw)
            }
            // 错题条目迁移到保留题
            let keepParsed = QuestionRef.parse(keep)
            let keepPaper = workingPapers.first { $0.id == keepParsed?.paperId }
            let keepQuestion = keepPaper?.questions.first { $0.id == keepParsed?.questionId }
            for wi in workingWrong.indices {
                let wr = QuestionRef.make(workingWrong[wi].paperId, workingWrong[wi].question.id)
                if wr == old || wr == oldRaw {
                    workingWrong[wi].paperId = keepParsed?.paperId ?? workingWrong[wi].paperId
                    workingWrong[wi].question.id = keepParsed?.questionId ?? workingWrong[wi].question.id
                    if let kp = keepPaper { workingWrong[wi].paperTitle = kp.title }
                    if let kq = keepQuestion { workingWrong[wi].question = kq }
                    workingWrong[wi].updatedAt = now
                }
            }
            // 每日记录引用
            for date in Array(study.dailyRecords.keys) {
                guard let rec = study.dailyRecords[date] else { continue }
                var nr = rec
                var changed = false
                let refs = Array(Set(nr.refs.map { ($0 == old || $0 == oldRaw) ? keep : $0 })).sorted()
                if refs != nr.refs { nr.refs = refs; nr.uniqueQuestionCount = max(nr.uniqueQuestionCount, refs.count); changed = true }
                let rrefs = Array(Set(nr.reviewRefs.map { ($0 == old || $0 == oldRaw) ? keep : $0 })).sorted()
                if rrefs != nr.reviewRefs { nr.reviewRefs = rrefs; nr.reviewedCount = max(nr.reviewedCount, rrefs.count); changed = true }
                if changed { nr.updatedAt = now; study.dailyRecords[date] = nr }
            }
            // 从原试卷移除重复题
            if let parsed = QuestionRef.parse(old), let pi = workingPapers.firstIndex(where: { $0.id == parsed.paperId }) {
                let before = workingPapers[pi].questions.count
                workingPapers[pi].questions.removeAll { $0.id == parsed.questionId }
                if workingPapers[pi].questions.count != before {
                    workingPapers[pi].updatedAt = now
                }
            }
            mergedCount += 1
        }
        if mergedCount > 0 {
            papers = workingPapers
            if wrong != workingWrong { wrong = workingWrong }
            touchStudy()
            save()
        }
        return mergedCount
    }
}
