//
//  SplashViewController.swift
//  智阅题库 · 旧版（iOS 12）· 启动页
//
//  新版是翻书动画；这里用同一本书的图标做一个简单的「翻开」缩放，淡出后进主界面。
//

import UIKit

final class SplashViewController: UIViewController {
    private let icon = UIImageView()
    private let titleLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        let pal = AppStore.shared.pal
        view.backgroundColor = pal.bg

        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.image = ZYIcon.book.image(size: 96, color: pal.primary, weight: 3)
        icon.contentMode = .center
        icon.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
        icon.alpha = 0

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "智阅题库"
        titleLabel.font = UIFont.systemFont(ofSize: 22, weight: .bold)
        titleLabel.textColor = ZYTheme.text(pal)
        titleLabel.alpha = 0

        view.addSubview(icon)
        view.addSubview(titleLabel)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -20),
            icon.widthAnchor.constraint(equalToConstant: 120),
            icon.heightAnchor.constraint(equalToConstant: 120),
            titleLabel.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 14),
            titleLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIView.animate(withDuration: 0.55, delay: 0, usingSpringWithDamping: 0.7,
                       initialSpringVelocity: 0.4, options: [.curveEaseOut], animations: {
            self.icon.transform = .identity
            self.icon.alpha = 1
            self.titleLabel.alpha = 1
        }, completion: nil)
    }
}
