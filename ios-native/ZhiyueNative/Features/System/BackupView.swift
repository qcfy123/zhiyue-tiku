import SwiftUI
import UniformTypeIdentifiers

struct BackupFileDoc: FileDocument {
    static var readableContentTypes: [UTType] { [.zip] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// 完整备份与恢复、自动备份、资源管理。
struct BackupView: View {
    @Environment(AppStore.self) private var store
    @State private var showExporter = false
    @State private var exportDoc: BackupFileDoc?
    @State private var exportName = "zhiyue-backup.zip"
    @State private var showImporter = false
    @State private var pendingImport: BackupFileDoc?
    @State private var pendingImportName = ""
    @State private var confirmRestore = false
    @State private var busy = false
    @State private var message = ""

    private var totalBytes: Int64 {
        var total: Int64 = 0
        for m in store.assets.items {
            if let u = AssetStore.url(forRelative: m.path),
               let attrs = try? FileManager.default.attributesOfItem(atPath: u.path),
               let n = attrs[.size] as? NSNumber { total += n.int64Value }
        }
        return total
    }

    private var lastBackupText: String {
        guard let first = store.backupHistory.first else { return "还没有备份" }
        return Clock.display(first.createdAt) + " · " + first.fileName
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GlassGroup(title: "备份概览") {
                    GlassRow(label: "最近备份") {
                        Text(lastBackupText).font(.footnote).foregroundColor(.secondary).lineLimit(1)
                    }
                    GlassRow(label: "本机数据") {
                        Text(String(store.papers.count) + " 套试卷 · " + String(store.records.count) + " 条记录")
                            .font(.footnote).foregroundColor(.secondary)
                    }
                    GlassRow(label: "图片与附件") {
                        Text(String(store.assets.items.count) + " 个 · " + String(format: "%.1f MB", Double(totalBytes) / 1024 / 1024))
                            .font(.footnote).foregroundColor(.secondary)
                    }
                    GlassBlock(divider: false) {
                        VStack(spacing: 10) {
                            GlassSmallButton(title: busy ? "正在备份…" : "立即完整备份", icon: "archivebox", prominent: true,
                                             disabled: busy) { makeBackup() }
                            GlassSmallButton(title: "从备份文件恢复", icon: "arrow.counterclockwise", disabled: busy) {
                                showImporter = true
                            }
                        }
                    }
                }
                if !message.isEmpty {
                    GlassNote(text: message, divider: false)
                }
                GlassGroup(title: "自动备份") {
                    GlassToggleRow(label: "自动备份（每天最多一次）",
                                   isOn: Binding(get: { store.settings.backup.autoEnabled },
                                                 set: { store.settings.backup.autoEnabled = $0; store.save() }))
                    GlassStepperRow(label: "自动备份保留数量", value: Binding(get: { store.settings.backup.keepCount },
                                                                     set: { store.settings.backup.keepCount = $0; store.save() }),
                                    range: 1...20, step: 1, divider: false) { String($0) + " 份" }
                }
                GlassGroup(title: "备份历史") {
                    if store.backupHistory.isEmpty {
                        GlassBlock(divider: false) {
                            Text("暂无备份记录").font(.footnote).foregroundColor(.secondary)
                        }
                    } else {
                        ForEach(store.backupHistory) { rec in
                            GlassBlock(divider: true) {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(rec.auto ? "自动备份" : "手动备份").font(.footnote.weight(.semibold))
                                        Spacer()
                                        Text(String(rec.size / 1024) + " KB").font(.caption2).foregroundColor(.secondary)
                                    }
                                    Text(historySummary(rec))
                                        .font(.caption2).foregroundColor(.secondary)
                                    HStack(spacing: 8) {
                                        GlassSmallButton(title: "恢复", icon: "arrow.counterclockwise") {
                                            restoreHistory(rec)
                                        }
                                        GlassSmallButton(title: "导出", icon: "square.and.arrow.up") {
                                            exportHistory(rec)
                                        }
                                        Spacer()
                                        GlassSmallButton(title: "删除", icon: "trash", destructive: true) {
                                            store.deleteBackupRecord(rec.id)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                GlassGroup(title: "图片与附件管理") {
                    GlassBlock(divider: true) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("旧版题目内嵌 base64 图片会自动抽取为本地资源（asset://），错题照片也会登记；删除无关资源前建议先跑一次数据检查。")
                                .font(.caption2).foregroundColor(.secondary)
                            GlassSmallButton(title: "立即登记/迁移旧图片", icon: "photo.on.rectangle") {
                                store.migrateLegacyAssetsIfNeeded()
                                message = "已登记资源，当前共 " + String(store.assets.items.count) + " 个"
                            }
                        }
                    }
                    ForEach(store.assets.items.prefix(30)) { meta in
                        GlassBlock(divider: true) {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(meta.assetId).font(.caption2).fontDesign(.monospaced).lineLimit(1)
                                    Text(meta.path + " · " + meta.role).font(.caption2).foregroundColor(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if !AssetStore.exists(relativePath: meta.path) {
                                    Text("文件缺失").font(.caption2).foregroundColor(.red)
                                } else {
                                    Text(String(meta.size / 1024) + " KB").font(.caption2).foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("完整备份与资源")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(isPresented: $showExporter, document: exportDoc, contentType: .zip,
                      defaultFilename: exportName) { result in
            switch result {
            case .success: message = "备份已导出：" + exportName
            case .failure(let e): message = "导出失败：" + e.localizedDescription
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.zip]) { result in
            handlePicked(result)
        }
        .alert("从完整备份恢复？", isPresented: $confirmRestore) {
            Button("恢复", role: .destructive) { applyPendingImport() }
            Button("取消", role: .cancel) { pendingImport = nil }
        } message: {
            Text("将用「" + pendingImportName + "」替换当前试卷、错题、记录、学习数据与图片资源；校验失败时不会修改现有数据。")
        }
    }

    private func historySummary(_ rec: BackupRecord) -> String {
        let date = Clock.display(rec.createdAt)
        let papers = String(rec.counts.papers)
        let assets = String(rec.counts.assets)
        return "\(date) · \(papers) 套卷 · \(assets) 资源"
    }

    private func makeBackup() {
        busy = true
        Task { @MainActor in
            let outcome = await store.createBackupAsync(auto: false, note: "手动备份")
            busy = false
            guard let o = outcome else { message = store.backupNotice.isEmpty ? "备份失败" : store.backupNotice; return }
            exportDoc = BackupFileDoc(data: o.data)
            exportName = o.fileName
            showExporter = true
            message = store.backupNotice + (o.warnings.isEmpty ? "" : "\n⚠️ " + o.warnings.prefix(3).joined(separator: "\n⚠️ "))
        }
    }

    private func exportHistory(_ rec: BackupRecord) {
        guard let d = store.readBackupArchiveData(rec.id) else { message = "备份文件不存在"; return }
        exportDoc = BackupFileDoc(data: d)
        exportName = rec.fileName
        showExporter = true
    }

    private func restoreHistory(_ rec: BackupRecord) {
        guard let d = store.readBackupArchiveData(rec.id) else { message = "备份文件不存在"; return }
        pendingImport = BackupFileDoc(data: d)
        pendingImportName = rec.fileName
        confirmRestore = true
    }

    private func handlePicked(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let e): message = "选择文件失败：" + e.localizedDescription
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: url) else { message = "读取文件失败"; return }
            pendingImport = BackupFileDoc(data: d)
            pendingImportName = url.lastPathComponent
            confirmRestore = true
        }
    }

    private func applyPendingImport() {
        guard let doc = pendingImport else { return }
        pendingImport = nil
        busy = true
        Task { @MainActor in
            let msg = await store.restoreBackupZipAsync(doc.data)
            busy = false
            message = msg
            store.toast(msg.hasPrefix("已从") ? "完整备份恢复成功" : "备份恢复失败")
        }
    }
}
