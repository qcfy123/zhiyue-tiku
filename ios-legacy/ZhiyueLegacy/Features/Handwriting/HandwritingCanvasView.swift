//
//  HandwritingCanvasView.swift
//  智阅题库 · 旧版（iOS 12）· 手写画布
//
//  PencilKit 在 iOS 12 上没有：这里用 Core Graphics 自绘。
//  大画布（2400×1800）放在 UIScrollView 里，捏合缩放、平移；钢笔落墨，
//  橡皮用 .clear 混合擦除，画布底色（paperColor）从擦掉的地方透出来。
//
//  已落笔的笔迹缓存成一张透明 UIImage，画的时候只把它贴上、再叠上正在写的那一笔；
//  每落完一笔重画一次缓存并回写模型，草稿 / 答题两页各自独立。
//

import UIKit

final class HandwritingCanvasView: UIView {
    /// 画布物理尺寸：足够大以近似「无边界」书写。
    private static let canvasSize = CGSize(width: 2400, height: 1800)

    private let model: HandwritingModel
    private var page: HandwritingModel.Page
    private var penOnly: Bool
    /// 画布底色（跟随主题）：橡皮擦掉墨迹后透出来的就是它。
    private var paperColor: UIColor

    private let scroll = UIScrollView()
    private let canvas = InkView()
    private var committed: [Stroke] = []
    private var cache: UIImage?
    private weak var activeTouch: UITouch?
    private var current: Stroke?
    private var didApplyInitialZoom = false

    init(model: HandwritingModel, page: HandwritingModel.Page, penOnly: Bool, pal: Palette) {
        self.model = model
        self.page = page
        self.penOnly = penOnly
        self.paperColor = pal.surface
        super.init(frame: .zero)

        clipsToBounds = true
        backgroundColor = paperColor

        scroll.frame = bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.backgroundColor = .clear
        scroll.minimumZoomScale = 0.12
        scroll.maximumZoomScale = 4
        scroll.bouncesZoom = false
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        // 落笔要立刻生效，不能被滚动视图的「先等等看是不是滚动」拖住
        scroll.delaysContentTouches = false
        scroll.canCancelContentTouches = true
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.contentSize = HandwritingCanvasView.canvasSize
        scroll.delegate = self
        addSubview(scroll)

        canvas.frame = CGRect(origin: .zero, size: HandwritingCanvasView.canvasSize)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        // 2400×1800 的整层后备存储按屏幕倍率算要上百 MB，这里按 1x 画，够用也不吃内存
        canvas.layer.contentsScale = 1
        canvas.isMultipleTouchEnabled = true
        canvas.owner = self
        scroll.addSubview(canvas)

        committed = model.strokes(for: page)
        rebuildCache()
        applyGestureConfig()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    // MARK: - 公开接口

    /// 模型侧改过笔迹（清空 / 恢复 / 重置）后调用：按模型重画当前页。
    func reload() {
        cancelStroke()
        committed = model.strokes(for: page)
        rebuildCache()
        canvas.setNeedsDisplay()
    }

    /// 翻页：草稿与答题互不清除，只换当前显示的笔迹。
    func setPage(_ p: HandwritingModel.Page) {
        model.page = p
        guard p != page else { return }
        cancelStroke()
        page = p
        committed = model.strokes(for: p)
        rebuildCache()
        canvas.setNeedsDisplay()
    }

    /// 仅用 Apple Pencil 书写：手指改成平移画布。
    func setPenOnly(_ on: Bool) {
        penOnly = on
        applyGestureConfig()
    }

    func restyle(_ pal: Palette) {
        paperColor = pal.surface
        backgroundColor = paperColor
    }

    // MARK: - 布局

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !didApplyInitialZoom, bounds.width > 0 else { return }
        didApplyInitialZoom = true
        // 初始缩放：画布宽度正好铺满可视宽度
        let fit = bounds.width / HandwritingCanvasView.canvasSize.width
        scroll.zoomScale = min(max(fit, scroll.minimumZoomScale), scroll.maximumZoomScale)
    }

    // MARK: - 手势

    private func applyGestureConfig() {
        let pan = scroll.panGestureRecognizer
        pan.delaysTouchesBegan = false
        // Apple Pencil 永远是画笔：滚动 / 缩放只认手指
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        // 仅笔书写：单指就能平移；否则双指才平移，单指用来写
        pan.minimumNumberOfTouches = penOnly ? 1 : 2
        pan.maximumNumberOfTouches = penOnly ? 10 : 2
        scroll.pinchGestureRecognizer?.allowedTouchTypes =
            [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    /// 正在写字时把平移 / 缩放关掉，写完再打开。
    private func setGesturesEnabled(_ on: Bool) {
        scroll.panGestureRecognizer.isEnabled = on
        scroll.pinchGestureRecognizer?.isEnabled = on
    }

    // MARK: - 触摸 → 笔迹

    fileprivate func inkBegan(_ touches: Set<UITouch>, with event: UIEvent?, in view: UIView) {
        // 一次只写一笔：已经有笔在写就忽略后来的手指
        guard activeTouch == nil else { return }
        let candidates = touches.filter { draws(with: $0) }
        // 两根手指同时落下 = 想平移 / 缩放，不落笔
        guard candidates.count == 1, let t = candidates.first else { return }
        let erase = model.tool == .eraser
        var s = Stroke(pts: [], w: erase ? model.eraserWidth : model.penWidth, erase: erase)
        let dirty = append(t.location(in: view), to: &s)
        current = s
        activeTouch = t
        setGesturesEnabled(false)
        canvas.setNeedsDisplay(dirty)
    }

    fileprivate func inkMoved(_ touches: Set<UITouch>, with event: UIEvent?, in view: UIView) {
        guard let active = activeTouch, touches.contains(where: { $0 === active }),
              var s = current else { return }
        var dirty = CGRect.null
        for t in event?.coalescedTouches(for: active) ?? [active] {
            dirty = dirty.union(append(t.location(in: view), to: &s))
        }
        current = s
        guard !dirty.isNull else { return }
        canvas.setNeedsDisplay(dirty)
    }

    fileprivate func inkEnded(_ touches: Set<UITouch>, with event: UIEvent?, in view: UIView) {
        guard let active = activeTouch, touches.contains(where: { $0 === active }) else { return }
        let end = active.location(in: view)
        var s = current
        current = nil
        activeTouch = nil
        setGesturesEnabled(true)
        guard var stroke = s else {
            canvas.setNeedsDisplay()
            return
        }
        // 收笔位置也记上（笔迹被手势打断时同样是这一笔的终点）
        _ = append(end, to: &stroke, force: true)
        commit(stroke)
    }

    private func draws(with t: UITouch) -> Bool {
        switch t.type {
        case .pencil: return true
        case .direct: return !penOnly
        default: return false
        }
    }

    private func cancelStroke() {
        guard activeTouch != nil || current != nil else { return }
        activeTouch = nil
        current = nil
        setGesturesEnabled(true)
        canvas.setNeedsDisplay()
    }

    /// 追加一个采样点；返回要重画的脏矩形（.null = 这次没动）。
    private func append(_ p: CGPoint, to s: inout Stroke, force: Bool = false) -> CGRect {
        let pad = CGFloat(s.w) + 4
        let box = CGRect(x: p.x - pad, y: p.y - pad, width: pad * 2, height: pad * 2)
        let n = s.pts.count / 2
        guard n > 0 else {
            s.pts.append(Double(p.x)); s.pts.append(Double(p.y))
            return box
        }
        let last = CGPoint(x: CGFloat(s.pts[(n - 1) * 2]), y: CGFloat(s.pts[(n - 1) * 2 + 1]))
        let dx = p.x - last.x, dy = p.y - last.y
        // 采样太密的不全收，笔迹数据小一点
        guard force || dx * dx + dy * dy >= 0.09 else { return .null }
        s.pts.append(Double(p.x)); s.pts.append(Double(p.y))
        // 平滑曲线会鼓出端点，脏矩形把上一个点也算上
        return box.union(CGRect(x: last.x - pad, y: last.y - pad, width: pad * 2, height: pad * 2))
    }

    private func commit(_ s: Stroke) {
        committed.append(s)
        // 每一笔都回写模型：页面可以随时把它序列化成 Attempt.draft / answerSheet
        model.set(committed, for: page)
        rebuildCache()
        canvas.setNeedsDisplay(HandwritingCanvasView.bbox(of: s))
    }

    // MARK: - 绘制

    fileprivate func drawInk() {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.setBlendMode(.normal)
        cache?.draw(in: CGRect(origin: .zero, size: HandwritingCanvasView.canvasSize))
        if let s = current { HandwritingCanvasView.draw(s, in: ctx) }
    }

    /// 把已落笔的笔迹重画进透明缓存图。
    private func rebuildCache() {
        guard !committed.isEmpty else {
            cache = nil
            return
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.isOpaque = false
        let strokes = committed
        cache = UIGraphicsImageRenderer(size: HandwritingCanvasView.canvasSize, format: format).image { ctx in
            for s in strokes { HandwritingCanvasView.draw(s, in: ctx.cgContext) }
        }
    }

    /// 一笔：钢笔落深灰墨，橡皮用 .clear 混合把墨迹擦掉（露出底色）。
    private static func draw(_ s: Stroke, in ctx: CGContext) {
        let n = s.pts.count / 2
        guard n >= 1 else { return }
        let w = CGFloat(max(1, s.w))
        ctx.saveGState()
        ctx.setBlendMode(s.erase ? .clear : .normal)
        ctx.setStrokeColor(UIColor.darkGray.cgColor)
        ctx.setFillColor(UIColor.darkGray.cgColor)
        ctx.setLineWidth(w)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if n == 1 {
            // 单点 = 一个墨点
            ctx.fillEllipse(in: CGRect(x: CGFloat(s.pts[0]) - w / 2, y: CGFloat(s.pts[1]) - w / 2,
                                       width: w, height: w))
        } else {
            ctx.addPath(path(for: s.pts))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// 采样点连成的平滑曲线（相邻点的中点做二次贝塞尔的终点）。
    private static func path(for pts: [Double]) -> CGPath {
        let n = pts.count / 2
        let p = CGMutablePath()
        func at(_ i: Int) -> CGPoint { CGPoint(x: pts[i * 2], y: pts[i * 2 + 1]) }
        p.move(to: at(0))
        if n >= 3 {
            for i in 1..<(n - 1) {
                let a = at(i), b = at(i + 1)
                p.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), controlPoint: a)
            }
        }
        p.addLine(to: at(n - 1))
        return p
    }

    private static func bbox(of s: Stroke) -> CGRect {
        guard s.pts.count >= 2 else { return .zero }
        var minX = Double.greatestFiniteMagnitude, minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        var i = 0
        while i + 1 < s.pts.count {
            minX = min(minX, s.pts[i]); maxX = max(maxX, s.pts[i])
            minY = min(minY, s.pts[i + 1]); maxY = max(maxY, s.pts[i + 1])
            i += 2
        }
        let pad = s.w + 4
        return CGRect(x: CGFloat(minX - pad), y: CGFloat(minY - pad),
                      width: CGFloat(maxX - minX + pad * 2), height: CGFloat(maxY - minY + pad * 2))
    }

    // MARK: - 墨迹层

    /// 真正接触摸、画笔迹的那层视图：挂在滚动视图里，跟着缩放。
    private final class InkView: UIView {
        weak var owner: HandwritingCanvasView?

        override func draw(_ rect: CGRect) {
            owner?.drawInk()
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            owner?.inkBegan(touches, with: event, in: self)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            owner?.inkMoved(touches, with: event, in: self)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            owner?.inkEnded(touches, with: event, in: self)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            // 被平移 / 缩放打断：这一笔已经写在纸上了，照样收下
            owner?.inkEnded(touches, with: event, in: self)
        }
    }
}

// MARK: - 滚动 / 缩放

extension HandwritingCanvasView: UIScrollViewDelegate {
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { canvas }
}
