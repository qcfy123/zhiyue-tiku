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
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                editorRow
            }
            .background(codeSurface)
            .onChange(of: runner.outcome?.errorLine) { _, _ in
                scrollToErrorLine(proxy)
            }
        }
    }

    /// 行号槽 + 分隔线 + 代码输入。拆成几个独立子视图，避免类型检查器超时。
    private var editorRow: some View {
        HStack(alignment: .top, spacing: 0) {
            lineGutter
            Rectangle()
                .fill(pal.line.opacity(0.6))
                .frame(width: 1)
            codeInput
        }
    }

    private var lineGutter: some View {
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { pair in
                lineNumber(pair.offset)
            }
        }
        .padding(.top, 10)
    }

    private func lineNumber(_ i: Int) -> some View {
        Text(String(i + 1))
            .font(.system(size: 13, design: .monospaced))
            .foregroundColor(errLine == i + 1 ? pal.bad : .secondary.opacity(0.65))
            .frame(width: 34, alignment: .trailing)
            .padding(.vertical, 0.5)
            .background(errLine == i + 1 ? pal.bad.opacity(0.14) : Color.clear)
            .id("ln" + String(i + 1))
    }

    private var codeInput: some View {
        TextEditor(text: $code)
            .font(.system(size: 14, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .disabled(locked)
            .frame(minHeight: 220)
    }

    /// 代码 / 输出区的底色：深色主题用次级表面，浅色用填充色，和外层玻璃卡拉开一档。
    private var codeSurface: Color { pal.dark ? pal.surface2 : pal.fill }

    private func scrollToErrorLine(_ proxy: ScrollViewProxy) {
        if let l = runner.outcome?.errorLine {
            withAnimation { proxy.scrollTo("ln" + String(l), anchor: .center) }
        }
    }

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
                    .disabled(locked)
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
