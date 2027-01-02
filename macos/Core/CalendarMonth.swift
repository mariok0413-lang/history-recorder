import Foundation

/// カレンダーの1日分
struct CalendarDay: Identifiable, Equatable, Sendable {
    let day: Date
    let number: Int
    let count: Int
    /// 色の濃さ。記録なしが0で、その月で一番多い日が5
    let level: Int
    /// 記録のある日と今日だけ選べる
    let canChoose: Bool

    var id: Int { number }
}

/// 1時間分の記録。新しい順に並ぶ
struct HourRecords: Identifiable, Equatable, Sendable {
    struct Item: Identifiable, Equatable, Sendable {
        /// その日の何番目に記録したか。新しい記録が増えても変わらない
        let id: Int
        let event: HistoryEvent
    }
    let hour: Int
    var items: [Item]

    var id: Int { hour }
}

/// カレンダーに出す1か月
struct CalendarMonth: Equatable, Sendable {
    /// その月の1日
    let first: Date
    /// 1日の前に空けるマスの数（日曜始まり）
    let blanks: Int
    let days: [CalendarDay]

    var total: Int { days.reduce(0) { $0 + $1.count } }
    /// 週の数。4〜6
    var weeks: Int { (blanks + days.count + 6) / 7 }

    /// 和暦の設定でも、ほかの画面と同じ西暦と日曜始まりにする
    private static let calendar = Calendar(identifier: .gregorian)
    static let weekdays = ["日", "月", "火", "水", "木", "金", "土"]

    static func start(of day: Date) -> Date { calendar.dateInterval(of: .month, for: day)?.start ?? day }
    static func move(_ month: Date, by count: Int) -> Date { start(of: calendar.date(byAdding: .month, value: count, to: month) ?? month) }

    /// 移れる月の範囲。一番古い記録の月から今月まで
    static func range(_ counts: [DayCount], now: Date = .now) -> ClosedRange<Date> {
        let last = start(of: now), first = counts.map(\.day).min().map(start) ?? last
        return min(first, last)...last
    }

    init(of month: Date, _ counts: [DayCount], now: Date = .now) {
        let calendar = Self.calendar, first = Self.start(of: month)
        self.first = first
        blanks = calendar.component(.weekday, from: first) - 1
        let known = Dictionary(counts.map { ($0.day, $0.count) }, uniquingKeysWith: +)
        let found = (calendar.range(of: .day, in: .month, for: first) ?? 1..<2).map { n -> (Int, Date, Int) in
            let day = calendar.date(byAdding: .day, value: n - 1, to: first) ?? first
            return (n, day, known[calendar.startOfDay(for: day)] ?? 0)
        }
        let most = max(found.map(\.2).max() ?? 0, 1)
        days = found.map { n, day, count in
            CalendarDay(day: day, number: n, count: count, level: count == 0 ? 0 : min(5, count * 5 / most + 1),
                        canChoose: count > 0 || calendar.isDate(day, inSameDayAs: now))
        }
    }

    /// 表示中の日の記録を、新しい順に1時間ごとに分ける
    static func hours(_ events: [HistoryEvent], filter: TreeFilter = TreeFilter(), in span: TimeSpan = TimeSpan()) -> [HourRecords] {
        let shown = events.enumerated().filter { !$0.element.isBackgroundSwitch && filter.accepts($0.element) && span.contains($0.element.time) }
            .sorted { $0.element.time != $1.element.time ? $0.element.time > $1.element.time : $0.offset > $1.offset }
        var result: [HourRecords] = []
        for (n, event) in shown {
            let hour = DayTimes.minutes(event.time) / 60, item = HourRecords.Item(id: n, event: event.tidied)
            if result.last?.hour == hour { result[result.count - 1].items.append(item) } else { result.append(HourRecords(hour: hour, items: [item])) }
        }
        return result
    }

    // MARK: 上下の広さ

    static let usualHeight = 290.0

    /// カレンダーの高さ。0は最初の高さ。日付が読めて、下に記録が並べられる所で止める
    static func height(_ chosen: Double, in total: Double) -> Double {
        let most = max(150, total - 130)
        return min(max(chosen == 0 ? usualHeight : chosen, 150), most)
    }
}
