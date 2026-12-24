import SwiftUI

// MARK: - 多窗口会话

/// 仅保存窗口 UI 状态，不写入用户学习数据。
struct WindowSession: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    /// home / library / review / report / qdetail / paper / search / smart
    var route: String
    var questionRef: String?
    var paperId: String?
    var searchQuery: String?
    var selectedTab: String?

    init(id: String = UUID().uuidString, route: String = "home", questionRef: String? = nil,
         paperId: String? = nil, searchQuery: String? = nil, selectedTab: String? = nil) {
        self.id = id
        self.route = route
        self.questionRef = questionRef
        self.paperId = paperId
        self.searchQuery = searchQuery
        self.selectedTab = selectedTab
    }
}

/// 独立窗口根视图：每个窗口自己的导航栈，共享同一个 AppStore。
struct SecondaryWindowView: View {
    let session: WindowSession
    @Environment(AppStore.self) private var store

    var body: some View {
        Group {
            if session.route == "report" {
                ReportView()
            } else {
                NavigationStack {
                    content
                        .pageBG()
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch session.route {
        case "qdetail":
            if let ref = session.questionRef, !ref.isEmpty {
                QuestionDetailView(ref: ref)
            } else {
                GlassEmptyState(icon: "questionmark.folder", title: "题目不存在", hint: "请从主窗口重新打开")
            }
        case "paper":
            if let pid = session.paperId, let i = store.indexOfPaper(pid), i < store.papers.count {
                PaperDetailView(paper: store.papers[i])
            } else {
                GlassEmptyState(icon: "doc.questionmark", title: "试卷不存在", hint: "可能已被删除")
            }
        case "search":
            SearchView()
        case "smart":
            SmartPaperView()
        default:
            HomeView()
        }
    }
}

// MARK: - 深链（小组件 / URL Scheme）

extension Notification.Name {
    static let zhiyueDeepLink = Notification.Name("zhiyue.deep.link")
}

@MainActor
final class DeepLinkCenter {
    static let shared = DeepLinkCenter()
    var pendingRoute: String? = nil

    func handle(_ url: URL) {
        var route = url.host ?? ""
        if route.isEmpty {
            route = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if route.isEmpty { route = "home" }
        pendingRoute = route
        NotificationCenter.default.post(name: .zhiyueDeepLink, object: route)
    }

    func consume() -> String? {
        let r = pendingRoute
        pendingRoute = nil
        return r
    }
}

// MARK: - 键盘快捷键总线

enum KeyboardAction: String, Hashable {
    case search, newPractice, submit, prevQuestion, nextQuestion, escape
    case tabHome, tabLibrary, tabReview, tabReport
}

@MainActor
final class KeyboardCommandCenter {
    static let shared = KeyboardCommandCenter()
    private var stacks: [String: [(owner: String, run: () -> Void)]] = [:]

    func set(_ action: KeyboardAction, owner: String, _ run: @escaping () -> Void) {
        var list = stacks[action.rawValue] ?? []
        list.removeAll { $0.owner == owner }
        list.append((owner, run))
        stacks[action.rawValue] = list
    }

    func remove(_ action: KeyboardAction, owner: String) {
        stacks[action.rawValue]?.removeAll { $0.owner == owner }
    }

    func clear(owner: String) {
        for key in stacks.keys {
            stacks[key]?.removeAll { $0.owner == owner }
        }
    }

    func trigger(_ action: KeyboardAction) {
        stacks[action.rawValue]?.last?.run()
    }
}

/// 外接键盘快捷键（iPad / Mac 键盘）。
struct ZhiyueCommands: Commands {
    private func fire(_ action: KeyboardAction) {
        Task { @MainActor in KeyboardCommandCenter.shared.trigger(action) }
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("搜索题库") { fire(.search) }
                .keyboardShortcut("f", modifiers: .command)
            Button("新建练习") { fire(.newPractice) }
                .keyboardShortcut("n", modifiers: .command)
        }
        CommandMenu("学习") {
            Button("交卷 / 完成") { fire(.submit) }
                .keyboardShortcut(.return, modifiers: .command)
            Divider()
            Button("上一题") { fire(.prevQuestion) }
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Button("下一题") { fire(.nextQuestion) }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Divider()
            Button("首页") { fire(.tabHome) }.keyboardShortcut("1", modifiers: .command)
            Button("题库") { fire(.tabLibrary) }.keyboardShortcut("2", modifiers: .command)
            Button("复习 / 错题") { fire(.tabReview) }.keyboardShortcut("3", modifiers: .command)
            Button("学习报告") { fire(.tabReport) }.keyboardShortcut("4", modifiers: .command)
            Divider()
            Button("关闭弹窗 / 退出当前操作") { fire(.escape) }
                .keyboardShortcut(.cancelAction)
        }
    }
}
