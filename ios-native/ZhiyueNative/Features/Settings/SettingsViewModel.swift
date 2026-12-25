//
//  SettingsViewModel.swift
//  智阅题库 · 设置
//
//  设置页的全部业务状态与动作：编辑中的设置副本、钥匙串状态、AI 自检 / 抓模型列表、
//  WebDAV 同步、备份导出与恢复。凡是读写 AppStore 的地方都收在这一层，视图只摆放与绑定。
//

import Foundation

@MainActor
@Observable
final class SettingsViewModel {
    // MARK: - 依赖

    private let store: AppStore

    // MARK: - 设置副本

    /// 编辑中的设置：点「保存」才写回 AppStore；外观类开关即改即存。
    var draft = Settings()
    /// 进页时的设置快照：保存时按字段合并，避免覆盖其他窗口刚改的设置（174）。
    @ObservationIgnored private var baseDraft = Settings()
    /// 关掉「跟随系统」时回退到的那套主题（最近一次手动选的）。
    @ObservationIgnored private var lastPick = "light"
    /// 只在首次进页时从 AppStore 取一次，之后不覆盖用户正在改的内容。
    @ObservationIgnored private var loaded = false

    // MARK: - AI 辅导

    /// API Key 输入框：只写钥匙串，保存后立即清空，不留在内存里。
    var aiKeyInput = ""
    var aiKeySaved = false
    var aiMsg = ""
    var aiModels: [String] = []
    var aiWorking = false
    /// 模型列表弹窗：抓取成功后由这里打开。
    var showModels = false

    // MARK: - WebDAV

    /// WebDAV 密码输入框：只存钥匙串，保存后立即清空。
    var davPassInput = ""
    var davKeySaved = false
    var davMsg = ""

    // MARK: - 备份

    /// 备份导出：点按钮才生成，避免 body 每次刷新都全量编码整库。
    var exportDoc: BackupFile?
    var exportNotice = ""
    /// 恢复结果；nil = 不弹提示。
    var restoreMsg: String?
    /// 恢复前预览确认（113）。
    var restorePreview: String?
    var pendingRestoreText: String?
    var restoring = false

    init(store: AppStore) {
        self.store = store
    }

    // MARK: - 生命周期

    /// 进页：把库里的设置取进副本，并读一次钥匙串状态（钥匙串本身不跟设置走）。
    /// 启动数据还在后台加载时不抢先取默认值，等 isLoading 变 false 后视图会再调一次。
    func load() {
        guard !store.isLoading else { return }
        guard !loaded else { return }
        loaded = true
        draft = store.settings
        baseDraft = store.settings
        if draft.theme != "auto" { lastPick = draft.theme }
        aiKeySaved = !SecretStore.aiKey.isEmpty
        davKeySaved = !SecretStore.webdavPassword.isEmpty
    }

    // MARK: - 外观（即改即存）

    var theme: String { draft.theme }

    var themeName: String {
        if draft.theme == "auto" { return "跟随系统" }
        return Themes.all.first { $0.id == draft.theme }?.name ?? "默认"
    }

    var themePalette: Palette { Themes.of(draft.theme) }

    var autoTheme: Bool { draft.theme == "auto" }

    /// 主题：点色卡即换，无需再按保存。
    func pickTheme(_ id: String) {
        draft.theme = id
        if id != "auto" {
            lastPick = id
            baseDraft.theme = id
        }
        store.settings.theme = id
        store.save()
    }

    func setAutoTheme(_ on: Bool) {
        // 自动主题：回退到最近一次手动选择的主题；没有记录时按当前实际主题取。
        if !on, lastPick == "light", store.settings.theme != "auto" { lastPick = store.settings.theme }
        let v = on ? "auto" : lastPick
        draft.theme = v
        if !on { baseDraft.theme = v }
        store.settings.theme = v
        store.save()
    }

    /// 流动背景 / 减弱动画：改了立刻落库，不等「保存」——它们要马上作用于整屏。
    func setFlowBackground(_ on: Bool) {
        draft.flowBackground = on
        baseDraft.flowBackground = on
        store.settings.flowBackground = on
        store.save()
    }

    func setReduceMotion(_ on: Bool) {
        draft.reduceMotion = on
        baseDraft.reduceMotion = on
        store.settings.reduceMotion = on
        store.save()
    }

    /// 性能模式：改了立刻落库，整屏背景与卡片 / 标签样式马上切换。
    func setPerformanceMode(_ on: Bool) {
        draft.performanceMode = on
        baseDraft.performanceMode = on
        store.settings.performanceMode = on
        store.save()
    }

    func setSearchHistory(_ on: Bool) {
        draft.studySearchHistory = on
        baseDraft.studySearchHistory = on
        store.settings.studySearchHistory = on
        store.save()
    }

    func setAIHistory(_ on: Bool) {
        draft.ai.shareHistory = on
        baseDraft.ai.shareHistory = on
        store.settings.ai.shareHistory = on
        store.save()
    }

    /// 手写板「仅用 Apple Pencil」：改了立刻落库，不等「保存」——做题页要马上按它切换书写方式。
    func setHandPenOnly(_ on: Bool) {
        draft.handPenOnly = on
        baseDraft.handPenOnly = on
        store.settings.handPenOnly = on
        store.save()
    }

    // MARK: - 错题集

    func clearMastered() {
        let n = store.clearMastered()
        store.toast("已清理 " + String(n) + " 条已掌握")
    }

    // MARK: - AI 辅导

    /// 实际请求的 Base URL：没填就用接口格式自带的默认地址。
    var aiBaseShown: String {
        var s = draft.ai.base.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = AIClient.defaultBase(draft.ai.format) }
        return s
    }

    /// API Key 只写钥匙串，输入框保存后立即清空。
    func saveAIKey() {
        let v = aiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if SecretStore.save(v, to: .aiKey) {
            aiKeySaved = !v.isEmpty
            aiMsg = v.isEmpty ? "已清除本机 Key" : "Key 已写入钥匙串"
            aiKeyInput = ""
        } else {
            aiMsg = "写入钥匙串失败，检查设备是否设置了锁屏密码"
        }
    }

    /// 抓模型列表前先落盘，保证请求用的是界面上刚改的配置。
    func fetchModels() {
        guard !aiWorking else { return }
        commitSettings()
        aiWorking = true
        aiMsg = ""
        aiModels = []
        let client = AIClient(cfg: store.settings.ai, key: SecretStore.aiKey)
        Task {
            do {
                let list = try await client.models()
                if list.isEmpty {
                    aiMsg = "模型列表为空：请检查 Base URL / API Key / 接口格式，或直接手动填写模型名"
                    showModels = false
                } else {
                    aiModels = list
                    aiMsg = "拿到 " + String(list.count) + " 个模型，点一个填进去"
                    showModels = true
                }
            } catch {
                aiMsg = "抓取失败：" + error.localizedDescription
                showModels = false
            }
            aiWorking = false
        }
    }

    func pickModel(_ m: String) {
        draft.ai.model = m
        showModels = false
    }

    func testAI() {
        guard !aiWorking else { return }
        commitSettings()
        aiWorking = true
        aiMsg = "正在请求模型…"
        let cfgNow = store.settings.ai
        Task {
            do {
                let client = AIClient(cfg: cfgNow, key: SecretStore.aiKey)
                let reply = try await client.ping()
                aiMsg = "✓ 通了，模型回：" + reply
            } catch {
                aiMsg = "✗ " + error.localizedDescription
            }
            aiWorking = false
        }
    }

    func clearAllChats() {
        store.clearAllChats()
        aiMsg = "已清空全部 AI 对话记录"
    }

    // MARK: - WebDAV 云同步

    /// 同步中：AppStore 自己维护 busy，设置页只读它来出进度条与禁用按钮。
    var working: Bool { store.busy }
    /// 最近一次同步的明细：存在 AppStore 里，切走再回来还在。
    var syncReport: String { store.syncReport }
    var lastUpload: String { store.settings.sync.lastUpload }

    /// 清除密码：检查钥匙串删除结果，失败时保留界面状态与提示（184）。
    func clearDavPassword() {
        if SecretStore.save("", to: .webdavPassword) {
            davKeySaved = false
            davPassInput = ""
            davMsg = "已清除钥匙串中的 WebDAV 密码"
        } else {
            davMsg = "清除密码失败，钥匙串未改动，请重试"
        }
    }

    func runSync(_ kind: String) {
        guard !store.busy else { return }
        guard persistPassword() else { return }
        commitSettings()
        store.syncReport = ""
        Task {
            var out = ""
            if kind == "test" {
                out = await store.syncTest()
            } else if kind == "upload" {
                out = await store.syncUpload()
            } else {
                out = await store.syncDownload()
            }
            store.syncReport = out
            // 上传会写回 lastUpload，同步完把副本对齐到库里那份。
            draft = store.settings
            baseDraft = store.settings
        }
    }

    // MARK: - 保存

    /// 字段级合并：把 [baseDraft → draft] 之间改过的字段写到最新的 store.settings 上，
    /// 保留其他窗口同时修改的字段（174）。
    private static func mergeSettings(base: Settings, edited: Settings, current: Settings) -> Settings {
        var out = current
        if edited.theme != base.theme { out.theme = edited.theme }
        if edited.fontSize != base.fontSize { out.fontSize = edited.fontSize }
        if edited.reduceMotion != base.reduceMotion { out.reduceMotion = edited.reduceMotion }
        if edited.flowBackground != base.flowBackground { out.flowBackground = edited.flowBackground }
        if edited.performanceMode != base.performanceMode { out.performanceMode = edited.performanceMode }
        if edited.studySearchHistory != base.studySearchHistory { out.studySearchHistory = edited.studySearchHistory }
        if edited.handPenOnly != base.handPenOnly { out.handPenOnly = edited.handPenOnly }

        if edited.practice != base.practice { out.practice = edited.practice }
        if edited.exam != base.exam { out.exam = edited.exam }
        if edited.grading != base.grading { out.grading = edited.grading }
        if edited.wrong != base.wrong { out.wrong = edited.wrong }
        if edited.backup != base.backup { out.backup = edited.backup }

        if edited.sync != base.sync {
            if edited.sync.enabled != base.sync.enabled { out.sync.enabled = edited.sync.enabled }
            if edited.sync.provider != base.sync.provider { out.sync.provider = edited.sync.provider }
            if edited.sync.root != base.sync.root { out.sync.root = edited.sync.root }
            if edited.sync.auto != base.sync.auto { out.sync.auto = edited.sync.auto }
            if edited.sync.davBase != base.sync.davBase { out.sync.davBase = edited.sync.davBase }
            if edited.sync.davUser != base.sync.davUser { out.sync.davUser = edited.sync.davUser }
            if edited.sync.davRoot != base.sync.davRoot { out.sync.davRoot = edited.sync.davRoot }
            if edited.sync.davProxy != base.sync.davProxy { out.sync.davProxy = edited.sync.davProxy }
            out.sync.davPass = ""
        }
        if edited.ai != base.ai {
            if edited.ai.format != base.ai.format { out.ai.format = edited.ai.format }
            if edited.ai.base != base.ai.base { out.ai.base = edited.ai.base }
            if edited.ai.model != base.ai.model { out.ai.model = edited.ai.model }
            if edited.ai.temperature != base.ai.temperature { out.ai.temperature = edited.ai.temperature }
            if edited.ai.system != base.ai.system { out.ai.system = edited.ai.system }
            if edited.ai.shareHistory != base.ai.shareHistory { out.ai.shareHistory = edited.ai.shareHistory }
        }
        return out
    }

    /// 只写回设置：AI 自检 / 抓模型前用，保证请求用的是界面上刚改的配置（不动钥匙串）。
    private func commitSettings() {
        let merged = SettingsViewModel.mergeSettings(base: baseDraft, edited: draft, current: store.settings)
        store.settings = merged
        draft = merged
        baseDraft = merged
        store.save()
    }

    /// 写回设置并把密码落到钥匙串：点「保存」和跑同步时用。
    @discardableResult
    func commit() -> Bool {
        guard persistPassword() else { return false }
        commitSettings()
        return true
    }

    func applyDraft() {
        guard commit() else { return }
        // 写盘在后台串行队列：等一轮后核对 saveError，失败不再误报成功（183）。
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            if let err = store.saveError {
                store.toast("设置保存失败：" + err)
            } else {
                store.toast("设置已保存")
            }
        }
    }

    /// 密码只写钥匙串，不写进 settings；写入失败保留输入内容并提示（185）。
    @discardableResult
    private func persistPassword() -> Bool {
        draft.sync.davPass = ""
        let v = davPassInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return true }
        if SecretStore.save(v, to: .webdavPassword) {
            davKeySaved = true
            davPassInput = ""
            davMsg = "WebDAV 密码已写入钥匙串"
            return true
        } else {
            davMsg = "写入钥匙串失败，输入内容已保留，请检查设备锁屏密码"
            return false
        }
    }

    // MARK: - 备份与恢复

    /// 后台编码 JSON 导出，避免主线程构建大文本卡顿（145）。
    func makeExportDoc() async {
        exportNotice = ""
        let text = await store.backupTextAsync()
        exportDoc = BackupFile(text: text)
        // 视图通过 showExport 自行控制；导出结果由 handleExportResult 反馈。
    }

    func handleExportResult(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            exportNotice = "已导出：" + url.lastPathComponent
            store.toast("备份已导出")
        case .failure(let error):
            exportNotice = "导出失败：" + error.localizedDescription
            store.toast("导出失败：" + error.localizedDescription)
        }
    }

    /// 读取备份文件：先预览将覆盖的数据范围，再让用户确认（113）；解码在后台（095）。
    func handleRestore(_ res: Result<[URL], Error>) {
        switch res {
        case .failure(let e):
            restoreMsg = "打开文件失败：" + e.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            Task { @MainActor in
                let text: String? = await Task.detached(priority: .userInitiated) {
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    guard let data = try? Data(contentsOf: url) else { return nil }
                    return Importer.decodeText(data)?.text
                }.value
                guard let text else {
                    restoreMsg = "读不到文件内容，或文件编码无法识别"
                    return
                }
                pendingRestoreText = text
                let preview: String = await Task.detached(priority: .userInitiated) {
                    guard let d = text.data(using: .utf8),
                          let p = try? JSONDecoder().decode(DataPayload.self, from: d) else {
                        return "文件格式不对：不是智阅题库导出的 JSON。"
                    }
                    return "将覆盖当前数据，合并以下内容：\n"
                        + String(p.papers.count) + " 套试卷 / " + String(p.wrong.count) + " 条错题 / "
                        + String(p.records.count) + " 条记录 / " + String(p.chats.count) + " 个 AI 会话 / "
                        + String(p.knowledge.points.count) + " 个知识点 / " + String(p.examPlans.plans.count) + " 个备考计划"
                }.value
                if preview.hasPrefix("文件格式不对") {
                    restoreMsg = preview
                    pendingRestoreText = nil
                } else {
                    restorePreview = preview
                }
            }
        }
    }

    func confirmRestore() {
        guard let text = pendingRestoreText else { return }
        pendingRestoreText = nil
        restorePreview = nil
        restoring = true
        Task { @MainActor in
            let msg = await store.restoreAsync(text)
            restoring = false
            restoreMsg = msg
            draft = store.settings
            baseDraft = store.settings
        }
    }

    func cancelRestore() {
        pendingRestoreText = nil
        restorePreview = nil
    }

    // MARK: - 只读透传

    /// 版本行：读包里的实际版本号，不写死（以前写死过，升级后忘了改就显示旧版本）。
    var versionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        return "原生 " + v + " · 数据格式 v3"
    }

    var loadNotice: String { store.loadNotice }
    var saveError: String? { store.saveError }
}
