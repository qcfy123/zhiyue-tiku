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

    var body: some View {
        NavigationStack {
            Form {
                appearanceSection
                practiceSection
                examSection
                gradingSection
                wrongSection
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
                    loaded = true
                }
            }
            .fileImporter(isPresented: $showRestore,
                          allowedContentTypes: [UTType.json],
                          allowsMultipleSelection: false) { res in
                handleRestore(res)
            }
            .alert("恢复备份", isPresented: Binding(get: { restoreMsg != nil }, set: { if !$0 { restoreMsg = nil } })) {
                Button("好") { restoreMsg = nil }
            } message: {
                Text(restoreMsg ?? "")
            }
        }
    }

    // MARK: 外观

    private var appearanceSection: some View {
        Section("外观与阅读") {
            Picker("主题", selection: $draft.theme) {
                Text("浅色").tag("light")
                Text("深色").tag("dark")
                Text("跟随系统").tag("auto")
            }
            .pickerStyle(.segmented)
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
        }
    }

    // MARK: 错题

    private var wrongSection: some View {
        Section("错题集") {
            Toggle("自动收集错题", isOn: $draft.wrong.autoCollect)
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
                SecureField("密码 / 应用密码", text: $draft.sync.davPass)
                TextField("云端根目录", text: $draft.sync.davRoot)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                TextField("CORS 中转（可选）", text: $draft.sync.davProxy)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                Text("原生版用 URLSession 直连 WebDAV，不需要中转；这一项只为与网页版备份保持一致而保留。坚果云请在「安全选项」里生成应用密码。")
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
            Text("iCloud 容器需要付费开发者账号签名才可用；当前版本用本机 Documents 作为主存储，WebDAV 作为跨设备同步通道，与网页版共用 papers / wrong 同一套云盘目录。")
        }
    }

    // MARK: 数据

    private var dataSection: some View {
        Section("数据与备份") {
            ShareLink(item: store.backupText()) {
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
            HStack {
                Text("版本")
                Spacer()
                Text("原生 1.0 · 数据格式 v2").foregroundColor(.secondary)
            }
            .font(.footnote)
        }
    }

    // MARK: 动作

    private func applyDraft() {
        store.settings = draft
        store.save()
        store.toast("设置已保存")
    }

    private func runSync(_ kind: String) {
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
