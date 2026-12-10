//
//  CodeRunnerModel.swift
//  智阅题库 · 编程题运行状态
//
//  代码作答区的业务状态：驱动 CRunner 在后台解释执行 C 源码，
//  并把最近一次 CRunOutcome 留给界面（错误横幅 / 行号标红 / 输出面板都读它）。
//  源码与 stdin 归题目所有（由外层绑定），这里只管「跑」和「结果」。
//

import Foundation
import SwiftUI
import UIKit

@MainActor
@Observable
final class CodeRunnerModel {
    /// 正在运行：按钮转圈，期间不再发起第二次（解释器也只允许一个程序在跑）。
    var running = false
    /// 最近一次运行结果；nil = 还没跑过。
    var outcome: CRunOutcome?
    /// 是否展开输出面板。每次运行自动展开，报错横幅上的箭头可以收起来。
    var showOutput = true

    /// 跑一次。timeoutMs 缺省 8 秒，与 CRunner 的默认值一致。
    func run(_ source: String, stdin: String, timeoutMs: Int32 = 8000) {
        guard !running else { return }
        running = true
        showOutput = true
        Task { @MainActor in
            let o = await CRunner.run(source, stdin: stdin, timeoutMs: timeoutMs)
            outcome = o
            running = false
        }
    }

    /// 把最近一次输出复制到剪贴板。
    func copyOutput() {
        guard let o = outcome else { return }
        UIPasteboard.general.string = o.output
    }
}
