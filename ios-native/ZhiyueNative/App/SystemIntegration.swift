import SwiftUI
import UIKit

// MARK: - 窗口环境

/// 每个窗口唯一的 ID（RootView 创建时生成）：标签栏收起、toast、快捷键都按窗口隔离。
private struct WindowIDKey: EnvironmentKey {
    static let defaultValue: String = "main"
}

extension EnvironmentValues {
    var windowID: String {
        get { self[WindowIDKey.self] }
        set { self[WindowIDKey.self] = newValue }
    }
}

/// 读取当前 SwiftUI 视图所在 UIWindow 并监听它是否成为 key window。
struct WindowAccessor: UIViewRepresentable {
    var onChange: (UIWindow?, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    func makeUIView(context: Context) -> WindowProbeView {
        let v = WindowProbeView()
        v.isUserInteractionEnabled = false
        v.onChange = { [weak coordinator = context.coordinator] w in coordinator?.report(w) }
        return v
    }

    func updateUIView(_ uiView: WindowProbeView, context: Context) {
        context.coordinator.onChange = onChange
        uiView.onChange = { [weak coordinator = context.coordinator] w in coordinator?.report(w) }
    }

    final class Coordinator: NSObject {
        var onChange: (UIWindow?, Bool) -> Void
        private weak var observed: UIWindow?
        init(onChange: @escaping (UIWindow?, Bool) -> Void) {
            self.onChange = onChange
            super.init()
        }

        func report(_ w: UIWindow?) {
            if observed !== w {
                if let old = observed {
                    NotificationCenter.default.removeObserver(self, name: UIWindow.didBecomeKeyNotification, object: old)
                    NotificationCenter.default.removeObserver(self, name: UIWindow.didResignKeyNotification, object: old)
                }
                observed = w
                if let w {
                    NotificationCenter.default.addObserver(self, selector: #selector(keyChanged(_:)),
                                                           name: UIWindow.didBecomeKeyNotification, object: w)
                    NotificationCenter.default.addObserver(self, selector: #selector(keyChanged(_:)),
                                                           name: UIWindow.didResignKeyNotification, object: w)
                }
            }
            DispatchQueue.main.async { self.onChange(w, w?.isKeyWindow ?? true) }
        }

        @objc private func keyChanged(_ note: Notification) {
            guard let w = observed else { return }
            DispatchQueue.main.async { self.onChange(w, w.isKeyWindow) }
        }
    }
}

final class WindowProbeView: UIView {
    var onChange: ((UIWindow?) -> Void)?
    override func didMoveToWindow() {
        super.didMoveToWindow()
        onChange?(window)
    }
}

// MARK: - 文本输入焦点跟踪

/// 全局快捷键需要尊重文本输入焦点（201 / 202 / 203）：编辑文本时 Cmd+方向键 / Escape / Cmd+Return 不拦截。
@MainActor
final class TextInputFocusTracker {
    static let shared = TextInputFocusTracker()
    private var editing = Set<ObjectIdentifier>()
    var isEditing: Bool { !editing.isEmpty }

    private init() {
        let names: [Notification.Name] = [
            UITextView.textDidBeginEditingNotification, UITextView.textDidEndEditingNotification,
            UITextField.textDidBeginEditingNotification, UITextField.textDidEndEditingNotification
        ]
        for n in names {
            let isBegin = n == UITextView.textDidBeginEditingNotification || n == UITextField.textDidBeginEditingNotification
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] note in
                guard let obj = note.object else { return }
                let id = ObjectIdentifier(obj as AnyObject)
                Task { @MainActor in
                    if isBegin { self?.editing.insert(id) } else { self?.editing.remove(id) }
                }
            }
        }
    }
}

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
    @State private var windowID = "win-" + UUID().uuidString
    @State private var isKeyWindow = true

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
        .environment(\.windowID, windowID)
        .background {
            WindowAccessor { _, key in
                isKeyWindow = key
                if key { KeyboardCommandCenter.shared.activateWindow(windowID) }
            }
            .frame(width: 1, height: 1)
        }
        .overlay {
            // 副窗口同样在数据加载完成前阻断操作（F-001）
            if store.isLoading {
                LoadingGateView()
            }
        }
        .overlay(alignment: .bottom) {
            // 副窗口也显示本窗口触发的 toast（120）：只让当前 key window 显示。
            if isKeyWindow, let msg = store.toastMsg, !store.settings.performanceMode {
                Text(msg)
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .glassBar(18)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 36)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .allowsHitTesting(false)
            }
        }
        .onAppear {
            KeyboardCommandCenter.shared.activateWindow(windowID)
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
    private struct Entry {
        let owner: String
        let window: String
        let run: () -> Void
    }
    private var stacks: [String: [Entry]] = [:]
    /// 当前 key window 的 ID：多窗口下快捷键只发到焦点窗口，不再只看最后注册的 owner（116）。
    private(set) var activeWindow = "main"

    func activateWindow(_ id: String) {
        activeWindow = id
    }

    func set(_ action: KeyboardAction, owner: String, window: String = "main", _ run: @escaping () -> Void) {
        var list = stacks[action.rawValue] ?? []
        list.removeAll { $0.owner == owner && $0.window == window }
        list.append(Entry(owner: owner, window: window, run: run))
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
        // 文本输入聚焦时，方向键 / 退出 / 交卷快捷键让位给系统编辑（201 / 202 / 203）。
        if TextInputFocusTracker.shared.isEditing {
            switch action {
            case .submit, .prevQuestion, .nextQuestion, .escape:
                return
            default:
                break
            }
        }
        guard let list = stacks[action.rawValue], !list.isEmpty else { return }
        if let hit = list.last(where: { $0.window == activeWindow }) {
            hit.run()
        } else {
            list.last?.run()
        }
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
