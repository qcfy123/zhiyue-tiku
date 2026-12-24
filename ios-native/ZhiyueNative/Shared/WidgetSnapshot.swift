import Foundation

/// 小组件轻量快照（主 App 与 Widget Extension 共用，经 App Group UserDefaults 传递）。
struct WidgetDayStat: Codable, Hashable, Sendable {
    var date: String
    var answered: Int
    var accuracy: Double

    init(date: String, answered: Int = 0, accuracy: Double = 0) {
        self.date = date
        self.answered = answered
        self.accuracy = accuracy
    }
}

struct WidgetSnapshot: Codable, Hashable, Sendable {
    var updatedAt: String = ""
    var todayDone: Int = 0
    var dailyTarget: Int = 30
    var dueReviewCount: Int = 0
    var wrongCount: Int = 0
    var examDaysRemaining: Int? = nil
    var examName: String = ""
    var streakDays: Int = 0
    var last7: [WidgetDayStat] = []

    enum CodingKeys: String, CodingKey {
        case updatedAt, todayDone, dailyTarget, dueReviewCount, wrongCount
        case examDaysRemaining, examName, streakDays, last7
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        updatedAt = (try? c.decode(String.self, forKey: .updatedAt)) ?? ""
        todayDone = (try? c.decode(Int.self, forKey: .todayDone)) ?? 0
        dailyTarget = (try? c.decode(Int.self, forKey: .dailyTarget)) ?? 30
        dueReviewCount = (try? c.decode(Int.self, forKey: .dueReviewCount)) ?? 0
        wrongCount = (try? c.decode(Int.self, forKey: .wrongCount)) ?? 0
        examDaysRemaining = try? c.decodeIfPresent(Int.self, forKey: .examDaysRemaining)
        examName = (try? c.decode(String.self, forKey: .examName)) ?? ""
        streakDays = (try? c.decode(Int.self, forKey: .streakDays)) ?? 0
        last7 = (try? c.decode([WidgetDayStat].self, forKey: .last7)) ?? []
    }
}

enum WidgetShared {
    static let appGroupId = "group.com.zhiyue.tiku"
    static let key = "zhiyue.widget.snapshot.v1"

    static func defaults() -> UserDefaults {
        UserDefaults(suiteName: appGroupId) ?? UserDefaults.standard
    }

    static func save(_ snapshot: WidgetSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults().set(data, forKey: key)
    }

    static func load() -> WidgetSnapshot? {
        guard let data = defaults().data(forKey: key),
              let snap = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return nil }
        return snap
    }
}
