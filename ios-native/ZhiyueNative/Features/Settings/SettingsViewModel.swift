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

    /// 编辑中的设置：点「保存」才整份写回 AppStore；外观类开关即改即存。
    var draft = Settings()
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

    // MARK: - 备份

    /// 备份导出：点按钮才生成，避免 body 每次刷新都全量编码整库。
    var exportDoc: BackupFile?
    /// 恢复结果；nil = 不弹提示。
    var restoreMsg: String?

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
        if id != "auto" { lastPick = id }
        store.settings.theme = id
        store.save()
    }

    func setAutoTheme(_ on: Bool) {
        let v = on ? "auto" : lastPick
        draft.theme = v
        store.settings.theme = v
        store.save()
    }

    /// 流动背景 / 减弱动画：改了立刻落库，不等「保存」——它们要马上作用于整屏。
    func setFlowBackground(_ on: Bool) {
        draft.flowBackground = on
        store.settings.flowBackground = on
        store.save()
    }

    func setReduceMotion(_ on: Bool) {
        draft.reduceMotion = on
        store.settings.reduceMotion = on
        store.save()
    }

    /// 性能模式：改了立刻落库，整屏背景与卡片 / 标签样式马上切换。
    func setPerformanceMode(_ on: Bool) {
        draft.performanceMode = on
        store.settings.performanceMode = on
        store.save()
    }

    func setSearchHistory(_ on: Bool) {
        draft.studySearchHistory = on
        store.settings.studySearchHistory = on
        store.save()
    }

    func setAIHistory(_ on: Bool) {
        draft.ai.shareHistory = on
        store.settings.ai.shareHistory = on
        store.save()
    }

    /// 手写板「仅用 Apple Pencil」：改了立刻落库，不等「保存」——做题页要马上按它切换书写方式。
    func setHandPenOnly(_ on: Bool) {
        draft.handPenOnly = on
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
        commitSettings()
        aiWorking = true
        aiMsg = ""
        let client = AIClient(cfg: draft.ai, key: SecretStore.aiKey)
        Task {
            do {
                let list = try await client.models()
                aiModels = list
                aiMsg = "拿到 " + String(list.count) + " 个模型，点一个填进去"
                showModels = true
            } catch {
                aiMsg = "抓取失败：" + error.localizedDescription
            }
            aiWorking = false
        }
    }

    func pickModel(_ m: String) {
        draft.ai.model = m
        showModels = false
    }

    func testAI() {
        commitSettings()
        aiWorking = true
        aiMsg = "正在请求模型…"
        let client = AIClient(cfg: draft.ai, key: SecretStore.aiKey)
        Task {
            do {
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

    func clearDavPassword() {
        SecretStore.save("", to: .webdavPassword)
        davKeySaved = false
        davPassInput = ""
    }

    func runSync(_ kind: String) {
        commit()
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
        }
    }

    // MARK: - 保存

    /// 只写回设置：AI 自检 / 抓模型前用，保证请求用的是界面上刚改的配置（不动钥匙串）。
    private func commitSettings() {
        store.settings = draft
        store.save()
    }

    /// 写回设置并把密码落到钥匙串：点「保存」和跑同步时用。
    func commit() {
        persistPassword()
        commitSettings()
    }

    func applyDraft() {
        commit()
        store.toast("设置已保存")
    }

    /// 密码只写钥匙串，不写进 settings；输入框保存后立即清空。
    private func persistPassword() {
        draft.sync.davPass = ""
        let v = davPassInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        davKeySaved = SecretStore.save(v, to: .webdavPassword)
        davPassInput = ""
    }

    // MARK: - 备份与恢复

    func makeExportDoc() {
        exportDoc = BackupFile(text: store.backupText())
    }

    func handleRestore(_ res: Result<[URL], Error>) {
        switch res {
        case .failure(let e):
            restoreMsg = "打开文件失败：" + e.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            // 沙箱外文件要显式申请访问权，用完立刻归还。
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else {
                restoreMsg = "读不到文件内容，或文件不是 UTF-8"
                return
            }
            restoreMsg = store.restore(text)
            draft = store.settings
        }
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
