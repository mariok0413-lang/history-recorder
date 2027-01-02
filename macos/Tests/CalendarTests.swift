import Foundation
import Testing

private func date(_ text: String) -> Date {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return f.date(from: text.count == 10 ? text + " 00:00:00" : text)!
}
private func count(_ day: String, _ n: Int) -> DayCount { DayCount(day: date(day), id: day, count: n) }

struct CalendarTests {
    @Test func laysOutMonths() {
        let now = date("2027-01-02 13:00:00")
        let january = CalendarMonth(of: now, [], now: now)
        #expect(january.blanks == 5 && january.days.count == 31 && january.weeks == 6) // 1日は金曜
        let february = CalendarMonth(of: date("2026-02-15"), [], now: now)
        #expect(february.blanks == 0 && february.days.count == 28 && february.weeks == 4) // ちょうど4週
        #expect(CalendarMonth(of: date("2028-02-01"), [], now: now).days.count == 29)
    }

    @Test func countsAndColors() {
        let now = date("2026-12-31 13:00:00")
        let month = CalendarMonth(of: now, [count("2026-12-01", 100), count("2026-12-02", 1), count("2026-12-03", 50), count("2026-11-30", 900)], now: now)
        #expect(month.total == 151)
        #expect(month.days.prefix(4).map(\.level) == [5, 1, 3, 0])
        #expect(month.days.filter(\.canChoose).map(\.number) == [1, 2, 3, 31]) // 今日は記録がなくても選べる
    }

    @Test func movesBetweenMonths() {
        let now = date("2027-01-02 13:00:00"), days = [count("2026-10-03", 1), count("2027-01-01", 2)]
        let range = CalendarMonth.range(days, now: now)
        #expect(range.lowerBound == date("2026-10-01") && range.upperBound == date("2027-01-01"))
        #expect(CalendarMonth.move(date("2027-01-01"), by: -1) == date("2026-12-01"))
        #expect(CalendarMonth.range([], now: now).lowerBound == date("2027-01-01"))
        // 時計を戻した時など、先の日付の記録しかなくても落ちない
        #expect(CalendarMonth.range([count("2027-03-01", 1)], now: now).lowerBound == date("2027-01-01"))
    }

    @Test func groupsByHourNewestFirst() {
        let events = ["09:05:00", "09:50:00", "11:00:00", "11:00:00"].map { HistoryEvent(time: date("2026-12-30 " + $0), kind: .click, appName: "メモ") }
            + [HistoryEvent(time: date("2026-12-30 12:00:00"), kind: .appSwitch, appName: "loginwindow")]
        let hours = CalendarMonth.hours(events)
        #expect(hours.map(\.hour) == [11, 9])
        #expect(hours.map { $0.items.map(\.id) } == [[3, 2], [1, 0]])
        var filter = TreeFilter(); filter.apps = ["Safari"]
        #expect(CalendarMonth.hours(events, filter: filter).isEmpty)
    }

    @Test func heightStaysUsable() {
        #expect(CalendarMonth.height(0, in: 800) == 290)
        #expect(CalendarMonth.height(10, in: 800) == 150)
        #expect(CalendarMonth.height(9999, in: 800) == 670)
        for total in [-20, 0, 1, 100, 300] as [Double] { #expect(CalendarMonth.height(0, in: total) >= 150) }
    }
}
