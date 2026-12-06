import SwiftUI
import UIKit

@main
struct ZhiyueNativeApp: App {
    @StateObject private var store = Store()
    /// ⑫ 启动界面（书翻页动画），约 2 秒后自动淡出。
    @State private var showSplash = true

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView()
                    .environmentObject(store)
                    .environment(\.pal, store.pal)
                    .tint(store.pal.primary)
                    .preferredColorScheme(store.settings.theme == "auto" ? nil : (store.pal.dark ? .dark : .light))
                if showSplash {
                    SplashView()
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
            .animation(.easeOut(duration: 0.45), value: showSplash)
            .task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                showSplash = false
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @State private var tab = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $tab) {
                HomeView()
                    .tabItem { Label("题库", systemImage: "books.vertical") }
                    .tag(0)
                WrongBookView()
                    .tabItem { Label("错题集", systemImage: "exclamationmark.bubble") }
                    .tag(1)
                RecordsView()
                    .tabItem { Label("记录", systemImage: "chart.bar.xaxis") }
                    .tag(2)
                SettingsView()
                    .tabItem { Label("设置", systemImage: "gearshape") }
                    .tag(3)
            }
            if let msg = store.toastMsg {
                Text(msg)
                    .font(.footnote)
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.82))
                    .clipShape(Capsule())
                    .padding(.bottom, 68)
                    .transition(.opacity)
            }
        }
    }
}
