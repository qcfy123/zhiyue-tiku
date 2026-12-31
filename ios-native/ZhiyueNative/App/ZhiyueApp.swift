import SwiftUI
import UIKit

@main
struct ZhiyueNativeApp: App {
    @State private var store = AppStore()
    /// 启动界面（书翻页动画），约 2 秒后自动淡出。
    @State private var showSplash = true
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView()
                if showSplash {
                    SplashView()
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
            .background { WindowBackground(color: UIColor(store.pal.bg)) }
            .animation(.easeOut(duration: 0.45), value: showSplash)
            .task {
                // 启动页至少展示约 2 秒，但数据未读完前不消失（F-001）：避免用户在加载期间操作被覆盖
                let t0 = Date()
                while store.isLoading {
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
                let elapsed = Date().timeIntervalSince(t0)
                if elapsed < 2.0 {
                    try? await Task.sleep(nanoseconds: UInt64((2.0 - elapsed) * 1_000_000_000))
                }
                showSplash = false
            }
            .onOpenURL { url in
                DeepLinkCenter.shared.handle(url)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    let bgTask = UIApplication.shared.beginBackgroundTask(withName: "zhiyue.autoBackup")
                    Task { @MainActor in
                        _ = await store.autoBackupIfNeeded()
                        NotificationScheduler.refresh(store: store)
                        if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask) }
                    }
                } else if phase == .active {
                    store.refreshExamPlanStatuses()
                    WidgetBridge.update(store: store, force: true)
                    NotificationScheduler.refresh(store: store)
                }
            }
            .applyAppEnvironment(store: store)
        }
        .commands {
            // 命令菜单挂在主 WindowGroup 上，所有窗口共享同一套快捷键（127）。
            ZhiyueCommands()
        }
        // iPad 多窗口：从题目 / 试卷 / 搜索 / 报告等打开独立窗口，共享 AppStore、导航独立。
        WindowGroup(id: "detail", for: WindowSession.self) { $session in
            SecondaryWindowView(session: session ?? WindowSession(route: "home"))
                .applyAppEnvironment(store: store)
        }
    }
}

private extension View {
    func applyAppEnvironment(store: AppStore) -> some View {
        self.environment(store)
            .environment(\.pal, store.pal)
            .tint(store.pal.primary)
            .preferredColorScheme(store.settings.theme == "auto" ? nil : (store.pal.dark ? .dark : .light))
    }
}
