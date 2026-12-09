//
//  CRunner.swift
//  智阅题库 · C 语言解释器 Swift 封装
//
//  调 zyc_runner（内嵌 picoc）解释执行 C 源码，捕获输出并把
//  "main.c:行:列 错误信息" 解析成结构化字段，供代码编辑器标红报错行。
//

import Foundation

/// 一次 C 程序运行的结果
struct CRunOutcome {
    /// 合并输出文本（程序 stdout + 解释器报错 + stderr）
    let output: String
    /// 退出码：0 正常；非 0 = 解释器报错/exit(n)；-1 超时；-2/-3 内部错误；-4 遗留超时作业过多
    let exitCode: Int
    /// 是否超时（疑似死循环，工作线程已被放弃）
    let timedOut: Bool
    /// 报错行号（1 起）；nil = 无定位信息
    let errorLine: Int?
    /// 报错列号（1 起）
    let errorCol: Int?
    /// 报错摘要（去掉 main.c:L:C 前缀后的文字）
    let errorMessage: String?

    /// 是否失败（有错或超时）
    var failed: Bool { exitCode != 0 }
}

/// C 解释器入口（串行执行，同一时刻只跑一个程序）
enum CRunner {
    private static let queue = DispatchQueue(label: "com.zhiyue.tiku.c", qos: .userInitiated)

    /// 运行一段 C 源码。timeoutMs 默认 8 秒。
    static func run(_ source: String, stdin: String = "", timeoutMs: Int32 = 8000) async -> CRunOutcome {
        await withCheckedContinuation { cont in
            queue.async {
                var raw = source.withCString { srcPtr in
                    stdin.withCString { inPtr in
                        zyc_run_c(srcPtr, inPtr, timeoutMs)
                    }
                }
                let text = raw.output.map { String(cString: $0) } ?? ""
                let code = Int(raw.exitCode)
                let timedOut = raw.timedOut != 0
                zyc_free_result(&raw)

                var line: Int? = nil
                var col: Int? = nil
                var msg: String? = nil
                let ns = text as NSString
                if let regex = try? NSRegularExpression(pattern: "main\\.c:(\\d+):(\\d+)\\s*([^\\n]*)") {
                    let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length))
                    if let m = m {
                        line = Int(ns.substring(with: m.range(at: 1)))
                        col = Int(ns.substring(with: m.range(at: 2)))
                        let s = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
                        msg = s.isEmpty ? nil : s
                    }
                }
                cont.resume(returning: CRunOutcome(output: text, exitCode: code, timedOut: timedOut,
                                                   errorLine: line, errorCol: col, errorMessage: msg))
            }
        }
    }
}
