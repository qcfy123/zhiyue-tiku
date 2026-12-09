//
//  CCodeView.swift
//  智阅题库 · 编程题（C 语言）作答区
//
//  导入 type=programming 的题目后，答题窗口变成代码编辑器：
//  等宽字体 + 行号槽，右下角「▶ 测试运行」玻璃按钮调用内嵌
//  picoc 解释器执行；编译/运行报错时在代码中定位到行（红色
//  高亮 + 顶部错误横幅），输出显示在下方面板。
//

import SwiftUI
import UIKit

struct CodeAnswerView: View {
    @Environment(\.pal) private var pal
    @Binding var code: String
    /// 交卷/看解析后锁定编辑
    var locked: Bool = false
    /// 题目 options[0] 作为程序 stdin（可为空）
    var stdinText: String = ""

    @State private var running = false
    @State private var outcome: CRunOutcome? = nil
    @State private var showOutput = true
    @State private var scrollID = UUID()

    private var lines: [String] { code.components(separatedBy: "\n") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // ── 标题行 ──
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
                if let o = outcome {
                    statusChip(o)
                }
            }

            // ── 错误横幅：定位到行 ──
            if let o = outcome, o.failed {
                errorBanner(o)
            }

            // ── 代码编辑器（行号 + 等宽）──
            editor
                .frame(minHeight: 220)
                .glassCard(14, tinted: false)

            // ── 运行按钮（右下角）──
            HStack {
                Spacer()
                runButton
            }

            // ── 输出面板 ──
            if let o = outcome, showOutput {
                outputPanel(o)
            }
        }
    }

    // MARK: 子视图

    private var editor: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                editorRow
            }
            .background(editorBackground)
            .onChange(of: outcome?.errorLine) { _ in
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

    private var editorBackground: Color {
        pal.dark ? Color.black.opacity(0.30) : Color.black.opacity(0.04)
    }

    private func scrollToErrorLine(_ proxy: ScrollViewProxy) {
        if let l = outcome?.errorLine {
            withAnimation { proxy.scrollTo("ln" + String(l), anchor: .center) }
        }
    }

    private var errLine: Int? { outcome?.failed == true ? outcome?.errorLine : nil }

    private var runButton: some View {
        Button {
            run()
        } label: {
            HStack(spacing: 7) {
                if running {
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
        .disabled(running || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
        .background((ok ? pal.ok : pal.bad).opacity(0.12), in: Capsule())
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
                Button {
                    withAnimation { showOutput.toggle() }
                } label: {
                    Image(systemName: showOutput ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            errorSourceLine(o)
        }
        .foregroundColor(pal.bad)
        .padding(10)
        .background(pal.bad.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(pal.bad.opacity(0.35), lineWidth: 1))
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
                Button {
                    UIPasteboard.general.string = o.output
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(.caption2)
                }
                .foregroundColor(.secondary)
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
            .background(pal.dark ? Color.black.opacity(0.35) : Color.black.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(10)
        .glassCard(14)
    }

    // MARK: 动作

    private func run() {
        guard !running else { return }
        running = true
        showOutput = true
        let src = code
        let stdin = stdinText
        Task {
            let o = await CRunner.run(src, stdin: stdin)
            await MainActor.run {
                outcome = o
                running = false
            }
        }
    }
}
