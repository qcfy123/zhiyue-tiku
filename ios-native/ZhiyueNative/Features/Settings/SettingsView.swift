//
//  SettingsView.swift
//  智阅题库 · 设置
//
//  视图只负责摆放与绑定：设置副本、钥匙串状态、AI / 同步 / 备份动作全在 SettingsViewModel。
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        SettingsPage(store: store)
    }
}

/// 设置页主体。store 来自环境、只能在 body 里拿到，由这一层把 store 交给 ViewModel；
/// @State 只认首次的初始值，视图结构体重建也不会丢掉正在编辑的设置副本。
private struct SettingsPage: View {
    @State private var vm: SettingsViewModel
    private let store: AppStore
    @Environment(\.pal) private var pal
    /// 文件选择 / 导出面板：纯呈现状态，留在视图里。
    @State private var showRestore = false
    @State private var showExport = false
    @State private var confirmClearChats = false
    @State private var confirmClearMastered = false

    @MainActor
    init(store: AppStore) {
        self.store = store
        _vm = State(initialValue: SettingsViewModel(store: store))
    }

    var body: some View {
        @Bindable var vm = vm
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    studyGroup
                    systemGroup
                    appearanceGroup
                    practiceGroup
                    examGroup
                    handGroup
                    gradingGroup
                    wrongGroup
                    aiGroup
                    syncGroup
                    dataGroup
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                // 标签栏浮在页面上：末尾垫出空位，滚到底时「版本」一行不会被标签栏盖住。
                .padding(.bottom, TabBarMetrics.scrollClearance)
            }
            .pageBG()
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") { vm.applyDraft() }
                }
            }
            .onAppear { vm.load() }
            .onChange(of: store.isLoading) { _, loading in
                if !loading { vm.load() }
            }
            .sheet(isPresented: $vm.showModels) { modelsSheet }
            .fileImporter(isPresented: $showRestore,
                          allowedContentTypes: [UTType.json],
                          allowsMultipleSelection: false) { res in
                vm.handleRestore(res)
            }
            .fileExporter(isPresented: $showExport,
                          document: vm.exportDoc,
                          contentType: UTType.json,
                          defaultFilename: "智阅题库-备份") { result in
                vm.handleExportResult(result)
            }
            .alert("确认恢复这份 JSON 备份？", isPresented: Binding(get: { vm.restorePreview != nil },
                                                             set: { if !$0 { vm.cancelRestore() } })) {
                Button("覆盖恢复", role: .destructive) { vm.confirmRestore() }
                Button("取消", role: .cancel) { vm.cancelRestore() }
            } message: {
                Text(vm.restorePreview ?? "")
            }
            .confirmationDialog("清空全部 AI 对话记录？", isPresented: $confirmClearChats, titleVisibility: .visible) {
                Button("清空全部", role: .destructive) { vm.clearAllChats() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会删除所有题目的 AI 讲解与自由会话历史，题目与作答不受影响，删除后无法恢复。")
            }
            .confirmationDialog("清理全部已掌握错题？", isPresented: $confirmClearMastered, titleVisibility: .visible) {
                Button("清理", role: .destructive) { vm.clearMastered() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将删除所有已标记为掌握的错题记录，操作不可恢复。")
            }
        }
    }

    // MARK: - 弹层

    /// 抓到的模型列表：点一个填进「模型名」。
    private var modelsSheet: some View {
        NavigationStack {
            Group {
                if vm.aiModels.isEmpty {
                    GlassEmptyState(icon: "tray", title: "模型列表为空",
                                    hint: "请检查 Base URL、API Key 与接口格式后重试，或关闭本页直接手动填写模型名",
                                    actionTitle: "关闭") { vm.showModels = false }
                        .padding(16)
                } else {
                    List(vm.aiModels, id: \.self) { m in
                        Button {
                            vm.pickModel(m)
                        } label: {
                            HStack {
                                Text(m).font(.footnote)
                                Spacer()
                                if vm.draft.ai.model == m { Image(systemName: "checkmark").font(.footnote) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    GlassIconButton(system: "xmark", inToolbar: true) { vm.showModels = false }
                }
            }
        }
        .environment(\.flowBG, false)
    }

    /// 恢复结果有内容才弹提示。
    private var restoreAlert: Binding<Bool> {
        Binding(get: { vm.restoreMsg != nil }, set: { if !$0 { vm.restoreMsg = nil } })
    }

    // MARK: - 学习

    private var studyGroup: some View {
        GlassGroup(title: "学习与复习") {
            NavigationLink {
                DailyPlanView()
            } label: {
                GlassRow(label: "每日学习计划") {
                    HStack(spacing: 6) {
                        Text("目标 " + String(store.study.dailyPlan.dailyQuestionTarget) + " 题 / 天")
                            .font(.footnote).foregroundColor(.secondary)
                        Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
                    }
                }
            }
            GlassToggleRow(label: "保存最近搜索",
                           isOn: Binding(get: { vm.draft.studySearchHistory },
                                         set: { vm.setSearchHistory($0) }),
                           divider: false)
        }
    }

    // MARK: - 数据与系统

    private var systemGroup: some View {
        GlassGroup(title: "数据、备考与系统") {
            NavigationLink { BackupView() } label: {
                GlassRow(label: "完整备份与图片资源") {
                    Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
                }
            }
            NavigationLink { DataCheckView() } label: {
                GlassRow(label: "数据检查与题目去重") {
                    Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
                }
            }
            NavigationLink { ExamPlanListView() } label: {
                GlassRow(label: "考试与备考计划") {
                    Text(String(store.examPlans.plans.count) + " 个")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            NavigationLink { KnowledgeListView() } label: {
                GlassRow(label: "知识点管理") {
                    Text(String(store.activeKnowledgePoints().count) + " 个")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            NavigationLink { NotificationSettingsView() } label: {
                GlassRow(label: "学习提醒（本地通知）") {
                    Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary)
                }
            }
            GlassToggleRow(label: "AI 错题分析发送历史作答摘要",
                           isOn: Binding(get: { vm.draft.ai.shareHistory },
                                         set: { vm.setAIHistory($0) }),
                           divider: false)
        }
    }

    // MARK: - 外观

    /// 一级菜单只留一行：圆里填充当前主题色，点进二级菜单切换。
    private var appearanceGroup: some View {
        GlassGroup(title: "外观与阅读") {
            NavigationLink {
                ThemePickerView(selected: Binding(get: { vm.theme }, set: { vm.pickTheme($0) }))
            } label: {
                GlassRow(label: "主题") {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(LinearGradient(colors: [vm.themePalette.gradStart, vm.themePalette.gradEnd],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay { Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 1) }
                            .frame(width: 22, height: 22)
                        Text(vm.themeName)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
            }
            GlassToggleRow(label: "跟随系统深浅色",
                           isOn: Binding(get: { vm.autoTheme }, set: { vm.setAutoTheme($0) }))
            GlassToggleRow(label: "流动背景",
                           isOn: Binding(get: { vm.draft.flowBackground }, set: { vm.setFlowBackground($0) }))
            GlassToggleRow(label: "减弱动画",
                           isOn: Binding(get: { vm.draft.reduceMotion }, set: { vm.setReduceMotion($0) }))
            GlassToggleRow(label: "性能模式（静态背景 + 轻量卡片 / 标签）",
                           isOn: Binding(get: { vm.draft.performanceMode }, set: { vm.setPerformanceMode($0) }))
            GlassStepperRow(label: "题目字号", value: $vm.draft.fontSize, range: 12...24, step: 1,
                            divider: false) { String(format: "%.0f", $0) }
        }
    }

    // MARK: - 练习

    private var practiceGroup: some View {
        GlassGroup(title: "练习模式") {
            GlassToggleRow(label: "选择后即时判分", isOn: $vm.draft.practice.instantFeedback)
            GlassToggleRow(label: "显示解析", isOn: $vm.draft.practice.showExplanation)
            GlassToggleRow(label: "答错自动进错题集", isOn: $vm.draft.practice.autoCollectWrong)
            GlassToggleRow(label: "随机打乱题目顺序", isOn: $vm.draft.practice.shuffleQuestions)
            GlassToggleRow(label: "随机打乱选项（自动重映射答案）", isOn: $vm.draft.practice.shuffleOptions)
            GlassToggleRow(label: "显示题号抽屉", isOn: $vm.draft.practice.showNav, divider: false)
        }
    }

    // MARK: - 考试

    private var examGroup: some View {
        GlassGroup(title: "考试模式") {
            GlassStepperRow(label: "限时", value: $vm.draft.exam.duration, range: 5...240, step: 5) {
                String($0) + " 分钟"
            }
            GlassToggleRow(label: "随机打乱题目顺序", isOn: $vm.draft.exam.shuffleQuestions)
            GlassToggleRow(label: "随机打乱选项（自动重映射答案）", isOn: $vm.draft.exam.shuffleOptions)
            GlassToggleRow(label: "显示题号抽屉", isOn: $vm.draft.exam.showNav)
            GlassToggleRow(label: "交卷前二次确认", isOn: $vm.draft.exam.confirmSubmit)
            GlassToggleRow(label: "倒计时结束自动交卷", isOn: $vm.draft.exam.autoSubmitOnTimeout, divider: false)
        }
    }

    // MARK: - 手写

    private var handGroup: some View {
        GlassGroup(title: "手写板") {
            GlassToggleRow(label: "仅用 Apple Pencil 书写（手指滑动平移画布）",
                           isOn: Binding(get: { vm.draft.handPenOnly }, set: { vm.setHandPenOnly($0) }),
                           divider: false)
        }
    }

    // MARK: - 判分

    private var gradingGroup: some View {
        GlassGroup(title: "判分规则") {
            // 判分规则有 14 行，超过 ViewBuilder 单块 10 个子视图的上限：
            // 拆成两个 Group。Group 没有自己的布局，渲染结果与直接平铺完全一致。
            Group {
                GlassToggleRow(label: "填空题忽略大小写", isOn: $vm.draft.grading.fillIgnoreCase)
                GlassToggleRow(label: "填空题忽略空格", isOn: $vm.draft.grading.fillIgnoreSpace)
                GlassToggleRow(label: "填空题全角转半角", isOn: $vm.draft.grading.fillFullWidth)
                GlassToggleRow(label: "填空题按空给分", isOn: $vm.draft.grading.fillPartialScore)
                GlassToggleRow(label: "填空题宽松匹配（包含即算对）", isOn: $vm.draft.grading.fillLoose)
                GlassToggleRow(label: "多选题漏选给一半分", isOn: $vm.draft.grading.multiPartialScore)
                GlassToggleRow(label: "判断题接受 A / B 作答", isOn: $vm.draft.grading.judgeAcceptAB)
                GlassMenuRow(label: "简答题批改", selection: $vm.draft.grading.shortMode,
                             options: ["auto", "manual"]) { $0 == "auto" ? "关键词自动" : "人工批阅" }
                GlassMenuRow(label: "简答给分方式", selection: $vm.draft.grading.shortGiveMode,
                             options: ["ratio", "threshold"]) { $0 == "ratio" ? "按命中比例" : "达阈值给满分" }
                GlassStepperRow(label: "及格阈值", value: $vm.draft.grading.shortPassRatio,
                                range: 0...100, step: 5) {
                    String(format: "%.0f%%", $0)
                }
            }
            Group {
                GlassMenuRow(label: "关键词拆分", selection: $vm.draft.grading.keywordSplit,
                             options: ["auto", "pipe", "sentence"]) {
                    ["auto": "自动", "pipe": "按竖线", "sentence": "按分号/换行"][$0] ?? $0
                }
                GlassToggleRow(label: "填空题 AI 批改", isOn: $vm.draft.grading.aiFill)
                GlassToggleRow(label: "大题 AI 批改", isOn: $vm.draft.grading.aiShort)
                GlassMenuRow(label: "AI 复核范围", selection: $vm.draft.grading.aiReviewMode,
                             options: ["rescue", "always"], divider: false) {
                    $0 == "rescue" ? "仅复核判错的题" : "全部交 AI"
                }
            }
        }
    }

    // MARK: - 错题

    private var wrongGroup: some View {
        GlassGroup(title: "错题集") {
            GlassToggleRow(label: "自动收集错题", isOn: $vm.draft.wrong.autoCollect)
            GlassToggleRow(label: "同一套卷同题只留一条", isOn: $vm.draft.wrong.dedupe)
            GlassStepperRow(label: "错题上限", value: $vm.draft.wrong.maxItems, range: 100...5000, step: 100) {
                String($0) + " 条"
            }
            GlassActionRow(icon: "sparkles", title: "清理已掌握的错题", divider: false) {
                confirmClearMastered = true
            }
        }
    }

    // MARK: - AI 辅导

    private var aiGroup: some View {
        GlassGroup(title: "AI 辅导") {
            Group {
                GlassMenuRow(label: "接口格式", selection: $vm.draft.ai.format,
                             options: AIClient.formats.map { $0.id }, name: AIClient.formatName)
                GlassBlock {
                    GlassFieldBlock(label: "Base URL（留空用默认）", placeholder: "https://…",
                                    text: $vm.draft.ai.base, keyboard: .URL, note: "实际请求：" + vm.aiBaseShown)
                }
                if let warn = NetSafety.httpWarning(vm.draft.ai.base) {
                    GlassNote(text: warn, tone: pal.warn)
                }
                GlassBlock {
                    VStack(alignment: .leading, spacing: 6) {
                        GlassFieldBlock(label: "模型名", placeholder: "如 gpt-4o-mini", text: $vm.draft.ai.model)
                        GlassSmallButton(title: vm.aiWorking ? "正在请求…" : "抓取模型列表",
                                         icon: "arrow.down.circle", disabled: vm.aiWorking) { vm.fetchModels() }
                    }
                }
                GlassBlock {
                    VStack(alignment: .leading, spacing: 8) {
                        GlassFieldBlock(label: "API Key（只存本机钥匙串）", placeholder: "sk-…",
                                        text: $vm.aiKeyInput, secure: true)
                        HStack {
                            Text(vm.aiKeySaved ? "Key 状态：已保存" : "Key 状态：未保存")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            Spacer()
                            GlassSmallButton(title: "保存", disabled: vm.aiWorking) { vm.saveAIKey() }
                        }
                    }
                }
                GlassStepperRow(label: "温度", value: $vm.draft.ai.temperature, range: 0...2, step: 0.1) {
                    String(format: "%.1f", $0)
                }
                GlassBlock {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("人设 / 讲解要求")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextEditor(text: $vm.draft.ai.system)
                            .frame(minHeight: 92)
                            .font(.footnote)
                            .scrollContentBackground(.hidden)
                            .glassField(10)
                    }
                }
            }
            .disabled(vm.aiWorking)
            GlassBlock(divider: !vm.aiMsg.isEmpty) {
                HStack(spacing: 10) {
                    GlassSmallButton(title: "测试一下", icon: "bolt.horizontal.circle",
                                     disabled: vm.aiWorking) { vm.testAI() }
                    GlassSmallButton(title: "清空对话", icon: "trash", disabled: vm.aiWorking) { confirmClearChats = true }
                }
            }
            if !vm.aiMsg.isEmpty { GlassNote(text: vm.aiMsg) }
            GlassNote(text: "配好之后，练习判分卡、成绩单的每一题、错题详情里都会出现「AI 讲解」，可以连续追问，聊天记录按题保存在本机（每 60 题滚动淘汰）。打开「判分规则」里的 AI 批改后，填空和大题会先按本地规则判一遍，再交给 AI 复核。Key 只存本机钥匙串，导出备份和云同步都不会带上它；换设备需要重新填一次。")
        }
    }

    // MARK: - 同步

    private var syncGroup: some View {
        GlassGroup(title: "WebDAV 云同步") {
            Group {
                GlassToggleRow(label: "启用云同步", isOn: $vm.draft.sync.enabled)
                GlassMenuRow(label: "方式", selection: $vm.draft.sync.provider,
                             options: ["local", "webdav"], divider: vm.draft.sync.provider != "webdav") {
                    $0 == "local" ? "仅本机" : "WebDAV（坚果云等）"
                }
            }
            .disabled(vm.working)
            if vm.draft.sync.provider == "webdav" {
                GlassBlock {
                    VStack(alignment: .leading, spacing: 10) {
                        GlassFieldBlock(label: "服务器地址", placeholder: "如 https://dav.jianguoyun.com/dav",
                                        text: $vm.draft.sync.davBase, keyboard: .URL)
                        if let warn = NetSafety.httpWarning(vm.draft.sync.davBase) {
                            GlassNote(text: warn, tone: pal.warn)
                        }
                        GlassFieldBlock(label: "账号", placeholder: "账号", text: $vm.draft.sync.davUser)
                        GlassFieldBlock(label: "密码 / 应用密码（已保存可留空）", placeholder: "密码",
                                        text: $vm.davPassInput, secure: true)
                        HStack {
                            Text(vm.davKeySaved ? "密码状态：已保存（钥匙串）" : "密码状态：未保存")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            Spacer()
                            if vm.davKeySaved {
                                GlassSmallButton(title: "清除密码") { vm.clearDavPassword() }
                            }
                        }
                        GlassFieldBlock(label: "云端根目录", placeholder: "zhiyue-tiku", text: $vm.draft.sync.davRoot)
                        if !vm.davMsg.isEmpty {
                            Text(vm.davMsg).font(.caption2).foregroundColor(pal.warn)
                        }
                        Text("原生版用系统网络层直连 WebDAV，不受浏览器跨域限制，也不需要中转。坚果云请先在「安全选项 → 添加应用密码」生成一个应用密码填入上面。密码只存系统钥匙串，不进 data.json、不进导出备份。")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                .disabled(vm.working)
            }
            GlassBlock(divider: vm.working || !vm.syncReport.isEmpty || !vm.lastUpload.isEmpty) {
                HStack(spacing: 8) {
                    ForEach(SyncAction.all) { a in
                        GlassSmallButton(title: a.title, icon: a.icon,
                                         disabled: vm.working || vm.draft.sync.provider != "webdav") {
                            vm.runSync(a.id)
                        }
                    }
                }
            }
            if vm.working {
                GlassBlock(divider: !vm.syncReport.isEmpty || !vm.lastUpload.isEmpty) {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在同步…").font(.footnote).foregroundColor(.secondary)
                    }
                }
            }
            if !vm.syncReport.isEmpty {
                GlassNote(text: vm.syncReport, divider: !vm.lastUpload.isEmpty)
            }
            if !vm.lastUpload.isEmpty {
                GlassNote(text: "上次上传：" + vm.lastUpload)
            }
        }
    }

    // MARK: - 数据

    private var dataGroup: some View {
        GlassGroup(title: "数据与备份") {
            GlassActionRow(icon: "square.and.arrow.up", title: "导出完整备份（JSON）") {
                Task { @MainActor in
                    await vm.makeExportDoc()
                    showExport = true
                }
            }
            GlassActionRow(icon: "square.and.arrow.down", title: "从备份文件恢复") { showRestore = true }
            if !vm.exportNotice.isEmpty {
                GlassNote(text: vm.exportNotice, divider: true)
            }
            if vm.restoring {
                HStack(spacing: 8) { ProgressView(); Text("正在恢复备份…").font(.footnote).foregroundColor(.secondary) }
            }
            GlassNote(text: "恢复到本机会覆盖当前的题库、错题与记录。手机连电脑时，也可以在「文件」App → 我的 iPhone → 智阅题库 里查看 SQLite 主库与本机备份文件（data.json 为旧版兼容导出）。",
                      divider: true)
            if !vm.loadNotice.isEmpty {
                GlassNote(text: vm.loadNotice, divider: true, tone: pal.warn)
            }
            if let err = vm.saveError {
                GlassNote(text: err, divider: true, tone: pal.bad)
            }
            GlassValueRow(label: "版本", value: vm.versionText, divider: false)
        }
        .alert("恢复备份", isPresented: restoreAlert) {
            Button("好") { vm.restoreMsg = nil }
        } message: {
            Text(vm.restoreMsg ?? "")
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
