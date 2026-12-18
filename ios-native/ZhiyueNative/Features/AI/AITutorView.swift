//
//  AITutorView.swift
//  智阅题库 · AI 讲解 / 自由会话
//
//  气泡、输入条与自动滚动；状态和动作都在 AITutorViewModel 里。
//  气泡与输入条一律用官方 glassEffect / GlassEffectContainer，不自绘玻璃。
//

import SwiftUI
import UIKit

struct AITutorView: View {
    /// 题目讲解上下文；自由会话为 nil。
    private let ctx: AIContext?
    /// 自由会话 id（AppStore.newFreeChatId() 或历史会话续聊）。
    private let freeSessionId: String?
    private let settings: Settings

    @Environment(AppStore.self) private var store
    /// 进页收起标签栏的申请标识：对话页要整屏，标签栏会盖住底部的输入条与发送键。
    @State private var tabBarOwner = "ai-" + UUID().uuidString

    init(ctx: AIContext, settings: Settings) {
        self.ctx = ctx
        self.freeSessionId = nil
        self.settings = settings
    }

    init(freeSessionId: String, settings: Settings) {
        self.ctx = nil
        self.freeSessionId = freeSessionId
        self.settings = settings
    }

    var body: some View {
        // store 只能从环境里取，视图的 init 拿不到，所以套一层把 ViewModel 交给 @State 托管。
        AITutorContent(vm: AITutorViewModel(store: store, ctx: ctx,
                                            freeSessionId: freeSessionId, settings: settings))
            .onAppear { store.hideTabBar(tabBarOwner) }
            .onDisappear { store.showTabBar(tabBarOwner) }
    }
}

/// 输入条高度回传：对话内容末尾要垫出同样高度，滚到最底时最后一条不会被悬浮输入条盖住。
private struct InputBarHeightKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct AITutorContent: View {
    @State private var vm: AITutorViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pal) private var pal
    /// 清空确认弹窗：纯呈现状态，留在视图里。
    @State private var confirmClear = false
    /// 悬浮输入条的高度（含外边距）：对话区末尾按它垫空位。
    @State private var inputBarHeight: CGFloat = 64
    /// 滚到底部的锚点。
    private let bottomID = "ai-chat-bottom"

    init(vm: AITutorViewModel) {
        _vm = State(initialValue: vm)
    }

    var body: some View {
        @Bindable var vm = vm
        NavigationStack {
            ZStack(alignment: .bottom) {
                chatList(clearance: inputBarHeight + 12)
                // 输入条悬浮在对话上：底下垫出安全区与间距，内容从它下面滚过、玻璃会糊掉背后的字。
                inputBar($vm.input)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                    .background {
                        GeometryReader { g in
                            Color.clear.preference(key: InputBarHeightKey.self, value: g.size.height)
                        }
                    }
            }
            .pageBG()
            .onPreferenceChange(InputBarHeightKey.self) { inputBarHeight = $0 }
            .navigationTitle(vm.titleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    GlassIconButton(system: "xmark", inToolbar: true) { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    GlassIconButton(system: "trash", inToolbar: true) { confirmClear = true }
                        .disabled(vm.bubbles.isEmpty)
                }
            }
            .alert("清空本对话？", isPresented: $confirmClear) {
                Button("清空", role: .destructive) { vm.clearChat() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只清除本会话的 AI 聊天记录，题目和作答不受影响。")
            }
            .task {
                vm.hydrate()
                vm.start()
            }
        }
    }

    // MARK: - 对话区

    private func chatList(clearance: CGFloat) -> some View {
        ScrollViewReader { sp in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if vm.rounds > 0 {
                        Text("接着上次的对话继续问，历史已恢复。")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    // 容器间距小于气泡间距：相邻气泡各自成块，只共享玻璃渲染。
                    GlassEffectContainer(spacing: 8) {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(vm.bubbles) { b in
                                bubble(b).id(b.id)
                            }
                        }
                    }
                    if vm.busy {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("思考中…").font(.caption).foregroundColor(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    // 输入条是悬浮在对话上的：末尾垫出同样高度，最后一条能完整滚到输入条上方。
                    Color.clear
                        .frame(height: clearance)
                        .id(bottomID)
                }
                .padding(14)
            }
            .onAppear { scrollToBottom(sp, animated: false) }
            .onChange(of: vm.bubbles.count) { _, _ in
                // 新气泡出现就滚到最新一条。
                scrollToBottom(sp, animated: true)
            }
            // 流式回复时文本会一段段变长：跟着滚到底，最新一行不会被输入条挡住。
            .onChange(of: vm.bubbles.last?.text.count) { _, _ in
                scrollToBottom(sp, animated: false)
            }
            .onChange(of: vm.busy) { _, _ in
                scrollToBottom(sp, animated: true)
            }
        }
    }

    /// 滚到对话末尾（锚点是输入条上方垫出的那块空位）。
    private func scrollToBottom(_ sp: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.18)) { sp.scrollTo(bottomID, anchor: .bottom) }
        } else {
            sp.scrollTo(bottomID, anchor: .bottom)
        }
    }

    @ViewBuilder
    private var header: some View {
        if let ctx = vm.ctx {
            VStack(alignment: .leading, spacing: 4) {
                Text(ctx.label + " · " + ctx.question.type.short)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                MarkupText(raw: ctx.question.question)
                    .font(.footnote)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .glassCard(10)
        }
    }

    private func bubble(_ b: AITutorViewModel.Bubble) -> some View {
        HStack(spacing: 0) {
            if b.mine { Spacer(minLength: 44) }
            Text(b.text.isEmpty ? " " : b.text)
                .font(.system(size: 15))
                .textSelection(.enabled)
                .foregroundColor(b.failed ? pal.bad : (b.mine ? .white : .primary))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .glassEffect(bubbleGlass(b), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = b.text
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                    }
                }
            if !b.mine { Spacer(minLength: 44) }
        }
        .frame(maxWidth: .infinity, alignment: b.mine ? .trailing : .leading)
    }

    /// 气泡玻璃：我的染主题色，失败的染警示色，其余走纯玻璃。
    private func bubbleGlass(_ b: AITutorViewModel.Bubble) -> Glass {
        if b.failed { return .regular.tint(pal.bad.opacity(0.28)) }
        return b.mine ? .regular.tint(pal.primary) : .regular
    }

    // MARK: - 输入条

    private func inputBar(_ text: Binding<String>) -> some View {
        // 输入框与发送键都是玻璃：套一层容器，贴得近时融成一块。
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 8) {
                TextField("继续追问…", text: text, axis: .vertical)
                    .lineLimit(1...4)
                    .glassField(12)
                Button {
                    vm.send(vm.input)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .glassEffect(.regular.tint(pal.primary), in: Circle())
                }
                .buttonStyle(GlassPressStyle(scale: 0.88))
                .disabled(vm.busy || vm.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }
}
