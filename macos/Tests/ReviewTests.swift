import Foundation
import Testing

struct ReviewTests {
    private func day(_ text: String) -> Date { Timestamp.date(from: text + "T12:00:00")! }

    /// 送る項目を増やしたら、画面の説明と受け取る側も直す
    @Test func payload() throws {
        var review = Review(stars: 4, kind: .bug, message: "  = 遅い 😀\n", months: 1)
        var sent = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(review)) as? [String: Any])
        #expect(Set(sent.keys) == ["app", "stars", "kind", "message", "months", "os"])
        #expect(sent["app"] as? String == "History Recorder" && sent["stars"] as? Int == 4 && sent["months"] as? Int == 1 && sent["os"] as? String == "Mac")
        #expect(sent["kind"] as? String == "不具合" && sent["message"] as? String == "= 遅い 😀")
        review.kind = nil
        sent = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(review)) as? [String: Any])
        #expect(sent["kind"] as? String == "")
    }

    @Test func limits() {
        #expect(!Review().canSend && Review(stars: 1).canSend && Review(stars: 5).canSend && !Review(stars: 6).canSend)
        #expect(!Review(message: String(repeating: "😀", count: 100)).isTooLong)
        #expect(Review(message: String(repeating: "😀", count: 100) + "あ").isTooLong)
        #expect(Review.accepted(Data(#"{"ok":true}"#.utf8)))
        #expect(!Review.accepted(Data(#"{"ok":false}"#.utf8)) && !Review.accepted(Data("<html>".utf8)))
    }

    @Test func oneMonth() {
        #expect(Review.months(from: day("2026-12-31"), to: day("2027-01-30")) == 0)
        #expect(Review.months(from: day("2026-12-31"), to: day("2027-01-31")) == 1)
        #expect(Review.months(from: day("2027-01-31"), to: day("2027-02-27")) == 0)
        #expect(Review.months(from: day("2025-12-31"), to: day("2026-12-31")) == 12)
        #expect(Review.months(from: day("2027-01-31"), to: day("2026-12-31")) == 0) // 時計を戻した時
    }

    @Test func noticeAfterTwoWeeks() {
        #expect(!Review.isNoticeDue(from: day("2026-12-31"), to: day("2027-01-13")))
        #expect(Review.isNoticeDue(from: day("2026-12-31"), to: day("2027-01-14")))
        #expect(!Review.isNoticeDue(from: day("2027-01-31"), to: day("2026-12-31")))
    }

    @Test func firstUse() throws {
        let (old, now) = (day("2026-11-01"), day("2026-12-31"))
        #expect(Review.firstDay(saved: nil, oldestLog: nil, now: now) == now)
        #expect(Review.firstDay(saved: nil, oldestLog: old, now: now) == old)
        #expect(Review.firstDay(saved: old, oldestLog: now, now: now) == old)

        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root)
        #expect(store.oldestDay() == nil)
        try store.prepare()
        for name in ["2026-12-03.jsonl", "2026-11-20.jsonl", "2020-01-01.txt"] { try Data().write(to: store.logDir.appending(path: name)) }
        #expect(store.oldestDay().map { Timestamp.dayName($0) } == "2026-11-20")
    }
}
