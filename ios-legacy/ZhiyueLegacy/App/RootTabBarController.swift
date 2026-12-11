//
//  RootTabBarController.swift
//  智阅题库 · 旧版（iOS 12）· 主界面
//
//  四个常驻标签页（系统 UITabBar，不做镜头拖动那些装饰）+ 全局 Toast。
//

import UIKit

final class RootTabBarController: UITabBarController {
    private let store = AppStore.shared
    private let toastView = UIView()
    private let toastLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = store.pal.bg

        let pages: [(String, ZYIcon, UIViewController)] = [
            ("题库", .book, HomeViewController()),
            ("错题集", .exclamation, WrongBookViewController()),
            ("记录", .chart, RecordsViewController()),
            ("设置", .gear, SettingsViewController())
        ]
        viewControllers = pages.map { page in
            let nav = UINavigationController(rootViewController: page.2)
            let img = page.1.image(size: 26, color: .gray, weight: 2).withRenderingMode(.alwaysTemplate)
            nav.tabBarItem = UITabBarItem(title: page.0, image: img, tag: 0)
            return nav
        }
        applyTheme()

        // Toast：钉在标签栏上方
        toastView.translatesAutoresizingMaskIntoConstraints = false
        toastView.layer.cornerRadius = 18
        toastView.clipsToBounds = true
        toastView.alpha = 0
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        toastLabel.font = UIFont.systemFont(ofSize: 14)
        toastLabel.numberOfLines = 3
        toastLabel.textAlignment = .center
        toastView.addSubview(toastLabel)
        view.addSubview(toastView)
        NSLayoutConstraint.activate([
            toastView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -14),
            toastView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            toastView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
            toastLabel.topAnchor.constraint(equalTo: toastView.topAnchor, constant: 10),
            toastLabel.bottomAnchor.constraint(equalTo: toastView.bottomAnchor, constant: -10),
            toastLabel.leadingAnchor.constraint(equalTo: toastView.leadingAnchor, constant: 18),
            toastLabel.trailingAnchor.constraint(equalTo: toastView.trailingAnchor, constant: -18)
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(onStoreChanged),
                                               name: .appStoreChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onToast),
                                               name: .appStoreToast, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 启动时的提示（data.json 解析失败等）可能早于监听注册，这里补一次
        if let msg = store.toastMsg { showToast(msg) }
    }

    @objc private func onStoreChanged() { applyTheme() }

    @objc private func onToast() {
        if let msg = store.toastMsg { showToast(msg) } else { hideToast() }
    }

    private func applyTheme() {
        let pal = store.pal
        view.backgroundColor = pal.bg
        tabBar.barTintColor = pal.surface
        tabBar.tintColor = pal.primary
        tabBar.isTranslucent = false
        toastView.backgroundColor = pal.dark ? UIColor(hex: 0x2A3446) : UIColor(hex: 0x202634)
        toastLabel.textColor = .white
        ZYTheme.apply(pal)
    }

    private func showToast(_ msg: String) {
        toastLabel.text = msg
        UIView.animate(withDuration: 0.22) { self.toastView.alpha = 1 }
    }

    private func hideToast() {
        UIView.animate(withDuration: 0.22) { self.toastView.alpha = 0 }
    }

    /// 启动页：盖在最上面，约 1.2 秒后淡出。
    func showSplash() {
        let splash = SplashViewController()
        splash.modalPresentationStyle = .overFullScreen
        DispatchQueue.main.async {
            self.present(splash, animated: false) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    splash.dismiss(animated: true, completion: nil)
                }
            }
        }
    }
}
