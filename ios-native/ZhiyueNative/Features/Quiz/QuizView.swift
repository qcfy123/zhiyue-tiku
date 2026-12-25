//
//  QuizView.swift
//  智阅题库 · 练习 / 考试页
//
//  视图只排版与绑定：会话、答案、计时、存档、AI 复核与交卷都在 QuizViewModel 里。
//

import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

struct QuizView: View {
    let paper: Paper
    let mode: String
    let source: PracticeSource?

    @Environment(AppStore.self) private var store
    @Environment(\.windowID) private var windowID
    @Environment(\.dismiss) private var dismiss
    /// 视图模型要拿 store 才能建：环境值在 body 之后才有，只能进页时创建。
    @State private var vm: QuizViewModel?

    init(paper: Paper, mode: String, source: PracticeSource? = nil) {
        self.paper = paper
        self.mode = mode
        self.source = source
    }

    var body: some View {
        Group {
            if let vm {
                QuizStage(vm: vm)
            } else {
                Color.clear.pageBG()
            }
        }
        .onAppear {
            if vm == nil {
                let model = QuizViewModel(paper: paper, mode: mode, store: store, source: source,
                                          windowID: windowID)
                model.requestExit = { dismiss() }
                vm = model
            }
            vm?.onAppear()
        }
        .onDisappear {
            vm?.onDisappear()
        }
    }
}

/// 答题主体：练习 / 考试两种模式共用一套版面，差别只在标题、计时与是否即时判分。
private struct QuizStage: View {
    @Bindable var vm: QuizViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pal) private var pal

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// 拍照答题的呈现状态：相机、相册、待处理的那张照片与它对应的题目。
    @State private var showCamera = false
    @State private var showAlbum = false
    @State private var albumItem: PhotosPickerItem?
    @State private var pendingImage: UIImage?
    @State private var pendingQuestion: Question?
    /// 外接键盘：在选择题上下键移动焦点、空格选中（输入文字时不拦截）。
    @State private var keyFocus = 0
    @FocusState private var choiceFocused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var showCameraDenied = false

    var body: some View {
        Group {
            if let rec = vm.result {
                ResultView(record: rec, onDone: { dismiss() }, onRetry: { vm.restart() })
            } else {
                quizBody
                    .sheet(item: $vm.aiCtx) { ctx in
                        AITutorView(ctx: ctx, settings: vm.settings)
                            .environment(\.flowBG, false)
                    }
            }
        }
        .sheet(isPresented: $vm.showNav) { navSheet }
        .alert("数据已更新", isPresented: $vm.showDataChangedAlert) {
            Button("返回") { dismiss() }
        } message: {
            Text("题库或学习数据已在其他窗口被恢复 / 同步更新，本页持有的旧题目快照已失效，请返回后重新进入。")
        }
        .onChange(of: scenePhase) { _, phase in
            vm.handleScenePhase(phase)
        }
    }

    // MARK: - 主体

    private var quizBody: some View {
        GeometryReader { outer in
            VStack(spacing: 0) {
                header
                if !vm.session.isEmpty {
                    GlassProgressBar(value: Double(min(vm.index + 1, vm.session.count)),
                                     total: Double(vm.session.count))
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }
                // 卡片一直铺到屏幕最底：滚动区自己吃掉底部安全区，「上一题 / 下一题」浮在卡片上，
                // 按钮下面不再露出一条页面底色。
                GeometryReader { g in
                    ScrollView {
                        VStack(spacing: 12) {
                            if let q = vm.currentQuestion { questionCard(q, minHeight: g.size.height) }
                        }
                        .padding(.horizontal, 16)
                    }
                    .overlay(alignment: .bottom) {
                        footer.padding(.bottom, outer.safeAreaInsets.bottom)
                    }
                }
                .ignoresSafeArea(.container, edges: .bottom)
            }
        }
        .pageBG()
        .navigationTitle(vm.isPractice ? "练习模式" : "考试模式")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Label(vm.isPractice ? "即时判分" : "限时 " + String(max(1, vm.total / 60)) + " 分钟",
                  systemImage: vm.isPractice ? "bolt" : "timer")
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            if vm.submitting && vm.reviewTotal > 0 {
                Text("AI 复核 " + String(vm.reviewDone) + "/" + String(vm.reviewTotal))
                    .font(.caption2).foregroundColor(.secondary)
            }
            // 计时文字单独成 View：每秒只刷新这一小块，题干 / 选项 / 解析不跟着重算。
            QuizTimerText(vm: vm)
            if vm.showNavButton {
                GlassIconButton(system: "square.grid.3x3") { vm.showNav = true }
                    .accessibilityLabel("题号")
            }
            // 交卷进行中再存进度没意义：藏起来给「跳过 AI」腾地方，窄屏上不挤。
            if !vm.submitting {
                GlassSmallButton(title: "保存", icon: "square.and.arrow.down") { vm.saveProgress() }
            }
            if vm.submitting {
                GlassSmallButton(title: "跳过 AI", disabled: vm.skipAI) { vm.skipAIReview() }
            }
            GlassSmallButton(title: vm.submitting ? "交卷中…" : (vm.isPractice ? "完成" : "交卷"),
                             prominent: true, disabled: vm.submitting) { vm.requestSubmit() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassBar(16)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .alert("确认交卷？", isPresented: $vm.showSubmitAlert) {
            Button("交卷") { vm.submit() }
            Button("继续作答", role: .cancel) {}
        } message: {
            Text("还有 " + String(vm.unansweredCount) + " 题未作答。")
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button { vm.goPrev() } label: {
                Label("上一题", systemImage: "chevron.left")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(GlassCTAStyle(prominent: false))
            .disabled(!vm.canGoPrev)

            Button { vm.goNext() } label: {
                Label("下一题", systemImage: "chevron.right")
                    .labelStyle(.titleAndIcon)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(GlassCTAStyle(prominent: true))
            .disabled(!vm.canGoNext)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
        .alert("发现未完成的作答", isPresented: $vm.showResumeAlert) {
            Button("继续作答") { vm.resumeSaved() }
            Button("重新开始", role: .destructive) { vm.restartFresh() }
            Button("返回", role: .cancel) {
                vm.cancelResume()
                dismiss()
            }
        } message: {
            Text("这套卷子上次保存过作答进度：可以继续作答，或清除进度重新开始。")
        }
    }

    // MARK: - 题卡

    private func questionCard(_ q: Question, minHeight: CGFloat) -> some View {
        // 当前题的已选字母只算一次，每个选项复用同一份集合。
        let chosen = vm.chosenLetters(q)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("第 " + String(vm.index + 1) + " 题")
                    .font(.subheadline.bold())
                    .foregroundColor(pal.primary)
                GlassTag(text: q.type.short)
                GlassTag(text: String(format: "%.0f 分", q.score > 0 ? q.score : 5))
                Spacer(minLength: 4)
                GlassChip(text: vm.flagged.contains(q.id) ? "已标记" : "标记",
                          on: vm.flagged.contains(q.id)) { vm.toggleFlag(q) }
            }

            MarkupText(raw: q.question, size: vm.settings.fontSize, weight: .medium, imageHint: false)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            MarkupImages(raw: q.question)

            // 编程题的题干自带代码片段：给一个「复制题目」，要拿去别处跑或问 AI 时不用手敲。
            if q.type == .programming {
                HStack {
                    Spacer()
                    GlassSmallButton(title: "复制题目", icon: "doc.on.doc") { vm.copyQuestion(q) }
                }
            }

            switch q.type {
            case .single, .multi:
                choiceKeyboard(VStack(spacing: 8) {
                    ForEach(Array(q.options.enumerated()), id: \.offset) { pair in
                        let letter = Grader.letters[min(pair.offset, Grader.letters.count - 1)]
                        optionRow(q, letter: letter, text: pair.element,
                                  chosen: chosen.contains(letter))
                    }
                }, count: q.options.count, q: q)
            case .judge:
                choiceKeyboard(VStack(spacing: 8) {
                    optionRow(q, letter: "A", text: "正确", chosen: vm.answer(q) == "true")
                    optionRow(q, letter: "B", text: "错误", chosen: vm.answer(q) == "false")
                }, count: 2, q: q)
            case .fill:
                VStack(spacing: 8) {
                    ForEach(0..<vm.blankCount(q), id: \.self) { i in
                        HStack(spacing: 8) {
                            Text("第 " + String(i + 1) + " 空")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .frame(width: 52, alignment: .leading)
                            TextField("填空", text: vm.blankBinding(q, i))
                                .glassField(10)
                                .disabled(vm.revealed.contains(q.id))
                        }
                    }
                }
            case .shortAnswer:
                VStack(alignment: .leading, spacing: 10) {
                    TextEditor(text: vm.answerBinding(q))
                        .frame(minHeight: 120)
                        .scrollContentBackground(.hidden)
                        .glassField(10)
                        .disabled(vm.revealed.contains(q.id))

                    // 看解析之后作答已锁定：拍照入口收起来，照片只读。
                    if !vm.revealed.contains(q.id) { photoAnswerRow(q) }

                    if !vm.photos(of: q).isEmpty {
                        if vm.revealed.contains(q.id) {
                            PhotoStrip(names: vm.photos(of: q))
                        } else {
                            PhotoStrip(names: vm.photos(of: q)) { vm.removePhoto($0, from: q) }
                        }
                    }
                }
            case .programming:
                CodeAnswerView(code: vm.answerBinding(q),
                               locked: vm.revealed.contains(q.id) || vm.submitting || vm.dataChanged,
                               stdin: vm.runInputBinding(q))
                    // 换题时重建：上一题的运行结果与「运行输入」展开状态不该带过来。
                    .id(q.id)
            }

            if vm.isPractice, !vm.revealed.contains(q.id), vm.needsConfirm(q) { confirmButton(q) }

            if vm.revealed.contains(q.id) {
                if vm.aiBusy.contains(q.id) {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("🤖 AI 正在复核本题…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                feedbackCard(q)
            }

            if isPad { handwritingSection }
        }
        .padding(16)
        // 底部多留一截：浮在卡片上的「上一题 / 下一题」不会压住最后一行内容
        .padding(.bottom, 88)
        // 卡片至少铺满滚动可视区：底部一直顶到屏幕边，不再露出页面底色
        .frame(minHeight: minHeight, alignment: .top)
        .glassCard(14)
        // 提交 / 批阅窗口内统一锁定本题所有作答控件（026）。
        .disabled(vm.submitting || vm.dataChanged)
    }

    private func choiceKeyboard<Content: View>(_ content: Content, count: Int, q: Question) -> some View {
        content
            .focusable()
            .focused($choiceFocused)
            .onAppear {
                keyFocus = 0
                choiceFocused = true
            }
            .onChange(of: q.id) { _, _ in
                keyFocus = 0
                choiceFocused = true
            }
            .onKeyPress(.space) {
                guard !vm.revealed.contains(q.id), vm.result == nil, count > 0,
                      keyFocus >= 0, keyFocus < count else { return .ignored }
                vm.choose(q, Grader.letters[min(keyFocus, Grader.letters.count - 1)])
                return .handled
            }
            .onKeyPress(.downArrow) {
                keyFocus = min(max(0, count - 1), keyFocus + 1)
                return .handled
            }
            .onKeyPress(.upArrow) {
                keyFocus = max(0, keyFocus - 1)
                return .handled
            }
    }

    private func optionRow(_ q: Question, letter: Character, text: String, chosen: Bool) -> some View {
        let idx = Grader.letters.firstIndex(of: letter) ?? 0
        let kFocus = choiceFocused && keyFocus == idx && !vm.revealed.contains(q.id)
        return GlassOptionRow(letter: String(letter), text: text,
                              state: vm.optionState(q, letter: letter, chosen: chosen),
                              chosen: chosen, fontSize: vm.settings.fontSize) { vm.choose(q, letter) }
            .overlay {
                if kFocus {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(pal.primary, lineWidth: 2)
                }
            }
            .disabled(vm.revealed.contains(q.id) || vm.result != nil)
    }

    private func confirmButton(_ q: Question) -> some View {
        Button { vm.confirm(q) } label: {
            Label("确认本题并看解析", systemImage: "checkmark.circle")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(GlassCTAStyle(prominent: false))
        .disabled(vm.aiBusy.contains(q.id) || vm.submitting)
    }

    private func feedbackCard(_ q: Question) -> some View {
        let r = vm.effectResult(q)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: r.needManual ? "person.crop.circle.badge.questionmark"
                                              : (r.correct == true ? "checkmark.circle.fill" : "xmark.circle.fill"))
                    .foregroundColor(r.needManual ? pal.warn : (r.correct == true ? pal.ok : pal.bad))
                Text(r.needManual ? "待人工批阅"
                                  : (r.correct == true ? "回答正确" : (r.partial ? "部分得分" : "回答错误")))
                    .font(.subheadline.bold())
                Spacer()
                if !r.needManual {
                    Text(String(format: "%.1f / %.1f 分", r.got, r.full))
                        .font(.footnote.bold())
                        .foregroundColor(.secondary)
                }
            }
            if !r.note.isEmpty {
                Text(r.note).font(.footnote).foregroundColor(.secondary)
            }
            answerLine("正确答案", r.answerDisplay, bold: true)
            answerLine("你的作答", r.userDisplay)
            if vm.settings.practice.showExplanation, !q.explanation.isEmpty {
                Divider()
                Text("解析").font(.caption).foregroundColor(.secondary)
                MarkupText(raw: q.explanation)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !r.matched.isEmpty {
                Text("命中关键词：" + r.matched.joined(separator: "、"))
                    .font(.caption2)
                    .foregroundColor(pal.ok)
            }
            if let hint = vm.aiHint(q) {
                Label(hint, systemImage: "lightbulb")
                    .font(.caption2)
                    .foregroundColor(pal.warn)
            }
            HStack(spacing: 8) {
                GlassSmallButton(title: vm.settings.ai.model.isEmpty ? "AI 讲解（先在设置里配置）" : "AI 讲解",
                                 icon: "sparkles") { vm.openAIExplain(q) }
                GlassSmallButton(title: vm.genBusy ? "生成中…" : "AI 同类题",
                                 icon: "wand.and.stars", disabled: vm.genBusy) { vm.genSimilar(q) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.clear.tint(pal.surface2), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// 判分卡里的「标签 + 内容」一行。
    private func answerLine(_ title: String, _ raw: String, bold: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(title).font(.caption).foregroundColor(.secondary)
            MarkupText(raw: raw).font(bold ? .footnote.weight(.semibold) : .footnote)
        }
    }

    // MARK: - 拍照答题

    /// 简答题的拍照入口：拍照 / 从相册选；拿到照片后弹窗决定「只存照片 / 只识别文字 / 两者都留」。
    private func photoAnswerRow(_ q: Question) -> some View {
        HStack(spacing: 8) {
            if CameraPicker.isAvailable {
                GlassSmallButton(title: "拍照答题", icon: "camera") { requestCamera() }
            }
            GlassSmallButton(title: "从相册选择", icon: "photo") { showAlbum = true }
            if vm.ocrBusyIds.contains(q.id) {
                ProgressView().controlSize(.small)
                Text("识别中…").font(.caption2).foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { img in
                showCamera = false
                if let img {
                    pendingImage = img
                    pendingQuestion = q
                }
            }
        }
        .alert("需要相机权限", isPresented: $showCameraDenied) {
            Button("前往设置") {
                if let u = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(u)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("相机权限已关闭或受限，请在系统设置里允许智阅题库使用相机。")
        }
        .photosPicker(isPresented: $showAlbum, selection: $albumItem, matching: .images)
        .onChange(of: albumItem) { _, item in
            guard let item else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                albumItem = nil
                if let data, let img = UIImage(data: data) {
                    pendingImage = img
                    pendingQuestion = q
                }
            }
        }
        .confirmationDialog("这张照片要怎么处理？",
                            isPresented: Binding(get: { pendingImage != nil },
                                                 set: { if !$0 { pendingImage = nil; pendingQuestion = nil } }),
                            titleVisibility: .visible) {
            Button("只存照片") { applyPending(keepPhoto: true, recognize: false) }
            Button("只识别文字") { applyPending(keepPhoto: false, recognize: true) }
            Button("照片和文字都留") { applyPending(keepPhoto: true, recognize: true) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("识别在本机离线完成。公式里的根号、分式、上下标这类符号可能认不准，可以只存照片对照。")
        }
    }

    private func requestCamera() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            showCamera = true
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                Task { @MainActor in
                    if ok { showCamera = true } else { showCameraDenied = true }
                }
            }
        default:
            showCameraDenied = true
        }
    }

    private func applyPending(keepPhoto: Bool, recognize: Bool) {
        guard let img = pendingImage, let q = pendingQuestion else { return }
        pendingImage = nil
        pendingQuestion = nil
        vm.attachPhoto(img, to: q, keepPhoto: keepPhoto, recognize: recognize)
    }

    // MARK: - 手写区（iPad）

    private var handwritingSection: some View {
        // 读一次 revision：模型侧清空 / 恢复 / 重置后画布要立刻回写，不能等翻页才生效。
        let _ = vm.hand.revision
        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                GlassSegmented(values: HandwritingModel.Page.allCases,
                               label: { $0.rawValue }, selection: handPage)
                    .frame(maxWidth: 170)
                Text("双指拖动平移 · 捏合缩放")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Spacer()
                GlassSmallButton(title: "清空本页", icon: "trash") { vm.hand.clearCurrent() }
            }
            // 工具行：钢笔 / 橡皮切换 + 粗细滑杆。
            HStack(spacing: 10) {
                ForEach(HandwritingModel.Tool.allCases) { t in
                    GlassChip(text: t.rawValue, on: vm.hand.tool == t) { vm.hand.tool = t }
                }
                GlassSlider(value: handWidth, range: 2...40)
                    .frame(maxWidth: 200)
                Text(String(format: "%.0f", handWidth.wrappedValue))
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(width: 26, alignment: .leading)
                Spacer()
            }
            HandwritingCanvas(model: vm.hand, page: vm.hand.page,
                              penOnly: vm.settings.handPenOnly)
                .frame(minHeight: 320)
                .background(pal.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(pal.line, lineWidth: 1)
                }
        }
    }

    private var handPage: Binding<HandwritingModel.Page> {
        Binding(get: { vm.hand.page }, set: { v in vm.hand.page = v })
    }

    /// 粗细滑杆作用于当前工具：橡皮宽度或笔尖宽度。
    private var handWidth: Binding<Double> {
        Binding(get: { vm.hand.tool == .eraser ? vm.hand.eraserWidth : vm.hand.penWidth },
                set: { v in
                    if vm.hand.tool == .eraser { vm.hand.eraserWidth = v } else { vm.hand.penWidth = v }
                })
    }

    // MARK: - 题号抽屉

    private var navSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                    ForEach(Array(vm.session.enumerated()), id: \.element.id) { pair in
                        let current = pair.offset == vm.index
                        Button {
                            vm.jump(to: pair.offset)
                            vm.showNav = false
                        } label: {
                            Text(String(pair.offset + 1))
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 48, height: 40)
                                .glassEffect(cellGlass(pair.element, current: current),
                                             in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(current ? Color.white.opacity(0.5) : Color.clear, lineWidth: 1)
                                }
                                .foregroundColor(current ? .white : .primary)
                        }
                        .buttonStyle(GlassPressStyle(scale: 0.92))
                    }
                }
                .padding(16)
            }
            .navigationTitle("题号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    GlassIconButton(system: "xmark", inToolbar: true) { vm.showNav = false }
                }
            }
            .environment(\.flowBG, false)
        }
    }

    /// 题号格配色：当前题染主题色，标记 / 已答 / 未答各染一档。
    private func cellGlass(_ q: Question, current: Bool) -> Glass {
        if current { return .regular.tint(pal.primary) }
        if vm.flagged.contains(q.id) { return .regular.tint(pal.warn.opacity(0.25)) }
        if vm.answered(q) { return .regular.tint(pal.primary.opacity(0.16)) }
        return .regular.tint(pal.fill)
    }
}

/// 计时文字独立订阅时间：只有这个小视图读 elapsed / remaining，
/// 计时每秒变化时不会让 QuizStage 的题干、选项、解析卡片一起重算。
private struct QuizTimerText: View {
    let vm: QuizViewModel
    @Environment(\.pal) private var pal

    var body: some View {
        // 考试只剩最后一分钟时倒计时转红，提醒该交卷了。
        Text(vm.isPractice ? Clock.mmss(vm.elapsed) : Clock.mmss(vm.remaining))
            .font(.system(.footnote, design: .monospaced))
            .foregroundColor(!vm.isPractice && vm.remaining <= 60 ? pal.bad : .primary)
            .contentTransition(.numericText())
    }
}
