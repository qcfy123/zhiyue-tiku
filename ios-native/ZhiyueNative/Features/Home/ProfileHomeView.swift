import SwiftUI

/// 我的入口（1.7.0）：个人数据与应用管理 — 备份恢复、云同步、导入、通知、考试计划、外观、设置、数据检查。
struct ProfileHomeView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal
    @State private var sheet: ProfileSheet?

    private enum ProfileSheet: String, Identifiable {
        case settings, importData, appearance
        var id: String { rawValue }
    }

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.7.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return b.isEmpty ? v : v + " (" + b + ")"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ZYPageHeader(title: "我的", subtitle: "数据、同步、导入与偏好设置")
                    identityCard
                    groupCard(title: "数据与安全", rows: [
                        ProfileRow(icon: "archivebox", title: "完整备份与恢复", subtitle: "ZIP 完整备份（含资源）与恢复", badge: String(store.backupHistory.count) + " 份", act: .backup),
                        ProfileRow(icon: "arrow.triangle.2.circlepath.icloud", title: "云同步与 WebDAV", subtitle: store.busy ? "正在同步…" : "同步设置、上传下载与连接测试", badge: "", act: .sync),
                        ProfileRow(icon: "checkmark.shield", title: "数据检查", subtitle: "重复题、孤儿资源与引用一致性", badge: "", act: .dataCheck),
                        ProfileRow(icon: "square.and.arrow.down", title: "导入题库", subtitle: "JSON / CSV 导入与格式说明", badge: "", act: .importData),
                        ProfileRow(icon: "doc.badge.plus", title: "文档导入", subtitle: "PDF / Word / Excel 与拍照录题预览导入", badge: "", act: .documentImport),
                        ProfileRow(icon: "bell", title: "学习提醒", subtitle: "到期复习、每日计划等通知", badge: "", act: .notifications)
                    ])
                    groupCard(title: "学习管理", rows: [
                        ProfileRow(icon: "calendar", title: "备考计划", subtitle: "考试倒计时、阶段目标与策略", badge: String(store.examPlans.plans.count) + " 个", act: .examPlans),
                        ProfileRow(icon: "books.vertical", title: "知识点", subtitle: "知识点维护与关联", badge: String(store.activeKnowledgePoints().count) + " 个", act: .knowledge)
                    ])
                    groupCard(title: "应用", rows: [
                        ProfileRow(icon: "paintpalette", title: "外观与主题", subtitle: "12 套主题与跟随系统", badge: Themes.name(store.settings.theme), act: .appearance),
                        ProfileRow(icon: "gearshape", title: "设置", subtitle: "练习 / 考试 / 判分 / 错题 / AI / 同步", badge: "", act: .settings)
                    ])
                    storageCard
                }
                .padding(.horizontal, ZY.pad)
                .padding(.top, 10)
                .padding(.bottom, TabBarMetrics.scrollClearance)
            }
            .zyScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("我的").font(.system(.headline, design: .serif).weight(.semibold))
                }
            }
            .sheet(item: $sheet) { s in
                switch s {
                case .settings:
                    SettingsView().environment(\.flowBG, false)
                case .importData:
                    ImportView().environment(\.flowBG, false)
                case .appearance:
                    NavigationStack {
                        ThemePickerView(selected: Binding(
                            get: { store.settings.theme },
                            set: { store.settings.theme = $0; store.save() }
                        ))
                    }
                    .environment(\.flowBG, false)
                }
            }
        }
    }

    // MARK: - 身份与存储状态

    private var identityCard: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [pal.gradStart, pal.gradEnd], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 56, height: 56)
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("智阅题库").font(.system(.title3, design: .serif).weight(.bold))
                Text("版本 " + version).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ZYPill(text: "存储 " + store.storageLabel, tone: .accent, icon: "internaldrive")
                    if store.migrationReport?.state == "completed" {
                        ZYPill(text: "已迁移到 SQLite", tone: .ok, icon: "checkmark.circle.fill")
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .zyCard()
        .accessibilityElement(children: .combine)
    }

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("数据与存储").font(ZY.sectionTitle)
            Text("日常读写使用本机 SQLite 数据库；JSON / ZIP / WebDAV 保留为导入导出与跨端同步的兼容格式，网页版与旧版仍可直接读取备份。")
                .font(.caption).foregroundStyle(.secondary)
            if let r = store.migrationReport {
                Text(migrationLine(r))
                    .font(.caption2).foregroundStyle(.secondary)
                if let err = r.error, !err.isEmpty {
                    Text("失败原因：" + err).font(.caption2).foregroundStyle(pal.bad)
                }
            }
            if !store.loadNotice.isEmpty {
                Text(store.loadNotice).font(.caption2).foregroundStyle(pal.warn)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .zyCard()
    }

    private func migrationLine(_ r: MigrationReport) -> String {
        let stateText: String = r.state == "completed" ? "成功" : r.state
        let when: String = r.finishedAt ?? r.startedAt
        let backup: String = r.backupFile ?? "—"
        return "上次迁移：" + stateText + " · " + when + " · 原 data.json 备份为 " + backup
    }

    // MARK: - 分组

    private struct ProfileRow: Identifiable {
        let icon: String
        let title: String
        let subtitle: String
        let badge: String
        let act: Act
        var id: String { title }

        enum Act {
            case backup, sync, dataCheck, importData, documentImport, notifications
            case examPlans, knowledge, appearance, settings
        }
    }

    private func groupCard(title: String, rows: [ProfileRow]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(ZY.sectionTitle).padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                if i > 0 { Divider().overlay(pal.line).padding(.leading, 60) }
                rowView(row)
            }
            .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .zyCard()
    }

    @ViewBuilder
    private func rowView(_ row: ProfileRow) -> some View {
        switch row.act {
        case .backup:
            NavigationLink { BackupView() } label: { label(row) }.buttonStyle(.plain)
        case .dataCheck:
            NavigationLink { DataCheckView() } label: { label(row) }.buttonStyle(.plain)
        case .documentImport:
            NavigationLink { DocumentImportView() } label: { label(row) }.buttonStyle(.plain)
        case .notifications:
            NavigationLink { NotificationSettingsView() } label: { label(row) }.buttonStyle(.plain)
        case .examPlans:
            NavigationLink { ExamPlanListView() } label: { label(row) }.buttonStyle(.plain)
        case .knowledge:
            NavigationLink { KnowledgeListView() } label: { label(row) }.buttonStyle(.plain)
        case .sync, .settings:
            Button { sheet = .settings } label: { label(row) }.buttonStyle(.plain)
        case .importData:
            Button { sheet = .importData } label: { label(row) }.buttonStyle(.plain)
        case .appearance:
            Button { sheet = .appearance } label: { label(row) }.buttonStyle(.plain)
        }
    }

    private func label(_ row: ProfileRow) -> some View {
        ZYRowLabel(icon: row.icon, title: row.title, subtitle: row.subtitle, badge: row.badge)
    }
}
