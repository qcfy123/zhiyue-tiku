//
//  FlowBackground.swift
//  智阅题库 · 流动背景
//
//  三个缓慢漂移的光斑（径向渐变，不用模糊滤镜，便宜）+ 一层底色薄纱。
//  作用是给液态玻璃「背后有东西可弯折」：玻璃卡片的材质与镜头折射才有内容可看。
//  关掉开关或开了「减弱动画」时退化成纯底色。
//

import SwiftUI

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
                    TimelineView(.animation) { tl in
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
