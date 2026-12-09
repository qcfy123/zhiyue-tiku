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
            Form {
                appearanceSection
                practiceSection
                examSection
                gradingSection
                wrongSection
                aiSection
                syncSection
                dataSection
            }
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
                                if draft.ai.model == m {
                                    Image(systemName: "checkmark").font(.footnote)
                                }
                            }
                        }
                    }
                    .navigationTitle("选择模型")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("关闭") { showModels = false }
                        }
                    }
                }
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

    /// ⑪ 一级菜单只留一行：圆里填充当前主题色，点进二级菜单切换。
    private var appearanceSection: some View {
        Section("外观与阅读") {
            NavigationLink {
                ThemePickerView(selected: Binding(
                    get: { draft.theme },
                    set: { v in
                        draft.theme = v
                        if v != "auto" { lastPick = v }
                        store.settings.theme = v   // 即点即换，无需再按保存
                        store.save()
                    }
                ))
            } label: {
                HStack(spacing: 10) {
                    Text("主题")
                    Spacer()
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(colors: [currentPal.gradStart, currentPal.gradEnd],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
                            )
                        Circle()
                            .stroke(Color.primary.opacity(0.15), lineWidth: 1)
                    }
                    .frame(width: 22, height: 22)
                    Text(currentThemeName)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }
            Toggle("跟随系统深浅色", isOn: Binding(
                get: { draft.theme == "auto" },
                set: { on in
                    let v = on ? "auto" : lastPick
                    draft.theme = v
                    store.settings.theme = v
                    store.save()
                }
            ))
            Stepper(value: $draft.fontSize, in: 12...24, step: 1) {
                Text("题目字号 " + String(format: "%.0f", draft.fontSize))
            }
        }
    }

    // MARK: 练习

    private var practiceSection: some View {
        Section("练习模式") {
            Toggle("选择后即时判分", isOn: $draft.practice.instantFeedback)
            Toggle("显示解析", isOn: $draft.practice.showExplanation)
            Toggle("答错自动进错题集", isOn: $draft.practice.autoCollectWrong)
            Toggle("随机打乱题目顺序", isOn: $draft.practice.shuffleQuestions)
            Toggle("随机打乱选项（自动重映射答案）", isOn: $draft.practice.shuffleOptions)
            Toggle("显示题号抽屉", isOn: $draft.practice.showNav)
        }
    }

    // MARK: 考试

    private var examSection: some View {
        Section("考试模式") {
            Stepper(value: $draft.exam.duration, in: 5...240, step: 5) {
                Text("限时 " + String(draft.exam.duration) + " 分钟")
            }
            Toggle("随机打乱题目顺序", isOn: $draft.exam.shuffleQuestions)
            Toggle("随机打乱选项（自动重映射答案）", isOn: $draft.exam.shuffleOptions)
            Toggle("显示题号抽屉", isOn: $draft.exam.showNav)
            Toggle("交卷前二次确认", isOn: $draft.exam.confirmSubmit)
            Toggle("倒计时结束自动交卷", isOn: $draft.exam.autoSubmitOnTimeout)
        }
    }

    // MARK: 判分

    private var gradingSection: some View {
        Section("判分规则") {
            Toggle("填空题忽略大小写", isOn: $draft.grading.fillIgnoreCase)
            Toggle("填空题忽略空格", isOn: $draft.grading.fillIgnoreSpace)
            Toggle("填空题全角转半角", isOn: $draft.grading.fillFullWidth)
            Toggle("填空题按空给分", isOn: $draft.grading.fillPartialScore)
            Toggle("填空题宽松匹配（包含即算对）", isOn: $draft.grading.fillLoose)
            Toggle("多选题漏选给一半分", isOn: $draft.grading.multiPartialScore)
            Toggle("判断题接受 A / B 作答", isOn: $draft.grading.judgeAcceptAB)
            Picker("简答题批改", selection: $draft.grading.shortMode) {
                Text("关键词自动").tag("auto")
                Text("人工批阅").tag("manual")
            }
            Picker("简答给分方式", selection: $draft.grading.shortGiveMode) {
                Text("按命中比例").tag("ratio")
                Text("达阈值给满分").tag("threshold")
            }
            Stepper(value: $draft.grading.shortPassRatio, in: 0...100, step: 5) {
                Text("及格阈值 " + String(format: "%.0f", draft.grading.shortPassRatio) + "%")
            }
            Picker("关键词拆分", selection: $draft.grading.keywordSplit) {
                Text("自动").tag("auto")
                Text("按竖线").tag("pipe")
                Text("按分号/换行").tag("sentence")
            }
            Toggle("填空题 AI 批改", isOn: $draft.grading.aiFill)
            Toggle("大题 AI 批改", isOn: $draft.grading.aiShort)
            Picker("AI 复核范围", selection: $draft.grading.aiReviewMode) {
                Text("仅复核判错的题").tag("rescue")
                Text("全部交 AI").tag("always")
            }
        }
    }

    // MARK: 错题

    private var wrongSection: some View {
        Section("错题集") {
            Toggle("自动收集错题", isOn: $draft.wrong.autoCollect)
            Toggle("同一套卷同题只留一条", isOn: $draft.wrong.dedupe)
            Stepper(value: $draft.wrong.maxItems, in: 100...5000, step: 100) {
                Text("上限 " + String(draft.wrong.maxItems) + " 条")
            }
            Button {
                let n = store.clearMastered()
                store.toast("已清理 " + String(n) + " 条已掌握")
            } label: {
                Label("清理已掌握的错题", systemImage: "sparkles")
            }
        }
    }

    // MARK: AI 辅导

    private var aiSection: some View {
        Section {
            Picker("接口格式", selection: $draft.ai.format) {
                ForEach(Array(AIClient.formats.enumerated()), id: \.offset) { pair in
                    Text(pair.element.name).tag(pair.element.id)
                }
            }
            TextField("Base URL（留空用默认）", text: $draft.ai.base)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .keyboardType(.URL)
            Text("实际请求：" + aiBaseShown)
                .font(.caption2)
                .foregroundColor(.secondary)
            TextField("模型名，如 gpt-4o-mini", text: $draft.ai.model)
                .autocapitalization(.none)
                .disableAutocorrection(true)
            Button {
                fetchModels()
            } label: {
                Label(aiWorking ? "正在请求…" : "抓取模型列表", systemImage: "arrow.down.circle")
            }
            .disabled(aiWorking)
            HStack {
                SecureField("API Key（只存本机钥匙串）", text: $aiKeyInput)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                Button("保存") {
                    let v = aiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    let ok = AIKeyStore.save(v)
                    if ok {
                        aiKeySaved = !v.isEmpty
                        aiMsg = v.isEmpty ? "已清除本机 Key" : "Key 已写入钥匙串"
                        aiKeyInput = ""
                    } else {
                        aiMsg = "写入钥匙串失败，检查设备是否设置了锁屏密码"
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Text(aiKeySaved ? "Key 状态：已保存" : "Key 状态：未保存")
                .font(.caption2)
                .foregroundColor(.secondary)
            Stepper(value: $draft.ai.temperature, in: 0...2, step: 0.1) {
                Text("温度 " + String(format: "%.1f", draft.ai.temperature))
            }
            Text("人设 / 讲解要求")
                .font(.caption)
                .foregroundColor(.secondary)
            TextEditor(text: $draft.ai.system)
                .frame(minHeight: 92)
                .font(.footnote)
            Button {
                testAI()
            } label: {
                Label("测试一下", systemImage: "bolt.horizontal.circle")
            }
            .disabled(aiWorking)
            Button(role: .destructive) {
                store.clearAllChats()
                aiMsg = "已清空全部 AI 对话记录"
            } label: {
                Label("清空 AI 对话记录", systemImage: "trash")
            }
            if !aiMsg.isEmpty {
                Text(aiMsg).font(.caption).foregroundColor(.secondary)
            }
        } header: {
            Text("AI 辅导")
        } footer: {
            Text("配好之后，练习判分卡、成绩单的每一题、错题详情里都会出现「AI 讲解」，可以连续追问，聊天记录按题保存在本机（每 60 题滚动淘汰）。打开「判分规则」里的 AI 批改后，填空和大题会先按本地规则判一遍，再交给 AI 复核。Key 只存本机钥匙串，导出备份和云同步都不会带上它；换设备需要重新填一次。")
        }
    }

    private var aiBaseShown: String {
        var s = draft.ai.base.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { s = AIClient.defaultBase(draft.ai.format) }
        return s
    }

    // MARK: 同步

    private var syncSection: some View {
        Section {
            Toggle("启用云同步", isOn: $draft.sync.enabled)
            Picker("方式", selection: $draft.sync.provider) {
                Text("仅本机").tag("local")
                Text("WebDAV（坚果云等）").tag("webdav")
            }
            if draft.sync.provider == "webdav" {
                TextField("服务器地址，如 https://dav.jianguoyun.com/dav", text: $draft.sync.davBase)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                TextField("账号", text: $draft.sync.davUser)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                SecureField("密码 / 应用密码（已保存可留空）", text: $davPassInput)
                HStack {
                    Text(davKeySaved ? "密码状态：已保存（钥匙串）" : "密码状态：未保存")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Spacer()
                    if davKeySaved {
                        Button("清除密码") {
                            WebDAVKeyStore.save("")
                            davKeySaved = false
                            davPassInput = ""
                        }
                        .font(.caption2)
                    }
                }
                TextField("云端根目录", text: $draft.sync.davRoot)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                Text("原生版用系统网络层直连 WebDAV，不受浏览器跨域限制，也不需要中转。坚果云请先在「安全选项 → 添加应用密码」生成一个应用密码填入上面。密码只存系统钥匙串，不进 data.json、不进导出备份。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            HStack(spacing: 10) {
                Button {
                    runSync("test")
                } label: {
                    Label("测试连接", systemImage: "antenna.radiowaves.left.and.right")
                }
                .disabled(working || draft.sync.provider != "webdav")
                Button {
                    runSync("upload")
                } label: {
                    Label("上传", systemImage: "arrow.up.circle")
                }
                .disabled(working || draft.sync.provider != "webdav")
                Button {
                    runSync("download")
                } label: {
                    Label("下载", systemImage: "arrow.down.circle")
                }
                .disabled(working || draft.sync.provider != "webdav")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            if working {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在同步…").font(.footnote).foregroundColor(.secondary)
                }
            }
            if !syncMsg.isEmpty {
                Text(syncMsg)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            if !store.settings.sync.lastUpload.isEmpty {
                Text("上次上传：" + store.settings.sync.lastUpload)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        } header: {
            Text("WebDAV 云同步")
        } footer: {
            Text("iCloud 容器需要付费开发者账号签名才可用；当前版本用本机 Documents 作为主存储，WebDAV 作为跨设备同步通道，与网页版共用 papers / wrong 同一套云盘目录，另加一个 records/ 目录同步成绩记录。")
        }
    }

    // MARK: 数据

    private var dataSection: some View {
        Section("数据与备份") {
            Button {
                exportDoc = BackupFile(text: store.backupText())
                showExport = true
            } label: {
                Label("导出完整备份（JSON）", systemImage: "square.and.arrow.up")
            }
            Button {
                showRestore = true
            } label: {
                Label("从备份文件恢复", systemImage: "square.and.arrow.down")
            }
            Text("恢复到本机会覆盖当前的题库、错题与记录。手机连电脑时，也可以在「文件」App → 我的 iPhone → 智阅题库 里直接看到 data.json。")
                .font(.caption)
                .foregroundColor(.secondary)
            if !store.loadNotice.isEmpty {
                Text(store.loadNotice)
                    .font(.caption)
                    .foregroundColor(store.pal.warn)
            }
            if let err = store.saveError {
                Text(err)
                    .font(.caption)
                    .foregroundColor(store.pal.bad)
            }
            HStack {
                Text("版本")
                Spacer()
                Text("原生 1.1.4 · 数据格式 v3").foregroundColor(.secondary)
            }
            .font(.footnote)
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
                    ForEach(Themes.all) { pal in
                        Button {
                            selected = pal.id
                        } label: {
                            VStack(spacing: 8) {
                                ZStack {
                                    Circle()
                                        .fill(
                                            LinearGradient(colors: [pal.gradStart, pal.gradEnd],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                                        )
                                        .frame(width: 56, height: 56)
                                    if selected == pal.id {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 18, weight: .bold))
                                            .foregroundColor(.white)
                                            .shadow(color: .black.opacity(0.3), radius: 2)
                                    }
                                    Circle()
                                        .stroke(selected == pal.id
                                                ? Color.primary.opacity(0.55)
                                                : Color.primary.opacity(0.12),
                                                lineWidth: selected == pal.id ? 2.5 : 1)
                                        .frame(width: 56, height: 56)
                                }
                                Text(pal.name)
                                    .font(.caption)
                                    .foregroundColor(selected == pal.id ? .primary : .secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
        .pageBG()
        .navigationTitle("主题")
        .navigationBarTitleDisplayMode(.inline)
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
