import SwiftUI
import UserNotifications

/// 本地通知设置：每日学习、到期复习、考试倒计时、计划未完成。
struct NotificationSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var authStatus: UNAuthorizationStatus = .notDetermined
    @State private var note = ""

    private let wdNames = ["一", "二", "三", "四", "五", "六", "日"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GlassGroup(title: "通知权限") {
                    GlassBlock(divider: false) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(statusText).font(.footnote)
                            HStack(spacing: 8) {
                                GlassSmallButton(title: "申请通知权限", icon: "bell.badge") {
                                    Task { @MainActor in
                                        let ok = await NotificationScheduler.requestAuthorization()
                                        authStatus = await NotificationScheduler.authorizationStatus()
                                        note = ok ? "已获得通知权限" : "未获得通知权限，仍可正常使用其他功能，可在系统设置中开启"
                                        if ok { NotificationScheduler.refresh(store: store) }
                                    }
                                }
                                GlassSmallButton(title: "立即刷新通知", icon: "arrow.clockwise") {
                                    NotificationScheduler.refresh(store: store)
                                    note = "已按当前计划与数据重新安排通知"
                                }
                            }
                            if !note.isEmpty {
                                Text(note).font(.caption2).foregroundColor(.secondary)
                            }
                        }
                    }
                }
                ForEach(store.notifications.rules.indices, id: \.self) { i in
                    ruleCard(i)
                }
                GlassNote(text: "本地通知在设备本机按星期与时间触发，不联网；修改计划、考试或今日任务后会自动更新内容。未授权或关闭规则的提醒不会触发。", divider: false)
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("学习提醒")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            authStatus = await NotificationScheduler.authorizationStatus()
        }
    }

    private var statusText: String {
        switch authStatus {
        case .authorized, .provisional, .ephemeral: return "通知权限：已允许"
        case .denied: return "通知权限：已拒绝（可在系统设置中重新开启）"
        default: return "通知权限：尚未申请"
        }
    }

    private func ruleTitle(_ type: String) -> String {
        switch type {
        case "daily_study": return "每日学习提醒"
        case "due_review": return "到期复习提醒"
        case "exam_countdown": return "考试倒计时提醒"
        case "plan_incomplete": return "每日计划未完成提醒"
        default: return type
        }
    }

    private func ruleCard(_ i: Int) -> some View {
        let rule = store.notifications.rules[i]
        return GlassGroup(title: ruleTitle(rule.type)) {
            GlassBlock(divider: true) {
                HStack {
                    Toggle("启用", isOn: Binding(get: { store.notifications.rules[i].enabled }, set: { on in
                        store.notifications.rules[i].enabled = on
                        commit()
                    }))
                    .font(.footnote)
                }
            }
            GlassBlock(divider: true) {
                DatePicker("提醒时间", selection: timeBinding(i), displayedComponents: .hourAndMinute)
                    .font(.footnote)
            }
            GlassBlock(divider: false) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("重复星期").font(.caption).foregroundColor(.secondary)
                    FlowRow(spacing: 6, lineSpacing: 6) {
                        ForEach(1...7, id: \.self) { d in
                            GlassChip(text: "周" + wdNames[d - 1], on: store.notifications.rules[i].weekdays.contains(d)) {
                                var w = store.notifications.rules[i].weekdays
                                if let idx = w.firstIndex(of: d) { w.remove(at: idx) } else { w.append(d) }
                                if w.isEmpty { w = [1, 2, 3, 4, 5, 6, 7] }
                                store.notifications.rules[i].weekdays = w.sorted()
                                commit()
                            }
                        }
                    }
                }
            }
        }
    }

    private func timeBinding(_ i: Int) -> Binding<Date> {
        Binding(get: {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = .current
            let rule = store.notifications.rules[i]
            var comps = cal.dateComponents([.year, .month, .day], from: Date())
            comps.hour = rule.hour
            comps.minute = rule.minute
            return cal.date(from: comps) ?? Date()
        }, set: { date in
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = .current
            let comps = cal.dateComponents([.hour, .minute], from: date)
            store.notifications.rules[i].hour = comps.hour ?? 8
            store.notifications.rules[i].minute = comps.minute ?? 0
            commit()
        })
    }

    private func commit() {
        store.notifications.updatedAt = Clock.iso()
        store.touchStudy()
        store.save()
        NotificationScheduler.refresh(store: store)
    }
}
