//
//  CRunner.swift
//  智阅题库 · C 语言解释器 Swift 封装
//
//  zyc_runner（内嵌 picoc）解释执行 C 源码；这里负责把它搬到后台线程、
//  拷出结果并把 "main.c:行:列 信息" 解析成结构化字段，供代码编辑器标红报错行。
//

import Foundation

/// 一次 C 程序运行的结果。
struct CRunOutcome {
    /// 合并输出文本（程序 stdout + 解释器报错 + stderr）。
    let output: String
    /// 退出码：0 正常；非 0 = 解释器报错 / exit(n)；-1 超时；-2 空源码；-3 上一次运行未结束；-4 遗留超时作业过多。
    let exitCode: Int
    /// 是否超时（疑似死循环，工作线程已被放弃）。
    let timedOut: Bool
    /// 报错行号（1 起）；nil = 输出里没有定位信息。
    let errorLine: Int?
    /// 报错列号（1 起）。
    let errorCol: Int?
    /// 报错摘要（去掉 "main.c:行:列" 前缀后的文字）。
    let errorMessage: String?

    /// 是否失败（有错或超时）。
    var failed: Bool { exitCode != 0 }
}

/// C 解释器入口。
///
/// zyc_run_c 是阻塞调用，内部自己起 pthread 跑解释器并带超时看护，
/// 所以统一丢到一条串行队列上：既不卡主线程，也保证同一时刻只有一个程序在跑
/// （C 桥遇到「上一次运行还没结束」会直接返回 -3）。
/// 每次运行的输入输出都是独立临时文件；超时被放弃的旧线程不会混进下一次运行的输出
/// （iOS 无法强杀线程，遗留超时任务过多时返回 -4，提示重启 App）。
enum CRunner {
    private static let queue = DispatchQueue(label: "com.zhiyue.tiku.c", qos: .userInitiated)

    /// 运行一段 C 源码，stdin 作为程序的标准输入。timeoutMs 默认 8 秒。
    static func run(_ source: String, stdin: String = "", timeoutMs: Int32 = 8000) async -> CRunOutcome {
        await withCheckedContinuation { cont in
            queue.async {
                let raw = execute(source, stdin: stdin, timeoutMs: timeoutMs)
                let (line, col, message) = locateError(in: raw.output)
                cont.resume(returning: CRunOutcome(output: raw.output, exitCode: raw.exitCode,
                                                   timedOut: raw.timedOut, errorLine: line,
                                                   errorCol: col, errorMessage: message))
            }
        }
    }

    // MARK: - 细节

    /// 调一次 C 桥，拷出结果后立刻释放 C 侧内存。
    private static func execute(_ source: String, stdin: String,
                                timeoutMs: Int32) -> (output: String, exitCode: Int, timedOut: Bool) {
        // 两个 C 串都要在调用期间保持有效，所以用嵌套 withCString 把作用域撑到 zyc_run_c 返回。
        var raw = source.withCString { src in
            stdin.withCString { input in
                zyc_run_c(src, input, timeoutMs)
            }
        }
        // output 是 malloc 出来的 C 串，必须在 free 之前拷成 Swift String。
        let output = raw.output.map { String(cString: $0) } ?? ""
        let exitCode = Int(raw.exitCode)
        let timedOut = raw.timedOut != 0
        zyc_free_result(&raw)
        return (output, exitCode, timedOut)
    }

    /// 解释器报错形如 "main.c:行:列 信息"：取第一处，拆成行、列、摘要。
    private static func locateError(in text: String) -> (Int?, Int?, String?) {
        guard let re = try? NSRegularExpression(pattern: "main\\.c:(\\d+):(\\d+)\\s*([^\\n]*)") else {
            return (nil, nil, nil)
        }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
            return (nil, nil, nil)
        }
        let line = Int(ns.substring(with: m.range(at: 1)))
        let col = Int(ns.substring(with: m.range(at: 2)))
        // 只有前缀没有正文（"main.c:3:1"）时不算有摘要，界面退回显示整体输出。
        let detail = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
        return (line, col, detail.isEmpty ? nil : detail)
    }
}
