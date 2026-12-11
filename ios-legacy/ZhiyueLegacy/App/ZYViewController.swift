//
//  ZYViewController.swift
//  智阅题库 · 旧版（iOS 12）· 页面基类
//
//  统一三件事：主题色跟着 store 走、store 变了自动回调、常用的滚动容器。
//  所有页面都用代码布局，不碰 storyboard / xib。
//

import UIKit

/// 普通页面基类。
class ZYViewController: UIViewController {
    let store = AppStore.shared
    var pal: Palette { store.pal }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = pal.bg
        NotificationCenter.default.addObserver(self, selector: #selector(onStoreChanged),
                                               name: .appStoreChanged, object: nil)
        applyTheme()
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc func onStoreChanged() {
        view.backgroundColor = pal.bg
        applyTheme()
    }

    /// 子类重写：主题或数据变了之后重画界面。
    func applyTheme() {}

    override var preferredStatusBarStyle: UIStatusBarStyle { pal.dark ? .lightContent : .default }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.navigationBar.barStyle = pal.dark ? .black : .default
        navigationController?.navigationBar.barTintColor = pal.surface
        navigationController?.navigationBar.tintColor = pal.primary
    }

    /// 竖向滚动容器：返回 (scrollView, stack)，stack 已加好约束，宽度跟随可视宽度。
    func makeScrollStack(spacing: CGFloat = 12,
                         inset: UIEdgeInsets = UIEdgeInsets(top: 12, left: 16, bottom: 24, right: 16),
                         in parent: UIView? = nil) -> (scroll: UIScrollView, stack: UIStackView) {
        let host = parent ?? view!
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        scroll.showsVerticalScrollIndicator = false
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = spacing
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        host.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: host.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: inset.top),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: inset.left),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -inset.right),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -inset.bottom),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor,
                                         constant: -(inset.left + inset.right))
        ])
        return (scroll, stack)
    }

    /// 把子视图钉满父视图（可带内边距）。
    func pin(_ child: UIView, to parent: UIView, insets: UIEdgeInsets = .zero) {
        child.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: parent.topAnchor, constant: insets.top),
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: insets.left),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -insets.right),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -insets.bottom)
        ])
    }

    /// 一条简单的提示弹窗。
    func alert(_ title: String, _ message: String, actions: [UIAlertAction] = []) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        if actions.isEmpty {
            a.addAction(UIAlertAction(title: "好", style: .default, handler: nil))
        } else {
            actions.forEach { a.addAction($0) }
        }
        present(a, animated: true, completion: nil)
    }
}

/// 列表页基类。
class ZYTableViewController: UITableViewController {
    let store = AppStore.shared
    var pal: Palette { store.pal }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = pal.bg
        tableView.separatorStyle = .none
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 72
        NotificationCenter.default.addObserver(self, selector: #selector(onStoreChanged),
                                               name: .appStoreChanged, object: nil)
        applyTheme()
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc func onStoreChanged() {
        tableView.backgroundColor = pal.bg
        applyTheme()
    }

    /// 子类重写：主题或数据变了之后重画界面。
    func applyTheme() {}

    override var preferredStatusBarStyle: UIStatusBarStyle { pal.dark ? .lightContent : .default }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.navigationBar.barStyle = pal.dark ? .black : .default
        navigationController?.navigationBar.barTintColor = pal.surface
        navigationController?.navigationBar.tintColor = pal.primary
    }

    /// 一条简单的提示弹窗。
    func alert(_ title: String, _ message: String, actions: [UIAlertAction] = []) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        if actions.isEmpty {
            a.addAction(UIAlertAction(title: "好", style: .default, handler: nil))
        } else {
            actions.forEach { a.addAction($0) }
        }
        present(a, animated: true, completion: nil)
    }
}
