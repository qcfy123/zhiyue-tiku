import SwiftUI
import PencilKit
import UIKit

/// ⑧ 草稿 / 答题两块独立画布的状态：翻页不清空笔迹，可序列化成 Data 随作答进度保存。
@MainActor
final class HandwritingModel: ObservableObject {
    enum Page: String, CaseIterable, Identifiable {
        case draft = "草稿"
        case answer = "答题"
        var id: String { rawValue }
    }

    @Published var page: Page = .draft
    var draft = PKDrawing()
    var answer = PKDrawing()

    func drawing(for p: Page) -> PKDrawing { p == .draft ? draft : answer }

    func set(_ d: PKDrawing, for p: Page) {
        if p == .draft { draft = d } else { answer = d }
    }

    func clearCurrent() { set(PKDrawing(), for: page) }

    func reset() {
        draft = PKDrawing()
        answer = PKDrawing()
    }

    var draftData: Data? {
        guard let d = try? draft.dataRepresentation(), !d.isEmpty else { return nil }
        return d
    }
    var answerData: Data? {
        guard let d = try? answer.dataRepresentation(), !d.isEmpty else { return nil }
        return d
    }

    func restore(draft dData: Data?, answer aData: Data?) {
        if let d = dData, let dr = try? PKDrawing(dataRepresentation: d) { draft = dr }
        if let a = aData, let dr = try? PKDrawing(dataRepresentation: a) { answer = dr }
    }
}

/// PencilKit 手写画布：大画布放在 UIScrollView 里，可无边界平移、捏合缩放（0.3x–4x）。
/// 单指 / Apple Pencil 书写，双指拖动平移；系统 PKToolPicker 提供笔 / 荧光笔 / 橡皮。
struct HandwritingCanvas: UIViewRepresentable {
    @ObservedObject var model: HandwritingModel
    let page: HandwritingModel.Page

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
        canvas.drawingPolicy = .anyInput
        canvas.tool = PKInkingTool(.pen, color: UIColor.darkGray, width: 3)
        canvas.drawing = model.drawing(for: page)
        canvas.addTarget(context.coordinator,
                         action: #selector(Coordinator.drawingChanged(_:)),
                         for: .valueChanged)
        scroll.addSubview(canvas)
        context.coordinator.canvas = canvas
        context.coordinator.page = page
        context.coordinator.activateTools()
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        let coord = context.coordinator
        if coord.page != page {
            // 翻页：先记下目标页，再换上目标页的笔迹——草稿与答题互不清除。
            coord.setPage(page, initial: model.drawing(for: page))
        }
        coord.activateTools()
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var canvas: PKCanvasView?
        var page: HandwritingModel.Page
        let model: HandwritingModel
        private var toolsShown = false

        init(model: HandwritingModel) {
            self.model = model
            self.page = model.page
        }

        func setPage(_ p: HandwritingModel.Page, initial: PKDrawing) {
            page = p
            canvas?.drawing = initial
        }

        @objc func drawingChanged(_ sender: PKCanvasView) {
            model.set(sender.drawing, for: page)
        }

        /// 画布成为第一响应者时系统笔工具条浮出；只成功挂一次。
        func activateTools() {
            guard !toolsShown, let canvas, let window = canvas.window else { return }
            let picker = PKToolPicker.shared(for: window)
            picker?.addObserver(canvas)
            picker?.setVisible(true, forFirstResponder: canvas)
            if canvas.becomeFirstResponder() { toolsShown = true }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { canvas }
    }
}
