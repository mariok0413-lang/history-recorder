import Foundation

/// 記録の一覧の見せ方。最初はツリー
enum HistoryLook: String, CaseIterable, Sendable {
    case tree, timeline, cards, calendar

    var label: String {
        switch self {
        case .tree: "ツリー"
        case .timeline: "タイムライン"
        case .cards: "カード"
        case .calendar: "カレンダー"
        }
    }
}

/// タイムラインの棒1本分（10分間）の記録。新しい順に並ぶ
struct TimeSlot: Identifiable, Equatable, Sendable {
    /// 0時からの分
    let start: Int
    var events: [HistoryEvent] = []

    var id: Int { start }
    var label: String { "\(Self.clock(start))〜\(Self.clock(start + Timeline.step - 1))" }
    /// 棒の中の色分けと凡例の順番。ファイル作成などの古い記録は最後にまとめる
    var kinds: [(kind: EventKind, count: Int)] {
        let counts = Dictionary(events.map { ($0.kind, 1) }, uniquingKeysWith: +)
        return (Timeline.kinds + counts.keys.filter { !Timeline.kinds.contains($0) }.sorted { $0.rawValue < $1.rawValue })
            .compactMap { kind in counts[kind].map { (kind, $0) } }
    }
    /// アプリごとに分けた記録。最後に使ったアプリが先
    var apps: [(name: String, events: [HistoryEvent])] {
        var order: [String] = [], groups: [String: [HistoryEvent]] = [:]
        for event in events {
            if groups[event.appName] == nil { order.append(event.appName) }
            groups[event.appName, default: []].append(event)
        }
        return order.map { ($0, groups[$0]!) }
    }

    static func clock(_ minutes: Int) -> String { "\(minutes / 60 < 10 ? "0" : "")\(minutes / 60):\(minutes % 60 < 10 ? "0" : "")\(minutes % 60)" }
}

/// 日付の一覧の1行
struct DayCount: Identifiable, Equatable, Sendable {
    let day: Date
    let id: String
    var count: Int
}

enum Timeline {
    static let step = 10
    static let kinds: [EventKind] = [.copy, .paste, .cut, .click, .drag, .appSwitch]

    /// なぞった所からの距離に応じた、棒の伸び具合（0〜1）
    static func swell(distance: Double, row: Double) -> Double {
        let x = distance / max(14, row * 0.9)
        return exp(-x * x)
    }

    /// 棒1本分の高さ。パネルが出る途中は画面の高さが0のことがあり、そのまま割り算に使うと落ちるので、0にはしない
    static func rowHeight(count: Int, in height: Double) -> Double {
        count == 0 ? 1 : min(26, max(1, height / Double(count)))
    }

    /// 1時間分が狭くて文字が入らない時に、何時間おきに時刻を出すか
    static func hoursPerLabel(row: Double) -> Int {
        max(1, Int((17 / (max(1, row) * 6)).rounded(.up)))
    }

    /// 新しい時刻から順に、記録のない時間も含めて並べる。
    /// 時間の範囲はどの日も同じにして、日付を変えても同じ時刻が同じ高さに出るようにする
    static func slots(_ events: [HistoryEvent], filter: TreeFilter = TreeFilter(), in span: TimeSpan = TimeSpan(), hours: ClosedRange<Int>) -> [TimeSlot] {
        var slots = stride(from: hours.lowerBound * 60, to: (hours.upperBound + 1) * 60, by: step).map { TimeSlot(start: $0) }
        let shown = events.enumerated().filter { !$0.element.isBackgroundSwitch && filter.accepts($0.element) && span.contains($0.element.time) }
            .sorted { $0.element.time != $1.element.time ? $0.element.time > $1.element.time : $0.offset < $1.offset }
        for (_, event) in shown {
            let i = (DayTimes.minutes(event.time) - hours.lowerBound * 60) / step
            if slots.indices.contains(i) { slots[i].events.append(event.tidied) }
        }
        return slots.reversed()
    }
}

extension Tally {
    /// 記録のある日を新しい順に並べ、条件に合う件数を付ける
    func days(_ filter: TreeFilter = TreeFilter(), times limits: DayTimes = DayTimes()) -> [DayCount] {
        var counts: [Date: Int] = [:]
        for (key, times) in shown {
            let accepted = filter.accepts(app: key.app, kind: key.kind)
            for (day, minutes) in Self.split(times) {
                counts[day, default: 0] += accepted ? minutes.count { limits.contains(minutes: $0) } : 0
            }
        }
        return counts.map { DayCount(day: $0.key, id: Timestamp.dayName($0.key), count: $0.value) }.sorted { $0.day > $1.day }
    }

    /// 全部の日の記録が入る時間の範囲（何時台から何時台まで）
    var hours: ClosedRange<Int>? {
        let all = shown.values.flatMap { Self.split($0).flatMap(\.minutes) }
        guard let first = all.min(), let last = all.max() else { return nil }
        return first / 60...last / 60
    }

    mutating func add(_ event: HistoryEvent) {
        let key = Key(app: event.appName, kind: event.kind)
        times[key, default: []].append(event.time)
        if let count = times[key]?.count, count > 1, times[key]![count - 2] > event.time { times[key]!.sort() }
    }

    /// 裏で動く部品への切り替えは、ツリーと同じように出さない
    private var shown: [Key: [Date]] { times.filter { !HistoryEvent.isBackgroundSwitch(app: $0.key.app, kind: $0.key.kind) } }

    /// 古い順の時刻を日ごとに分け、0時からの分にする。件数が多くても速いよう、日の境目だけを調べる
    private static func split(_ times: [Date]) -> [(day: Date, minutes: [Int])] {
        var result: [(day: Date, minutes: [Int])] = [], end = Date.distantPast
        for time in times {
            if time >= end {
                let day = Calendar.current.startOfDay(for: time)
                end = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? .distantFuture
                result.append((day, []))
            }
            let last = result.count - 1
            result[last].minutes.append(min(1439, Int(time.timeIntervalSince(result[last].day)) / 60))
        }
        return result
    }
}
