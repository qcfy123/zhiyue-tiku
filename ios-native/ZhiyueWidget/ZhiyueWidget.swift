import SwiftUI
import WidgetKit

struct ZhiyueWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct ZhiyueProvider: TimelineProvider {
    func placeholder(in context: Context) -> ZhiyueWidgetEntry {
        ZhiyueWidgetEntry(date: Date(), snapshot: WidgetSnapshot())
    }

    func getSnapshot(in context: Context, completion: @escaping (ZhiyueWidgetEntry) -> Void) {
        let snap = WidgetShared.load() ?? WidgetSnapshot()
        completion(ZhiyueWidgetEntry(date: Date(), snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ZhiyueWidgetEntry>) -> Void) {
        let snap = WidgetShared.load() ?? WidgetSnapshot()
        let entry = ZhiyueWidgetEntry(date: Date(), snapshot: snap)
        let next = Date().addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct ZhiyueWidgetView: View {
    let entry: ZhiyueWidgetEntry
    @Environment(\.widgetFamily) private var family

    private var snap: WidgetSnapshot { entry.snapshot }
    private var done: Int { snap.todayDone }
    private var target: Int { max(1, snap.dailyTarget) }
    private var pct: Int { min(100, Int(Double(done) / Double(target) * 100)) }

    var body: some View {
        Group {
            if family == .systemSmall {
                smallView
            } else if family == .systemMedium {
                mediumView
            } else {
                largeView
            }
        }
        .widgetURL(URL(string: "zhiyue://home"))
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color(red: 0.25, green: 0.36, blue: 0.95),
                                    Color(red: 0.46, green: 0.32, blue: 0.86)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("今日学习").font(.caption2).foregroundStyle(.white.opacity(0.85))
            Text(String(done) + "/" + String(target))
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white)
            Text("已完成 " + String(pct) + "%").font(.caption2).foregroundStyle(.white.opacity(0.85))
            Spacer(minLength: 0)
            Text("待复习 " + String(snap.dueReviewCount) + " · 错题 " + String(snap.wrongCount))
                .font(.caption2).foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("智阅题库").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
                Spacer()
                if let d = snap.examDaysRemaining {
                    Text(d >= 0 ? "距考试 " + String(d) + " 天" : "考试已结束")
                        .font(.caption2).foregroundStyle(.white.opacity(0.9))
                }
            }
            HStack(spacing: 8) {
                statBox(String(done) + "/" + String(target), "今日进度")
                statBox(String(snap.dueReviewCount), "待复习")
                statBox(String(snap.wrongCount), "错题")
                statBox(String(snap.streakDays), "连续天数")
            }
            Spacer(minLength: 0)
        }
    }

    private var largeView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("智阅题库 · 今日学习").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
                Spacer()
                if let d = snap.examDaysRemaining {
                    Text(d >= 0 ? "距考试 " + String(d) + " 天" : "考试已结束")
                        .font(.caption2).foregroundStyle(.white.opacity(0.9))
                }
            }
            HStack(spacing: 8) {
                statBox(String(done) + "/" + String(target), "今日进度")
                statBox(String(snap.dueReviewCount), "待复习")
                statBox(String(snap.wrongCount), "错题")
                statBox(String(snap.streakDays), "连续天数")
            }
            Text("近 7 天作答").font(.caption2).foregroundStyle(.white.opacity(0.85))
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(snap.last7, id: \.date) { d in
                    VStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.white.opacity(0.85))
                            .frame(height: max(4, CGFloat(min(d.answered, 30)) * 2.5))
                        Text(String(d.answered)).font(.system(size: 9)).foregroundStyle(.white.opacity(0.8))
                    }
                    .frame(maxWidth: .infinity, alignment: .bottom)
                }
                if snap.last7.isEmpty {
                    Text("暂无学习记录").font(.caption2).foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(maxHeight: 90, alignment: .bottom)
            Spacer(minLength: 0)
        }
    }

    private func statBox(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
            Text(label).font(.system(size: 10)).foregroundStyle(.white.opacity(0.8))
        }
        .frame(maxWidth: .infinity)
    }
}

struct ZhiyueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ZhiyueWidget", provider: ZhiyueProvider()) { entry in
            ZhiyueWidgetView(entry: entry)
        }
        .configurationDisplayName("智阅题库")
        .description("今日学习进度、待复习、错题与考试倒计时")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct ZhiyueWidgetBundle: WidgetBundle {
    var body: some Widget {
        ZhiyueWidget()
    }
}
