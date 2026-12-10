import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var draft = Settings()
    @State private var loaded = false
    @State private var syncMsg = ""
    @State private var working = false
    @State private var showRestore = false
    @State private var restoreMsg: String?
    @State private var aiKeyInput = ""
    @State private var aiKeySaved = false
    @State private var aiMsg = ""
    @State private var aiModels: [String] = []
    @State private var showModels = false
    @State private var aiWorking = false
    @State private var lastPick = "light"
    /// WebDAV 密码：只存钥匙串，输入框是临时的，保存后立即清空。
    @State private var davPassInput = ""
    @State private var davKeySaved = false
    /// 备份导出：点按钮才生成，避免 body 每次刷新都全量编码整库。
    @State private var exportDoc: BackupFile?
    @State private var showExport = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    appearanceGroup
                    practiceGroup
                    examGroup
                    gradingGroup
                    wrongGroup
                    aiGroup
                    syncGroup
                    dataGroup
                }
                .padding(16)
            }
            .pageBG()
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") { applyDraft() }
                }
            }
            .onAppear {
                if !loaded {
                    draft = store.settings
                    aiKeySaved = !AIKeyStore.load().isEmpty
                    davKeySaved = !WebDAVKeyStore.load().isEmpty
                    loaded = true
                }
            }
            .sheet(isPresented: $showModels) {
                NavigationStack {
                    List(aiModels, id: \.self) { m in
                        Button {
                            draft.ai.model = m
                            showModels = false
                        } label: {
                            HStack {
                                Text(m).font(.footnote)
                                Spacer()
                                if draft.ai.model == m { Image(systemName: "checkmark").font(.footnote) }
                            }
                        }
                    }
                    .navigationTitle("选择模型")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            GlassIconButton(system: "xmark") { showModels = false }
                        }
                    }
                }
                .environment(\.flowBG, false)
            }
            .fileImporter(isPresented: $showRestore,
                          allowedContentTypes: [UTType.json],
                          allowsMultipleSelection: false) { res in
                handleRestore(res)
            }
            .fileExporter(isPresented: $showExport,
                          document: exportDoc,
                          contentType: UTType.json,
                          defaultFilename: "智阅题库-备份") { _ in }
            .alert("恢复备份", isPresented: Binding(get: { restoreMsg != nil }, set: { if !$0 { restoreMsg = nil } })) {
                Button("好") { restoreMsg = nil }
            } message: {
                Text(restoreMsg ?? "")
            }
        }
    }

    // MARK: 外观

    private var currentPal: Palette { Themes.of(draft.theme) }

    private var currentThemeName: String {
        if draft.theme == "auto" { return "跟随系统" }
        return Themes.all.first { $0.id == draft.theme }?.name ?? "默认"
    }

    /// 主题：点进二级菜单选色卡，即点即换，无需再按保存。
    private var themeBinding: Binding<String> {
        Binding(get: { draft.theme },
                set: { v in
                    draft.theme = v
                    if v != "auto" { lastPick = v }
                    store.settings.theme = v
                    store.save()
                })
    }

    private var autoThemeBinding: Binding<Bool> {
        Binding(get: { draft.theme == "auto" },
                set: { on in
                    let v = on ? "auto" : lastPick
                    draft.theme = v
                    store.settings.theme = v
                    store.save()
                })
    }

    /// 外观类开关：改了立刻落库，不等「保存」。
    private func liveToggle(_ kp: WritableKeyPath<Settings, Bool>) -> Binding<Bool> {
        Binding(get: { draft[keyPath: kp] },
                set: { v in
                    draft[keyPath: kp] = v
                    store.settings[keyPath: kp] = v
                    store.save()
                })
    }

    /// ⑪ 一级菜单只留一行：圆里填充当前主题色，点进二级菜单切换。
    private var appearanceGroup: some View {
        GlassGroup(title: "外观与阅读") {
            NavigationLink { ThemePickerView(selected: themeBinding) } label: {
                GlassRow(label: "主题") {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(LinearGradient(colors: [currentPal.gradStart, currentPal.gradEnd],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay { Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 1) }
                            .frame(width: 22, height: 22)
                        Text(currentThemeName)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
            }
            GlassToggleRow(label: "跟随系统深浅色", isOn: autoThemeBinding)
            GlassToggleRow(label: "流动背景", isOn: liveToggle(\.flowBackground))
            GlassToggleRow(label: "减弱动画", isOn: liveToggle(\.reduceMotion))
            GlassStepperRow(label: "题目字号", value: $draft.fontSize, range: 12...24, step: 1,
                            divider: false) { String(format: "%.0f", $0) }
        }
    }

    // MARK: 练习

    private var practiceGroup: some View {
        GlassGroup(title: "练习模式") {
            GlassToggleRow(label: "选择后即时判分", isOn: $draft.practice.instantFeedback)
            GlassToggleRow(label: "显示解析", isOn: $draft.practice.showExplanation)
            GlassToggleRow(label: "答错自动进错题集", isOn: $draft.practice.autoCollectWrong)
            GlassToggleRow(label: "随机打乱题目顺序", isOn: $draft.practice.shuffleQuestions)
            GlassToggleRow(label: "随机打乱选项（自动重映射答案）", isOn: $draft.practice.shuffleOptions)
            GlassToggleRow(label: "显示题号抽屉", isOn: $draft.practice.showNav, divider: false)
        }
    }

    // MARK: 考试

    private var examGroup: some View {
        GlassGroup(title: "考试模式") {
            GlassStepperRow(label: "限时", value: $draft.exam.duration, range: 5...240, step: 5) {
                String($0) + " 分钟"
            }
            GlassToggleRow(label: "随机打乱题目顺序", isOn: $draft.exam.shuffleQuestions)
            GlassToggleRow(label: "随机打乱选项（自动重映射答案）", isOn: $draft.exam.shuffleOptions)
            GlassToggleRow(label: "显示题号抽屉", isOn: $draft.exam.showNav)
            GlassToggleRow(label: "交卷前二次确认", isOn: $draft.exam.confirmSubmit)
            GlassToggleRow(label: "倒计时结束自动交卷", isOn: $draft.exam.autoSubmitOnTimeout, divider: false)
        }
    }

    // MARK: 判分

    private var gradingGroup: some View {
        GlassGroup(title: "判分规则") {
            GlassToggleRow(label: "填空题忽略大小写", isOn: $draft.grading.fillIgnoreCase)
            GlassToggleRow(label: "填空题忽略空格", isOn: $draft.grading.fillIgnoreSpace)
            GlassToggleRow(label: "填空题全角转半角", isOn: $draft.grading.fillFullWidth)
            GlassToggleRow(label: "填空题按空给分", isOn: $draft.grading.fillPartialScore)
            GlassToggleRow(label: "填空题宽松匹配（包含即算对）", isOn: $draft.grading.fillLoose)
            GlassToggleRow(label: "多选题漏选给一半分", isOn: $draft.grading.multiPartialScore)
            GlassToggleRow(label: "判断题接受 A / B 作答", isOn: $draft.grading.judgeAcceptAB)
            GlassMenuRow(label: "简答题批改", selection: $draft.grading.shortMode,
                         options: ["auto", "manual"]) { $0 == "auto" ? "关键词自动" : "人工批阅" }
            GlassMenuRow(label: "简答给分方式", selection: $draft.grading.shortGiveMode,
                         options: ["ratio", "threshold"]) { $0 == "ratio" ? "按命中比例" : "达阈值给满分" }
            GlassStepperRow(label: "及格阈值", value: $draft.grading.shortPassRatio, range: 0...100, step: 5) {
                String(format: "%.0f%%", $0)
            }
            GlassMenuRow(label: "关键词拆分", selection: $draft.grading.keywordSplit,
                         options: ["auto", "pipe", "sentence"]) {
                ["auto": "自动", "pipe": "按竖线", "sentence": "按分号/换行"][$0] ?? $0
            }
            GlassToggleRow(label: "填空题 AI 批改", isOn: $draft.grading.aiFill)
            GlassToggleRow(label: "大题 AI 批改", isOn: $draft.grading.aiShort)
            GlassMenuRow(label: "AI 复核范围", selection: $draft.grading.aiReviewMode,
                         options: ["rescue", "always"], divider: false) {
                $0 == "rescue" ? "仅复核判错的题" : "全部交 AI"
            }
        }
    }

    // MARK: 错题

    private var wrongGroup: some View {
        GlassGroup(title: "错题集") {
            GlassToggleRow(label: "自动收集错题", isOn: $draft.wrong.autoCollect)
            GlassToggleRow(label: "同一套卷同题只留一条", isOn: $draft.wrong.dedupe)
            GlassStepperRow(label: "错题上限", value: $draft.wrong.maxItems, range: 100...5000, step: 100) {
                String($0) + " 条"
            }
            GlassActionRow(icon: "sparkles", title: "清理已掌握的错题", divider: false) {
                let n = store.clearMastered()
                store.toast("已清理 " + String(n) + " 条已掌握")
            }
        }
    }

    // MARK: AI 辅导

    private var aiGroup: some View {
        GlassGroup(title: "AI 辅导") {
            GlassMenuRow(label: "接口格式", selection: $draft.ai.format,
                         options: AIClient.formats.map { $0.id }, name: AIClient.formatName)
            GlassBlock {
                GlassFieldBlock(label: "Base URL（留空用默认）", placeholder: "https://…",
                                text: $draft.ai.base, keyboard: .URL, note: "实际请求：" + aiBaseShown)
            }
            GlassBlock {
                VStack(alignment: .leading, spacing: 6) {
                    GlassFieldBlock(label: "模型名", placeholder: "如 gpt-4o-mini", text: $draft.ai.model)
                    GlassSmallButton(title: aiWorking ? "正在请求…" : "抓取模型列表",
                                     icon: "arrow.down.circle", disabled: aiWorking) { fetchModels() }
                }
            }
            GlassBlock {
                VStack(alignment: .leading, spacing: 8) {
                    GlassFieldBlock(label: "API Key（只存本机钥匙串）", placeholder: "sk-…",
                                    text: $aiKeyInput, secure: true)
                    HStack {
                        Text(aiKeySaved ? "Key 状态：已保存" : "Key 状态：未保存")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Spacer()
                        GlassSmallButton(title: "保存") { saveAIKey() }
                    }
                }
            }
            GlassStepperRow(label: "温度", value: $draft.ai.temperature, range: 0...2, step: 0.1) {
                String(format: "%.1f", $0)
            }
            GlassBlock {
                VStack(alignment: .leading, spacing: 6) {
                    Text("人设 / 讲解要求")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    TextEditor(text: $draft.ai.system)
                        .frame(minHeight: 92)
                        .font(.footnote)
                        .scrollContentBackground(.hidden)
                        .glassField(10)
                }
            }
            GlassBlock(divider: !aiMsg.isEmpty) {
                HStack(spacing: 10) {
                    GlassSmallButton(title: "测试一下", icon: "bolt.horizontal.circle",
                                     disabled: aiWorking) { testAI() }
                    GlassSmallButton(title: "清空对话", icon: "trash") {
                        store.clearAllChats()
                        aiMsg = "已清空全部 AI 对话记录"
                    }
                }
            }
            if !aiMsg.isEmpty { GlassNote(text: aiMsg) }
            GlassNote(text: "配好之后，练习判分卡、成绩单的每一题、错题详情里都会出现「AI 讲解」，可以连续追问，聊天记录按题保存在本机（每 60 题滚动淘汰）。打开「判分规则」里的 AI 批改后，填空和大题会先按本地规则判一遍，再交给 AI 复核。Key 只存本机钥匙串，导出备份和云同步都不会带上它；换设备需要重新填一次。")
        }
    }

    private var aiBaseShown: String {
        var s = draft.ai.base.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = AIClient.defaultBase(draft.ai.format) }
        return s
    }

    /// API Key 只写钥匙串，输入框保存后立即清空。
    private func saveAIKey() {
        let v = aiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if AIKeyStore.save(v) {
            aiKeySaved = !v.isEmpty
            aiMsg = v.isEmpty ? "已清除本机 Key" : "Key 已写入钥匙串"
            aiKeyInput = ""
        } else {
            aiMsg = "写入钥匙串失败，检查设备是否设置了锁屏密码"
        }
    }

    // MARK: 同步

    private var syncGroup: some View {
        GlassGroup(title: "WebDAV 云同步") {
            GlassToggleRow(label: "启用云同步", isOn: $draft.sync.enabled)
            GlassMenuRow(label: "方式", selection: $draft.sync.provider,
                         options: ["local", "webdav"], divider: draft.sync.provider != "webdav") {
                $0 == "local" ? "仅本机" : "WebDAV（坚果云等）"
            }
            if draft.sync.provider == "webdav" {
                GlassBlock {
                    VStack(alignment: .leading, spacing: 10) {
                        GlassFieldBlock(label: "服务器地址", placeholder: "如 https://dav.jianguoyun.com/dav",
                                        text: $draft.sync.davBase, keyboard: .URL)
                        GlassFieldBlock(label: "账号", placeholder: "账号", text: $draft.sync.davUser)
                        GlassFieldBlock(label: "密码 / 应用密码（已保存可留空）", placeholder: "密码",
                                        text: $davPassInput, secure: true)
                        HStack {
                            Text(davKeySaved ? "密码状态：已保存（钥匙串）" : "密码状态：未保存")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            Spacer()
                            if davKeySaved {
                                GlassSmallButton(title: "清除密码") {
                                    WebDAVKeyStore.save("")
                                    davKeySaved = false
                                    davPassInput = ""
                                }
                            }
                        }
                        GlassFieldBlock(label: "云端根目录", placeholder: "zhiyue-tiku", text: $draft.sync.davRoot)
                        Text("原生版用系统网络层直连 WebDAV，不受浏览器跨域限制，也不需要中转。坚果云请先在「安全选项 → 添加应用密码」生成一个应用密码填入上面。密码只存系统钥匙串，不进 data.json、不进导出备份。")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
            }
            GlassBlock(divider: working || !syncMsg.isEmpty || !store.settings.sync.lastUpload.isEmpty) {
                HStack(spacing: 8) {
                    ForEach(SyncAction.all) { a in
                        GlassSmallButton(title: a.title, icon: a.icon,
                                         disabled: working || draft.sync.provider != "webdav") { runSync(a.id) }
                    }
                }
            }
            if working {
                GlassBlock(divider: !syncMsg.isEmpty || !store.settings.sync.lastUpload.isEmpty) {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在同步…").font(.footnote).foregroundColor(.secondary)
                    }
                }
            }
            if !syncMsg.isEmpty {
                GlassNote(text: syncMsg, divider: !store.settings.sync.lastUpload.isEmpty)
            }
            if !store.settings.sync.lastUpload.isEmpty {
                GlassNote(text: "上次上传：" + store.settings.sync.lastUpload)
            }
        }
    }

    // MARK: 数据

    private var dataGroup: some View {
        GlassGroup(title: "数据与备份") {
            GlassActionRow(icon: "square.and.arrow.up", title: "导出完整备份（JSON）") {
                exportDoc = BackupFile(text: store.backupText())
                showExport = true
            }
            GlassActionRow(icon: "square.and.arrow.down", title: "从备份文件恢复") { showRestore = true }
            GlassNote(text: "恢复到本机会覆盖当前的题库、错题与记录。手机连电脑时，也可以在「文件」App → 我的 iPhone → 智阅题库 里直接看到 data.json。",
                      divider: true)
            if !store.loadNotice.isEmpty {
                GlassNote(text: store.loadNotice, divider: true, tone: store.pal.warn)
            }
            if let err = store.saveError {
                GlassNote(text: err, divider: true, tone: store.pal.bad)
            }
            GlassValueRow(label: "版本", value: "原生 1.3.0 · 数据格式 v3", divider: false)
        }
    }

    // MARK: 动作

    private func fetchModels() {
        store.settings = draft
        store.save()
        aiWorking = true
        aiMsg = ""
        let client = AIClient(cfg: draft.ai, key: AIKeyStore.load())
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

    private func testAI() {
        store.settings = draft
        store.save()
        aiWorking = true
        aiMsg = "正在请求模型…"
        let client = AIClient(cfg: draft.ai, key: AIKeyStore.load())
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

    /// 密码只写钥匙串，不写进 settings；输入框保存后立即清空。
    private func persistPassword() {
        draft.sync.davPass = ""
        let v = davPassInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        davKeySaved = WebDAVKeyStore.save(v)
        davPassInput = ""
    }

    private func applyDraft() {
        persistPassword()
        store.settings = draft
        store.save()
        store.toast("设置已保存")
    }

    private func runSync(_ kind: String) {
        persistPassword()
        store.settings = draft
        store.save()
        working = true
        syncMsg = ""
        Task {
            var out = ""
            if kind == "test" {
                out = await store.syncTest()
            } else if kind == "upload" {
                out = await store.syncUpload()
            } else {
                out = await store.syncDownload()
            }
            syncMsg = out
            working = false
            draft = store.settings
        }
    }

    private func handleRestore(_ res: Result<[URL], Error>) {
        switch res {
        case .failure(let e):
            restoreMsg = "打开文件失败：" + e.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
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
}

/// 同步按钮组：测试 / 上传 / 下载。
private struct SyncAction: Identifiable {
    let id: String
    let title: String
    let icon: String

    static let all = [
        SyncAction(id: "test", title: "测试", icon: "antenna.radiowaves.left.and.right"),
        SyncAction(id: "upload", title: "上传", icon: "arrow.up.circle"),
        SyncAction(id: "download", title: "下载", icon: "arrow.down.circle")
    ]
}

/// ⑪ 主题二级菜单：圆形色卡网格，点选即切换（立即生效）。
struct ThemePickerView: View {
    @Binding var selected: String
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("点色卡即切换主题，立即生效；「跟随系统」随深浅色自动换。")
                    .font(.caption)
                    .foregroundColor(.secondary)
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(Themes.all) { pal in swatch(pal) }
                }
            }
            .padding(16)
        }
        .pageBG()
        .navigationTitle("主题")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func swatch(_ pal: Palette) -> some View {
        let on = selected == pal.id
        return Button { selected = pal.id } label: {
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    if on {
                        Image(systemName: "checkmark")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(.white)
                            .shadow(color: .black.opacity(0.3), radius: 2)
                    }
                    Circle()
                        .strokeBorder(Color.primary.opacity(on ? 0.55 : 0.12), lineWidth: on ? 2.5 : 1)
                }
                .frame(width: 56, height: 56)
                Text(pal.name)
                    .font(.caption)
                    .foregroundColor(on ? .primary : .secondary)
            }
        }
        .buttonStyle(GlassPressStyle())
    }
}

/// 备份导出用的文件封装：点「导出」时才把整库编码成文本。
struct BackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var text: String

    init(text: String = "{}") {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        if let d = configuration.file.regularFileContents {
            text = String(decoding: d, as: UTF8.self)
        } else {
            text = "{}"
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
