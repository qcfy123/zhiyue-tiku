//
//  HandwritingView.swift
//  智阅题库 · 手写画布
//
//  草稿 / 答题两块独立画布：翻页不清空笔迹，可序列化成 Data 随作答进度一起保存。
//

import SwiftUI
import PencilKit
import UIKit

/// 草稿 / 答题两块独立画布的状态。
///
/// 换成 @Observable 后笔迹本身不再参与观察：每落一笔都触发父视图重绘，
/// 画布会被 updateUIView 打断，反而写不成字；清空 / 恢复只靠 revision 通知画布回写。
@MainActor
@Observable
final class HandwritingModel {
    enum Page: String, CaseIterable, Identifiable {
        case draft = "草稿"
        case answer = "答题"
        var id: String { rawValue }
    }

    /// 钢笔 / 橡皮两种工具，粗细各自独立可调。
    enum Tool: String, CaseIterable, Identifiable {
        case pen = "钢笔"
        case eraser = "橡皮"
        var id: String { rawValue }
    }

    var page: Page = .draft
    var tool: Tool = .pen
    var penWidth: Double = 3
    var eraserWidth: Double = 14
    /// 清空 / 重置 / 恢复笔迹时自增，通知画布立即回写（修「清空不马上生效」）。
    private(set) var revision = 0
    @ObservationIgnored var draft = PKDrawing()
    @ObservationIgnored var answer = PKDrawing()

    func drawing(for p: Page) -> PKDrawing { p == .draft ? draft : answer }

    func set(_ d: PKDrawing, for p: Page) {
        if p == .draft { draft = d } else { answer = d }
    }

    func clearCurrent() {
        set(PKDrawing(), for: page)
        revision += 1
    }

    func reset() {
        draft = PKDrawing()
        answer = PKDrawing()
        revision += 1
    }

    var draftData: Data? {
        let d = draft.dataRepresentation()
        return d.isEmpty ? nil : d
    }
    var answerData: Data? {
        let d = answer.dataRepresentation()
        return d.isEmpty ? nil : d
    }

    func restore(draft dData: Data?, answer aData: Data?) {
        if let d = dData, let dr = try? PKDrawing(data: d) { draft = dr }
        if let a = aData, let dr = try? PKDrawing(data: a) { answer = dr }
        revision += 1
    }
}

/// PencilKit 手写画布：大画布放在 UIScrollView 里，可无边界平移、捏合缩放（0.3x–4x）。
/// 单指 / Apple Pencil 书写，双指拖动平移；系统 PKToolPicker 提供笔 / 荧光笔 / 橡皮。
struct HandwritingCanvas: UIViewRepresentable {
    var model: HandwritingModel
    let page: HandwritingModel.Page
    /// 仅用 Apple Pencil 书写：手指不再落笔，改成滑动平移外层画布。
    var penOnly: Bool = false

    /// 画布物理尺寸：足够大以近似「无边界」书写。
    private static let canvasSize = CGSize(width: 2400, height: 1800)

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.backgroundColor = .clear
        scroll.minimumZoomScale = 0.3
        scroll.maximumZoomScale = 4
        scroll.bouncesZoom = false
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.delegate = context.coordinator
        scroll.contentSize = Self.canvasSize
        scroll.zoomScale = scroll.minimumZoomScale

        let canvas = PKCanvasView()
        canvas.frame = CGRect(origin: .zero, size: Self.canvasSize)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = penOnly ? .pencilOnly : .anyInput
        // 仅笔书写时必须关掉画布自己的滚动手势，否则手指被它吃掉，外层画布平移不了
        canvas.isScrollEnabled = !penOnly
        canvas.drawing = model.drawing(for: page)
        canvas.delegate = context.coordinator
        scroll.addSubview(canvas)
        context.coordinator.canvas = canvas
        context.coordinator.page = page
        context.coordinator.applyTool(force: true)
        context.coordinator.activateTools()
        return scroll
    }

    /// 视图销毁时清理工具选择器观察者并隐藏系统工具条（134）。
    static func dismantleUIView(_ uiView: UIScrollView, coordinator: Coordinator) {
        coordinator.cleanup()
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        let coord = context.coordinator
        // 设置里切换开关后即时生效
        coord.canvas?.drawingPolicy = penOnly ? .pencilOnly : .anyInput
        coord.canvas?.isScrollEnabled = !penOnly
        if coord.page != page {
            // 翻页：先记下目标页，再换上目标页的笔迹——草稿与答题互不清除。
            coord.setPage(page, initial: model.drawing(for: page))
        }
        // 模型侧主动改过笔迹（清空 / 重置 / 恢复）→ 立刻回写画布，无需切页生效。
        coord.syncDrawing()
        // 笔 / 橡皮与粗细变化即时应用。
        coord.applyTool()
        coord.activateTools()
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate, PKCanvasViewDelegate {
        weak var canvas: PKCanvasView?
        var page: HandwritingModel.Page
        let model: HandwritingModel
        private var toolsShown = false
        private var lastRevision = 0
        private var lastModelTool: HandwritingModel.Tool?
        private var lastModelWidth: Double = -1
        /// 每个画布配自己的工具条：按窗口共享的 shared(for:) 自 iOS 14 起已废弃。
        private let picker = PKToolPicker()

        init(model: HandwritingModel) {
            self.model = model
            self.page = model.page
            self.lastRevision = model.revision
        }

        func setPage(_ p: HandwritingModel.Page, initial: PKDrawing) {
            page = p
            canvas?.drawing = initial
        }

        /// 只在模型主动变更笔迹后回写画布；正常书写走 delegate，不受影响。
        func syncDrawing() {
            guard let canvas, lastRevision != model.revision else { return }
            lastRevision = model.revision
            canvas.drawing = model.drawing(for: page)
        }

        /// 按模型当前工具与粗细设置画布笔。
        /// 只在模型侧工具 / 粗细确实变化时才写 canvas.tool，避免覆盖系统 PKToolPicker 的用户选择（133）。
        func applyTool(force: Bool = false) {
            guard let canvas else { return }
            let w = model.tool == .pen ? model.penWidth : model.eraserWidth
            guard force || lastModelTool != model.tool || lastModelWidth != w else { return }
            lastModelTool = model.tool
            lastModelWidth = w
            switch model.tool {
            case .pen:
                canvas.tool = PKInkingTool(.pen, color: UIColor.darkGray, width: model.penWidth)
            case .eraser:
                if #available(iOS 16.4, *) {
                    canvas.tool = PKEraserTool(.bitmap, width: model.eraserWidth)
                } else {
                    canvas.tool = PKEraserTool(.bitmap)
                }
            }
        }

        /// 视图销毁：移除工具选择器观察者并隐藏工具条，避免跨页面残留回调（134）。
        func cleanup() {
            if let canvas {
                picker.removeObserver(canvas)
                picker.setVisible(false, forFirstResponder: canvas)
                canvas.resignFirstResponder()
                canvas.delegate = nil
            }
            canvas = nil
            toolsShown = false
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            model.set(canvasView.drawing, for: page)
        }

        /// 画布成为第一响应者时系统笔工具条浮出；只成功挂一次。
        func activateTools() {
            guard !toolsShown, let canvas, canvas.window != nil else { return }
            picker.addObserver(canvas)
            picker.setVisible(true, forFirstResponder: canvas)
            if canvas.becomeFirstResponder() { toolsShown = true }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { canvas }
    }
}
