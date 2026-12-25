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
    /// 最近一次运行结果；nil = 还没跑过（运行中清空，避免显示上一轮结果，035）。
    var outcome: CRunOutcome?
    /// 是否展开输出面板。每次运行自动展开，报错横幅上的箭头可以收起来。
    var showOutput = true
    /// 每次运行自增：用于触发「同一错误行再次报错也重新定位」（219）。
    private(set) var runSerial = 0
    @ObservationIgnored private var activeSerial = 0

    /// 跑一次。timeoutMs 缺省 8 秒，与 CRunner 的默认值一致。
    func run(_ source: String, stdin: String, timeoutMs: Int32 = 8000) {
        guard !running else { return }
        running = true
        showOutput = true
        // 清空上一轮结果，运行期间不再展示旧输出 / 旧错误行（035）。
        outcome = nil
        runSerial += 1
        let serial = runSerial
        activeSerial = serial
        Task { @MainActor in
            let o = await CRunner.run(source, stdin: stdin, timeoutMs: timeoutMs)
            guard self.activeSerial == serial else { return }
            self.outcome = o
            self.running = false
        }
    }

    /// 停止等待当前运行（136）：解释器线程无法安全强杀，会在最长 8 秒超时后自行结束；
    /// 这里立刻释放界面，忽略旧运行的回写。
    func cancel() {
        guard running else { return }
        runSerial += 1
        activeSerial = 0
        running = false
        outcome = CRunOutcome(output: "已停止等待当前运行；解释器线程会在到达超时时间（8 秒）后自行结束，届时可再次运行。",
                              exitCode: -5, timedOut: false, errorLine: nil, errorCol: nil,
                              errorMessage: "已手动停止等待")
    }

    /// 把最近一次输出复制到剪贴板。
    func copyOutput() {
        guard let o = outcome else { return }
        UIPasteboard.general.string = o.output
    }
}
