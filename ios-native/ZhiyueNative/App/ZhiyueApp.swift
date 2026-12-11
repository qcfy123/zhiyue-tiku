import SwiftUI
import UIKit

@main
struct ZhiyueNativeApp: App {
    @State private var store = AppStore()
    /// 启动界面（书翻页动画），约 2 秒后自动淡出。
    @State private var showSplash = true

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView()
                    .environment(store)
                    .environment(\.pal, store.pal)
                    .tint(store.pal.primary)
                    .preferredColorScheme(store.settings.theme == "auto" ? nil : (store.pal.dark ? .dark : .light))
                if showSplash {
                    SplashView()
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
            // 窗口底色兜底：没被视图铺到的地方露出主题底色，而不是系统白底
            .background { WindowBackground(color: UIColor(store.pal.bg)) }
            .animation(.easeOut(duration: 0.45), value: showSplash)
            .task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                showSplash = false
            }
        }
    }
}
