//
//  HandwritingModel.swift
//  智阅题库 · 旧版（iOS 12）· 手写笔迹模型
//
//  草稿 / 答题两块独立画布：翻页不清空笔迹，笔迹按笔序列化成 JSON，
//  随作答进度（Attempt.draft / Attempt.answerSheet）一起保存。
//  iOS 12 没有 PencilKit，笔迹存成自绘的 Stroke 数组（画布坐标系 2400×1800 points）。
//

import Foundation

/// 一笔：pts = 扁平化的 x,y 序列（画布坐标）。
struct Stroke: Codable {
    var pts: [Double]
    var w: Double
    var erase: Bool
}

/// 草稿 / 答题两块独立画布的状态。
///
/// 笔迹本身不参与界面刷新：每落一笔都触发外层重绘的话，画布会被打断，反而写不成字；
/// 清空 / 恢复 / 重置只靠 revision 通知画布回写。
final class HandwritingModel {
    enum Page: String, CaseIterable {
        case draft = "草稿"
        case answer = "答题"
    }

    /// 钢笔 / 橡皮两种工具，粗细各自独立可调。
    enum Tool: String, CaseIterable {
        case pen = "钢笔"
        case eraser = "橡皮"
    }

    var page: Page = .draft
    var tool: Tool = .pen
    var penWidth: Double = 3
    var eraserWidth: Double = 14
    /// 清空 / 重置 / 恢复笔迹时自增，通知画布立即回写（修「清空不马上生效」）。
    private(set) var revision = 0

    private var draft: [Stroke] = []
    private var answer: [Stroke] = []

    func strokes(for p: Page) -> [Stroke] { p == .draft ? draft : answer }

    func set(_ s: [Stroke], for p: Page) {
        if p == .draft { draft = s } else { answer = s }
    }

    func clearCurrent() {
        set([], for: page)
        revision += 1
    }

    func reset() {
        draft = []
        answer = []
        revision += 1
    }

    /// JSON；空则 nil。
    var draftData: Data? { HandwritingModel.encode(draft) }
    /// JSON；空则 nil。
    var answerData: Data? { HandwritingModel.encode(answer) }

    /// 恢复已保存的笔迹；数据为空或解不开时保留现有笔迹。
    func restore(draft d: Data?, answer a: Data?) {
        if let d = d, let s = HandwritingModel.decode(d) { draft = s }
        if let a = a, let s = HandwritingModel.decode(a) { answer = s }
        revision += 1
    }

    private static func encode(_ s: [Stroke]) -> Data? {
        guard !s.isEmpty else { return nil }
        return try? JSONEncoder().encode(s)
    }

    private static func decode(_ d: Data) -> [Stroke]? {
        try? JSONDecoder().decode([Stroke].self, from: d)
    }
}
