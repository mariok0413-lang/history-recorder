import Foundation
import Testing

private func event(_ text: String, _ kind: EventKind = .click, _ app: String = "メモ") -> HistoryEvent {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return HistoryEvent(time: f.date(from: text)!, kind: kind, appName: app)
}

private func tally(_ events: [HistoryEvent]) -> Tally {
    var tally = Tally()
    events.forEach { tally.add($0) }
    return tally
}

struct TimelineTests {
    /// パネルが出る途中など、高さが0や極端に小さい時でも、割り算で落ちない
    @Test func surviveNoHeight() {
        for height in [-10, 0, 0.001, 5, 700, 100_000] as [Double] {
            for count in [0, 6, 144] {
                let row = Timeline.rowHeight(count: count, in: height)
                #expect(row >= 1 && row <= 26)
                #expect((1...3).contains(Timeline.hoursPerLabel(row: row)))
            }
        }
        #expect(Timeline.rowHeight(count: 144, in: 720) == 5) // 普段の高さは今までと同じ
        #expect(Timeline.hoursPerLabel(row: 5) == 1)
        #expect(Timeline.hoursPerLabel(row: 0) == 3)
    }

    @Test func putsEveryEventInItsTenMinutes() {
        let events = [event("2026-12-30 09:00:00"), event("2026-12-30 09:09:59", .copy), event("2026-12-30 09:10:00"), event("2026-12-30 10:59:59", .paste, "Safari")]
        let slots = Timeline.slots(events, hours: 9...10)
        #expect(slots.count == 12)
        #expect(slots.first?.start == 650 && slots.last?.start == 540) // 新しい時刻が上
        #expect(slots.last?.events.map(\.kind) == [.copy, .click]) // 棒の中も新しい順
        #expect(slots.first?.label == "10:50〜10:59")
        #expect(slots.reduce(0) { $0 + $1.events.count } == 4)
    }

    /// 「ツリーで表示」：詳細に出ている記録が、1件も欠けずにツリーへ並ぶ
    @Test func focusedTreeShowsEveryEventOfTheSlot() {
        let events = [event("2026-12-30 21:20:01", .appSwitch), event("2026-12-30 21:20:05", .copy), event("2026-12-30 21:21:00", .appSwitch, "Safari"),
                      event("2026-12-30 21:22:00", .appSwitch, "Safari"), event("2026-12-30 21:23:00"), event("2026-12-30 21:24:00"), event("2026-12-30 21:30:00")]
        let slot = Timeline.slots(events, hours: 21...21).first { $0.start == 21 * 60 + 20 }!
        let span = DayTimes(from: slot.start, until: slot.start + 9).span(on: events[0].time)
        let roots = TreeBuilder.build(events, in: span, every: .ten, everySwitch: true)
        let shown = TreeBuilder.rows(roots, expanded: TreeBuilder.branches(roots)).filter {
            switch $0.content { case .event, .member, .switched: true; default: false }
        }
        #expect(slot.events.count == 6 && shown.count == 6)
        #expect(Set(shown.map(\.id)).count == 6)
    }

    @Test func followsFiltersLikeTheTree() {
        let events = [event("2026-12-30 09:00:00"), event("2026-12-30 09:05:00", .appSwitch, "loginwindow"), event("2026-12-30 12:30:00", .copy, "Safari")]
        func count(_ filter: TreeFilter = TreeFilter(), _ times: DayTimes = DayTimes()) -> Int {
            Timeline.slots(events, filter: filter, in: times.span(on: events[0].time), hours: 0...23).reduce(0) { $0 + $1.events.count }
        }
        #expect(count() == 2) // 裏で動く部品への切り替えは出さない
        #expect(count(TreeFilter(kinds: [.copy])) == 1)
        #expect(count(TreeFilter(), DayTimes(from: 720, until: 780)) == 1)
    }

    @Test func countsDaysNewestFirst() {
        let all = tally([event("2026-12-28 23:59:59"), event("2026-12-29 00:00:00", .copy), event("2026-12-29 13:00:00"), event("2026-12-30 08:00:00", .appSwitch, "loginwindow")])
        #expect(all.days().map(\.id) == ["2026-12-29", "2026-12-28"])
        #expect(all.days().map(\.count) == [2, 1])
        #expect(all.days(TreeFilter(kinds: [.copy])).map(\.count) == [1, 0]) // 当てはまらない日も一覧には残す
        #expect(all.days(TreeFilter(), times: DayTimes(from: 700, until: 800)).map(\.count) == [1, 0])
        #expect(all.hours == 0...23)
        #expect(Tally().hours == nil && Tally().days().isEmpty)
    }

    @Test func dayCountsMatchTheBars() {
        var x = 7
        func random(_ n: Int) -> Int { x = x * 16807 % 2147483647; return x % n }
        let events = (0..<3000).map { _ in
            event(String(format: "2026-12-%02d %02d:%02d:%02d", 1 + random(9), random(24), random(60), random(60)), TreeFilter.kinds[random(6)], ["メモ", "Safari", "loginwindow"][random(3)])
        }
        let all = tally(events)
        for filter in [TreeFilter(), TreeFilter(apps: ["Safari"]), TreeFilter(kinds: [.appSwitch])] {
            for day in all.days(filter) {
                let today = events.filter { Calendar.current.isDate($0.time, inSameDayAs: day.day) }
                #expect(Timeline.slots(today, filter: filter, hours: all.hours!).reduce(0) { $0 + $1.events.count } == day.count)
            }
        }
    }

    @Test func showsWhereADragWent() {
        func drag(_ from: String, _ to: String) -> String? {
            var e = event("2026-12-30 09:00:00", .drag, "Finder")
            (e.summary, e.detail) = ("ファイル：地図.png", "/Users/sample/Documents/地図.png\n\nどこから：\(from)\nどこへ：\(to)\n移した先：/Users/sample/Desktop/地図.png")
            return e.route
        }
        #expect(drag("Finder「書類」", "プレビュー「見積書.pdf」") == "Finder → プレビュー")
        #expect(drag("Finder「書類」", "Finder「デスクトップ」") == "書類 → デスクトップ")
        #expect(drag("Finder「書類」", "Finder") == "Finder → Finder")
        #expect(event("2026-12-30 09:00:00", .drag).route == nil) // 場所を残していない古い記録
    }

    @Test func barsSwellAroundThePointer() {
        let near = (0...6).map { Timeline.swell(distance: Double($0) * 6, row: 6) }
        #expect(near[0] == 1 && zip(near, near.dropFirst()).allSatisfy { $0 > $1 } && near[6] < 0.01) // 離れるほど小さく、遠くは動かない
        #expect(Timeline.swell(distance: -9, row: 6) == Timeline.swell(distance: 9, row: 6))
        #expect(Timeline.swell(distance: 13, row: 26) > 0.7) // 棒の端に重ねても、その棒が一番大きい
    }

    @Test func groupsAppsAndKinds() {
        let slot = TimeSlot(start: 545 / 10 * 10, events: [event("2026-12-30 09:08:00", .paste), event("2026-12-30 09:07:00", .copy, "Safari"), event("2026-12-30 09:06:00", .paste)])
        #expect(slot.apps.map(\.name) == ["メモ", "Safari"] && slot.apps[0].events.count == 2)
        #expect(slot.kinds.map(\.kind) == [.copy, .paste] && slot.kinds.map(\.count) == [1, 2])
    }
}
