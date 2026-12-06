import SwiftUI

/// ⑫ 启动界面：与应用图标同款「正面翻开的书」，一页书皮绕书脊来回翻动。
/// 品牌渐变固定色（不随主题），由 App.swift 在启动约 2 秒后淡出。
struct SplashView: View {
    @State private var flip = false

    private let brand = [Color(red: 0.31, green: 0.55, blue: 1.0),
                         Color(red: 0.18, green: 0.44, blue: 0.93)]

    var body: some View {
        ZStack {
            LinearGradient(colors: brand, startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            VStack(spacing: 26) {
                ZStack {
                    bookBase
                    flippingPage
                }
                .frame(width: 220, height: 160)
                VStack(spacing: 6) {
                    Text("智阅题库")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text("让每一道题都讲得明白")
                        .font(.footnote)
                        .foregroundColor(.white.opacity(0.85))
                }
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                flip = true
            }
        }
    }

    /// 摊开的书底：两页纸面 + 书脊 + 文字行。
    private var bookBase: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white)
                .frame(width: 200, height: 132)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.gray.opacity(0.3))
                    .frame(width: 68, height: 5)
                    .offset(x: -50, y: CGFloat(i) * 16 - 26)
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.gray.opacity(0.3))
                    .frame(width: 68, height: 5)
                    .offset(x: 50, y: CGFloat(i) * 16 - 26)
            }
            Rectangle()
                .fill(Color.black.opacity(0.10))
                .frame(width: 3, height: 120)
        }
    }

    /// 翻动的那一页：以书脊（左缘）为轴绕 Y 轴从右往左翻，往复循环。
    private var flippingPage: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.white.opacity(0.97))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.black.opacity(0.06))
            )
            .frame(width: 94, height: 122)
            .rotation3DEffect(.degrees(flip ? -168 : 0),
                              axis: (x: 0, y: 1, z: 0),
                              anchor: .leading,
                              perspective: 0.5)
            .offset(x: 47)
            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
    }
}
