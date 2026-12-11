//
//  AppDelegate.swift
//  智阅题库 · 旧版（iOS 12）
//

import UIKit

@UIApplicationMain
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let store = AppStore.shared
        ZYTheme.apply(store.pal)
        let w = UIWindow(frame: UIScreen.main.bounds)
        let root = RootTabBarController()
        w.rootViewController = root
        w.backgroundColor = store.pal.bg
        w.makeKeyAndVisible()
        window = w
        root.showSplash()
        return true
    }
}
