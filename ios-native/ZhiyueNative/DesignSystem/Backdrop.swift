//
//  Backdrop.swift
//  智阅题库 · 流动背景与整屏背景垫底
//
//  三个缓慢漂移的光斑（径向渐变，不用模糊滤镜，便宜）+ 一层底色薄纱。
//  整层不透明：铺到哪儿，哪儿就不会再透出底下的东西。
//  关掉开关或开了「减弱动画」时退化成纯底色。
//

import SwiftUI
import UIKit

// MARK: - 窗口尺寸

enum WindowMetrics {
    /// 当前窗口的尺寸（点）。整屏背景一律按它铺：
    /// 页面背景和根视图背景因此完全重合，交界处不会出现接缝。
    static var size: CGSize {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            if let w = scene.keyWindow ?? scene.windows.first { return w.bounds.size }
            return scene.screen.bounds.size
        }
        return CGSize(width: 1024, height: 1366)
    }
}

// MARK: - 整屏背景

/// 整屏背景垫底：按窗口尺寸铺满整屏，左上角对到屏幕左上角，再裁到「呈现层」的范围内。
///
/// 为什么不能直接 `.background { … .ignoresSafeArea() }`：内容视图会被导航栏和大标题压到下面，
/// 那样铺出来只到内容视图自己的顶边，上面那一段就露出系统白底。
/// 这里一律用屏幕坐标算位置和尺寸，跟视图自己被压到哪儿无关；裁剪保证 sheet 不会画到自己的框外面。
struct ScreenBackdrop<Content: View>: View {
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        GeometryReader { g in
            let f = g.frame(in: .global)
            let ins = g.safeAreaInsets
            let win = WindowMetrics.size
            // 呈现层的范围（屏幕坐标）：整屏页 = 整个窗口，sheet = sheet 自己的框
            let box = CGRect(x: f.minX - ins.leading,
                             y: f.minY - ins.top,
                             width: f.width + ins.leading + ins.trailing,
                             height: f.height + ins.top + ins.bottom)
            ZStack(alignment: .topLeading) {
                content()
                    .frame(width: win.width, height: win.height)
                    // 背景落在屏幕左上角：减掉裁剪框自己的位置
                    .offset(x: -box.minX, y: -box.minY)
            }
            // 裁剪框 = 呈现层
            .frame(width: box.width, height: box.height, alignment: .topLeading)
            .clipped()
            .offset(x: box.minX - f.minX, y: box.minY - f.minY)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 流动背景

struct FlowBackground: View {
    @Environment(\.pal) private var pal
    var enabled: Bool
    var reduceMotion: Bool

    var body: some View {
        ZStack {
            pal.bg
            if enabled {
                if reduceMotion {
                    blobs(t: 0)
                } else {
                    // 光斑一个来回要 16~23 秒，30fps 足够顺滑；按屏幕满刷新率（ProMotion 120Hz）
                    // 每帧重画会让页面上所有玻璃跟着每帧重新折射背景，列表滚动时直接掉帧。
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
                        blobs(t: tl.date.timeIntervalSinceReferenceDate)
                    }
                }
                pal.bg.opacity(0.42)
            }
        }
    }

    /// 0→1→0 的往返系数，period 为一个来回的秒数。
    private func k(_ t: TimeInterval, _ period: TimeInterval) -> CGFloat {
        CGFloat(0.5 - 0.5 * cos(2 * Double.pi * t / period))
    }

    private func blobs(t: TimeInterval) -> some View {
        GeometryReader { g in
            let w = g.size.width
            let h = g.size.height
            let k1 = k(t, 16)
            let k2 = k(t, 19)
            let k3 = k(t, 23)
            ZStack(alignment: .topLeading) {
                blob(pal.gradStart, d: 300, opacity: 0.55,
                     x: -70 + 60 * k1, y: -40 + 90 * k1, scale: 1 + 0.18 * k1)
                blob(pal.gradEnd, d: 280, opacity: 0.42,
                     x: w - 200 - 70 * k2, y: 180 + 60 * k2, scale: 1 + 0.12 * k2)
                blob(pal.primary, d: 320, opacity: 0.30,
                     x: 20 + 50 * k3, y: h - 210 - 70 * k3, scale: 1 + 0.20 * k3)
            }
        }
    }

    private func blob(_ color: Color, d: CGFloat, opacity: Double,
                      x: CGFloat, y: CGFloat, scale: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color.opacity(opacity),
                                          color.opacity(opacity * 0.35),
                                          color.opacity(0)],
                                 center: .center, startRadius: 0, endRadius: d / 2))
            .frame(width: d, height: d)
            .scaleEffect(scale)
            .offset(x: x, y: y)
    }
}

// MARK: - 窗口底色

/// 把窗口底色设成主题底色。
/// 底部安全区、转场瞬间等没被视图铺到的地方，露出的是主题底色而不是系统白底。
struct WindowBackground: UIViewRepresentable {
    var color: UIColor

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        apply()
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        apply()
    }

    private func apply() {
        // 窗口要等这一帧布局完才拿得到，放到下一拍
        DispatchQueue.main.async {
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                (scene.keyWindow ?? scene.windows.first)?.backgroundColor = color
            }
        }
    }
}
