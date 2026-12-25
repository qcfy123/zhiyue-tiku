//
//  CCodeView.swift
//  智阅题库 · 编程题（C 语言）作答区
//
//  导入 type=programming 的题目后，答题窗口变成代码编辑器：
//  等宽字体 + 行号槽，右下角「▶ 测试运行」玻璃按钮调用内嵌 picoc 解释器执行；
//  编译 / 运行报错时在代码中定位到行（行号槽标红 + 顶部错误横幅带源码行与尖号），
//  输出显示在下方面板，可一键复制。交卷 / 看解析后锁定编辑。
//
//  程序的标准输入走「运行输入」：解释器把 stdin 重定向到临时文件，运行前把这段文本写进去，
//  scanf / gets / getchar / fgets 读的就是它。输入要运行前填好——解释器没法在程序跑一半时
//  再接收键盘输入。源码里出现读输入的函数时，运行输入区自动展开，为空还会明确提示。
//
//  排版在这里，跑代码与结果归 CodeRunnerModel。
//

import SwiftUI

struct CodeAnswerView: View {
    @Environment(\.pal) private var pal
    @Binding var code: String
    /// 交卷 / 看解析后锁定编辑。
    var locked: Bool = false
    /// 程序的标准输入：题目 options[0] 是默认值，用户可以在「运行输入」里改。
    @Binding var stdin: String

    /// 运行状态与最近一次结果。
    @State private var runner: CodeRunnerModel
    /// 「运行输入」是否展开。
    @State private var showInput = false

    @MainActor
    init(code: Binding<String>, locked: Bool = false, stdin: Binding<String>) {
        _code = code
        _stdin = stdin
        _runner = State(initialValue: CodeRunnerModel())
        self.locked = locked
    }

    private var lines: [String] { code.components(separatedBy: "\n") }

    /// 源码里是否读标准输入：是的话把「运行输入」展开，并在为空时提醒。
    private var readsInput: Bool {
        guard let re = CodeAnswerView.inputRE else { return false }
        let ns = code as NSString
        return re.firstMatch(in: code, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private static let inputRE = try? NSRegularExpression(
        pattern: "\\b(scanf|gets|fgets|getchar|getc|fgetc|fread|getline)\\s*\\(")

    private var stdinEmpty: Bool {
        stdin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // ── 标题行 ──
            headerRow

            // ── 错误横幅：定位到行 ──
            if let o = runner.outcome, o.failed {
                errorBanner(o)
            }

            // ── 代码编辑器（行号 + 等宽）──
            editor
                .frame(minHeight: 220)
                .glassCard(14, tinted: false)

            // ── 运行输入（stdin）──
            inputSection

            // ── 运行按钮（右下角）──
            HStack {
                Spacer()
                runButton
            }

            // ── 输出面板 ──
            if let o = runner.outcome, runner.showOutput {
                outputPanel(o)
            }
        }
        .onAppear {
            // 题目本来就要输入（options[0] 给了样例）或代码里已经在读输入：默认展开，省一次点击。
            if readsInput || !stdinEmpty { showInput = true }
        }
        .onChange(of: readsInput) { _, need in
            if need { showInput = true }
        }
    }

    // MARK: 子视图

    private var headerRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.caption.bold())
                .foregroundColor(pal.primary)
            Text("C 语言作答区")
                .font(.subheadline.weight(.semibold))
            Text("· 支持 stdio/stdlib/string/math")
                .font(.caption2)
                .foregroundColor(.secondary)
            Spacer()
            if let o = runner.outcome {
                statusChip(o)
            }
        }
    }

    private var editor: some View {
        // 行号与正文放在同一个 UITextView 内绘制，滚动完全同步（034 / 215）；
        // 运行期间锁定编辑（036），同一错误行再次报错也会重新滚动定位（219）。
        CodeEditorView(text: $code,
                       locked: locked || runner.running,
                       errorLine: errLine,
                       scrollLine: runner.outcome?.errorLine,
                       scrollToken: runner.runSerial)
            .frame(minHeight: 220)
            .background(codeSurface, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(pal.line.opacity(0.5), lineWidth: 1)
            }
    }

    /// 代码 / 输出区的底色：深色主题用次级表面，浅色用填充色，和外层玻璃卡拉开一档。
    private var codeSurface: Color { pal.dark ? pal.surface2 : pal.fill }

    /// 需要标红的行号（只有失败时才标）。
    private var errLine: Int? {
        guard let o = runner.outcome, o.failed else { return nil }
        return o.errorLine
    }

    // MARK: - 运行输入

    /// 「运行输入」折叠区：展开后是多行输入框，内容就是程序的标准输入。
    /// 解释器读 stdin 读的是临时文件，没法在程序跑到一半时再敲键盘，
    /// 所以输入要在点「测试运行」之前填好——这里就是那个入口。
    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { showInput.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "text.cursor")
                        .font(.caption.bold())
                        .foregroundColor(pal.primary)
                    Text("运行输入")
                        .font(.caption.weight(.semibold))
                    // 代码里读输入、这里却是空的：直接点名，否则学生只会看到程序输出一团空。
                    if readsInput && stdinEmpty {
                        Text("程序要读输入，先填这里")
                            .font(.caption2)
                            .foregroundColor(pal.warn)
                    } else if !stdin.isEmpty {
                        Text(String(stdin.count) + " 字")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Image(systemName: showInput ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showInput {
                TextEditor(text: $stdin)
                    .font(.system(size: 13, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 64, maxHeight: 120)
                    .glassField(10)
                    .disabled(locked || runner.running)
                Text("程序里 scanf / gets / getchar / fgets 读的就是这里的内容：每行一条，相当于在终端里敲一行再回车。")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .glassCard(12)
    }

    private var runButton: some View {
        HStack(spacing: 8) {
            if runner.running {
                Button {
                    runner.cancel()
                } label: {
                    Label("停止等待", systemImage: "stop.fill")
                }
                .buttonStyle(GlassCTAStyle(prominent: false))
                .accessibilityLabel("停止等待运行")
            }
            Button {
                runner.run(code, stdin: stdin)
            } label: {
                HStack(spacing: 7) {
                    if runner.running {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .scaleEffect(0.8)
                            .tint(.white)
                        Text("运行中…")
                    } else {
                        Image(systemName: "play.fill")
                        Text("测试运行")
                    }
                }
                .frame(minWidth: 96)
            }
            .buttonStyle(GlassCTAStyle(prominent: true))
            .disabled(runner.running || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func statusChip(_ o: CRunOutcome) -> some View {
        let ok = !o.failed
        return HStack(spacing: 4) {
            Image(systemName: ok ? "checkmark.circle.fill" : (o.timedOut ? "clock.badge.xmark" : "xmark.octagon.fill"))
            Text(o.timedOut ? "超时" : (ok ? "运行成功" : "有错误"))
        }
        .font(.caption2.weight(.semibold))
        .foregroundColor(ok ? pal.ok : pal.bad)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .glassEffect(.clear.tint((ok ? pal.ok : pal.bad).opacity(0.22)), in: Capsule())
    }

    /// 错误横幅标题文案（抽成独立函数 + 显式 String，避免 SwiftUI 类型检查器超时）
    private func bannerTitle(_ o: CRunOutcome) -> String {
        if o.timedOut {
            return "运行超时：程序可能陷入死循环（已强制停止）"
        }
        if let l = o.errorLine {
            var colText = ""
            if let c = o.errorCol { colText = " · 第 \(c) 列" }
            let reason = o.errorMessage ?? "运行出错"
            return "第 \(l) 行\(colText)：\(reason)"
        }
        return "运行出错：" + (o.errorMessage ?? o.output)
    }

    private func errorBanner(_ o: CRunOutcome) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(pal.bad)
                Text(bannerTitle(o))
                    .font(.caption.weight(.semibold))
                    .lineLimit(3)
                Spacer()
                GlassIconButton(system: runner.showOutput ? "chevron.up" : "chevron.down") {
                    withAnimation { runner.showOutput.toggle() }
                }
            }
            errorSourceLine(o)
        }
        .foregroundColor(pal.bad)
        .padding(10)
        .glassEffect(.regular.tint(pal.bad.opacity(0.16)),
                     in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// 出错的源码行 + 尖号定位（单独拆出，降低 errorBanner 复杂度）
    @ViewBuilder
    private func errorSourceLine(_ o: CRunOutcome) -> some View {
        if let l = o.errorLine, l >= 1, l <= lines.count {
            let src: String = lines[l - 1]
            let caret: String = {
                if let c = o.errorCol, c >= 1 {
                    return String(repeating: " ", count: c - 1) + "^"
                }
                return ""
            }()
            VStack(alignment: .leading, spacing: 0) {
                Text(src.isEmpty ? " " : src)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(pal.bad)
                if !caret.isEmpty {
                    Text(caret)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(pal.bad)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(pal.bad.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func outputPanel(_ o: CRunOutcome) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "terminal")
                    .font(.caption)
                    .foregroundColor(pal.primary)
                Text("运行输出")
                    .font(.caption.weight(.semibold))
                if o.exitCode != 0 && !o.timedOut {
                    Text("exit " + String(o.exitCode))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Spacer()
                GlassSmallButton(title: "复制", icon: "doc.on.doc") {
                    runner.copyOutput()
                }
            }
            // 这次运行没喂任何输入：程序里的 scanf 会立刻读到文件末尾（EOF），
            // 输出看着像「没读进来」，这里把原因说清楚。
            if readsInput && stdinEmpty {
                Text("这次运行的「运行输入」是空的：程序里的 scanf / gets 会立刻读到末尾（EOF），拿到 0 或空串。需要输入时请在上面填好再运行。")
                    .font(.caption2)
                    .foregroundColor(pal.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                Text(o.output.isEmpty ? "(无输出)" : o.output)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundColor(o.output.isEmpty ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(maxHeight: 180)
            .background(codeSurface, in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(10)
        .glassCard(14)
    }
}


/// 单 UITextView 代码编辑器：行号槽与错误行高亮由同一 text storage 布局绘制，
/// 与正文滚动天然同步（034 / 215）；支持错误行跳转（含重复行号，219）。
private struct CodeEditorView: UIViewRepresentable {
    @Binding var text: String
    var locked: Bool
    var errorLine: Int?
    var scrollLine: Int?
    var scrollToken: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> LineNumberTextView {
        let v = LineNumberTextView()
        v.font = UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        v.backgroundColor = .clear
        v.textColor = .label
        v.isEditable = !locked
        v.isSelectable = true
        v.autocorrectionType = .no
        v.autocapitalizationType = .none
        v.spellCheckingType = .no
        v.smartQuotesType = .no
        v.smartDashesType = .no
        v.smartInsertDeleteType = .no
        v.keyboardType = .asciiCapable
        v.textContainerInset = UIEdgeInsets(top: 10, left: 48, bottom: 10, right: 8)
        v.textContainer.lineFragmentPadding = 0
        v.delegate = context.coordinator
        v.text = text
        v.errorLine = errorLine
        return v
    }

    func updateUIView(_ uiView: LineNumberTextView, context: Context) {
        context.coordinator.parent = self
        if uiView.text != text { uiView.text = text }
        if uiView.isEditable == locked { uiView.isEditable = !locked }
        if uiView.errorLine != errorLine {
            uiView.errorLine = errorLine
            uiView.setNeedsDisplay()
        }
        // 每次运行（scrollToken 变化）都尝试定位，即使错误行号与上次相同（219）。
        if context.coordinator.lastScrollToken != scrollToken {
            context.coordinator.lastScrollToken = scrollToken
            if let line = scrollLine {
                DispatchQueue.main.async { uiView.scrollToLine(line) }
            }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CodeEditorView
        var lastScrollToken = -1
        init(_ parent: CodeEditorView) { self.parent = parent }
        func textViewDidChange(_ textView: UITextView) {
            let t = textView.text ?? ""
            if parent.text != t { parent.text = t }
            textView.setNeedsDisplay()
        }
    }
}

private final class LineNumberTextView: UITextView {
    var errorLine: Int?

    override func layoutSubviews() {
        super.layoutSubviews()
        setNeedsDisplay()
    }

    func scrollToLine(_ line: Int) {
        let ns = text as NSString
        guard line >= 1, ns.length > 0 else { return }
        var current = 1
        var idx = 0
        while current < line && idx < ns.length {
            let r = ns.range(of: "\n", options: [], range: NSRange(location: idx, length: ns.length - idx))
            if r.location == NSNotFound { break }
            idx = r.location + r.length
            current += 1
        }
        if idx >= ns.length { idx = max(0, ns.length - 1) }
        let range = NSRange(location: idx, length: idx < ns.length ? 1 : 0)
        scrollRangeToVisible(range)
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { super.draw(rect); return }
        let ns = text as NSString
        let inset = textContainerInset
        let lm = layoutManager
        let container = textContainer
        // 1) 错误行整行浅红底
        if let err = errorLine, err >= 1, ns.length > 0 {
            if let y = yOffset(forLine: err, ns: ns, lm: lm, container: container) {
                ctx.setFillColor(UIColor.systemRed.withAlphaComponent(0.14).cgColor)
                ctx.fill(CGRect(x: 0, y: y + inset.top, width: bounds.width, height: font?.lineHeight ?? 17))
            }
        }
        super.draw(rect)
        // 2) 行号（与正文同一布局坐标，滚动完全同步）
        let text = ns
        guard text.length > 0 else {
            drawNumber(1, y: inset.top, color: .secondaryLabel)
            return
        }
        let visibleGlyphs = lm.glyphRange(forBoundingRect: rect, in: container)
        let para = NSMutableParagraphStyle()
        para.alignment = .right
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: UIColor.secondaryLabel,
            .paragraphStyle: para
        ]
        let errAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: UIColor.systemRed,
            .paragraphStyle: para
        ]
        var lineNo = 1
        var countedTo = 0
        var lineStarts: [Int] = [0]
        // 预计算每行起始字符（代码通常几十到几百行，线性扫描足够）
        var i = 0
        while i < text.length {
            if text.character(at: i) == 10 { lineStarts.append(i + 1) }
            i += 1
        }
        if visibleGlyphs.length > 0 {
            lm.enumerateLineFragments(forGlyphRange: visibleGlyphs) { _, usedRect, _, glyphRange, _ in
                let charIdx = lm.characterIndexForGlyph(at: glyphRange.location)
                // 二分找行号
                var lo = 0, hi = lineStarts.count - 1
                while lo < hi {
                    let mid = (lo + hi + 1) / 2
                    if lineStarts[mid] <= charIdx { lo = mid } else { hi = mid - 1 }
                }
                lineNo = lo + 1
                let y = usedRect.origin.y + inset.top
                let color: UIColor = (self.errorLine == lineNo) ? .systemRed : .secondaryLabel
                let a = (self.errorLine == lineNo) ? errAttrs : attrs
                let s = String(lineNo) as NSString
                let size = s.size(withAttributes: a)
                let x = inset.left - 10 - size.width
                s.draw(at: CGPoint(x: max(2, x), y: y + (usedRect.height - size.height) / 2), withAttributes: a)
                _ = color
            }
        }
    }

    private func drawNumber(_ n: Int, y: CGFloat, color: UIColor) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: color
        ]
        let s = String(n) as NSString
        let size = s.size(withAttributes: attrs)
        s.draw(at: CGPoint(x: max(2, textContainerInset.left - 10 - size.width), y: y), withAttributes: attrs)
    }

    private func yOffset(forLine target: Int, ns: NSString, lm: NSLayoutManager, container: NSTextContainer) -> CGFloat? {
        guard target >= 1, ns.length > 0 else { return nil }
        var line = 1
        var idx = 0
        while line < target && idx < ns.length {
            let r = ns.range(of: "\n", options: [], range: NSRange(location: idx, length: ns.length - idx))
            if r.location == NSNotFound { return nil }
            idx = r.location + r.length
            line += 1
        }
        if idx >= ns.length { return nil }
        let glyph = lm.glyphIndexForCharacter(at: idx)
        let rect = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return rect.origin.y
    }
}
