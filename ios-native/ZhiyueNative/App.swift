import SwiftUI
import UIKit

@main
struct ZhiyueNativeApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environment(\.pal, store.pal)
                .tint(store.pal.primary)
                .preferredColorScheme(store.settings.theme == "auto" ? nil : (store.pal.dark ? .dark : .light))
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
