import Foundation
import Testing
@testable import HistoryRecorder

struct CardsTests {
    private func event(_ minute: Int, _ kind: EventKind, _ app: String, _ text: String, window: String = "窓") -> HistoryEvent {
        let name = kind == .click ? "「\(text)」をクリック" : text
        return HistoryEvent(time: Date(timeIntervalSinceReferenceDate: Double(minute * 60)), kind: kind, appName: app, windowTitle: window, summary: name, detail: text)
    }

    @Test func copyAndPastesBecomeOneCard() {
        let cards = Cards.build([event(1, .copy, "メモ", "住所"), event(2, .click, "Safari", "検索"), event(3, .paste, "メール", "住所"), event(4, .paste, "メール", "住所"), event(5, .paste, "Safari", "住所")])
        #expect(cards.count == 2)
        #expect(cards[0].label == "コピー → 貼り付け" && cards[0].events.count == 4)
        #expect(cards[0].from.app == "メモ" && cards[0].to.map(\.app) == ["メール", "Safari"])
    }

    @Test func pasteWithoutItsCopyStandsAlone() {
        let cards = Cards.build([event(1, .copy, "メモ", "住所"), event(2, .paste, "メール", "別の文")])
        #expect(cards.map(\.label) == ["貼り付け", "コピー"])
    }

    @Test func pastedFileMatchesByName() {
        var copy = event(1, .copy, "Finder", "/Users/sample/Desktop/写真.png"), paste = event(2, .paste, "Finder", "/Users/sample/Documents/写真.png")
        copy.summary = "コピー：ファイル：写真.png"; paste.summary = "貼り付け：写真.png"
        #expect(Cards.build([copy, paste]).count == 1)
    }

    @Test func onlyClicksInARowAtTheSamePlaceAreJoined() {
        let cards = Cards.build([event(1, .click, "Safari", "次へ"), event(2, .click, "Safari", "保存"), event(3, .click, "メモ", "開く"), event(4, .click, "Safari", "送信")])
        #expect(cards.map(\.events.count) == [1, 1, 2])
        #expect(cards[2].text == "次へ、保存")
    }

    @Test func dragShowsBothPlaces() {
        var drag = event(1, .drag, "Finder", ""); drag.summary = "ファイル：写真.png"
        drag.detail = "/Users/sample/写真.png\n\nどこから：Finder「書類」\nどこへ：メール「新規メッセージ」\n移した先：/Users/sample/a.png"
        let card = Cards.build([drag])[0]
        #expect(card.from == .init(app: "Finder", detail: "書類") && card.to == [.init(app: "メール", detail: "新規メッセージ")])
    }

    @Test func filterKeepsTheWholeCard() {
        var filter = TreeFilter(); filter.kinds = [.paste]
        let cards = Cards.build([event(1, .copy, "メモ", "住所"), event(2, .paste, "メール", "住所"), event(3, .click, "メモ", "保存")], filter: filter)
        #expect(cards.count == 1 && cards[0].events.count == 2)
    }

    @Test func badgeColorIsStable() { #expect(Cards.tint("Safari") == Cards.tint("Safari") && (0..<6).contains(Cards.tint("メモ"))) }

    @Test func oneSwipeMovesOneDay() {
        var swipe = DaySwipe()
        var steps = (0..<30).compactMap { _ in swipe.move(x: -12, y: 1) }
        #expect(steps == [1]) // 左へ動かすと、右隣のタブ（前の日）。続けて動かしても1日だけ
        swipe.begin()
        steps = (0..<30).compactMap { _ in swipe.move(x: 12, y: -1) }
        #expect(steps == [-1])
    }

    @Test func verticalScrollNeverChangesTheDay() {
        var swipe = DaySwipe()
        #expect(swipe.move(x: 1, y: -10) == nil)
        #expect((0..<30).compactMap { _ in swipe.move(x: -12, y: -3) }.isEmpty)
        #expect(swipe.isSideways == false)
        swipe.begin()
        #expect(swipe.move(x: -30, y: 0) == nil) // 少し動かしただけでは変わらない
    }
}
