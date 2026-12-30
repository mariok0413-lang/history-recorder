import Foundation

/// カード1枚。続きの操作（コピーと貼り付け、同じ所での続けたクリック）を1枚にまとめる
struct HistoryCard: Identifiable, Equatable, Sendable {
    let id: Int
    /// 古い順
    var events: [HistoryEvent]

    var first: HistoryEvent { events[0] }
    var last: HistoryEvent { events[events.count - 1] }
    var kind: EventKind { first.kind }

    /// 見出し。「コピー → 貼り付け」のように、流れが分かる名前
    var label: String { isCarried ? "\(kind.label) → \(EventKind.paste.label)" : kind.label }
    var isCarried: Bool { [.copy, .cut].contains(kind) && events.count > 1 }

    var time: String {
        let from = Timestamp.format(first.time, "HH:mm"), to = Timestamp.format(last.time, "HH:mm")
        return from == to ? from : "\(from)〜\(to)"
    }

    var text: String {
        switch kind {
        case .appSwitch: ""
        case .click: events.map { $0.listed.title.firstLine }.joined(separator: "、")
        default: first.listed.title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    typealias Spot = HistoryEvent.Spot

    var from: Spot { first.drag.map { Spot($0.from) } ?? Spot(app: first.appName, detail: first.windowTitle) }
    /// 行き先。同じ所へ何度も貼り付けた時は1つにする
    var to: [Spot] {
        if let drag = first.drag { return [Spot(drag.to)] }
        guard isCarried else { return [] }
        var seen: Set<Spot> = []
        return events.dropFirst().map { Spot(app: $0.appName, detail: $0.windowTitle) }.filter { seen.insert($0).inserted }
    }
}

enum Cards {
    /// 新しい順のカード。条件に合う記録が1つでもあれば、流れが分かるよう全部入れたまま出す
    static func build(_ events: [HistoryEvent], filter: TreeFilter = TreeFilter(), in span: TimeSpan = TimeSpan()) -> [HistoryCard] {
        let sorted = events.enumerated().filter { !$0.element.isBackgroundSwitch }
            .sorted { $0.element.time != $1.element.time ? $0.element.time < $1.element.time : $0.offset < $1.offset }
        var cards: [HistoryCard] = [], copied: [String: Int] = [:]
        var previous: Int?
        for (offset, raw) in sorted {
            let event = raw.tidied
            var at: Int?
            switch event.kind {
            case .paste: at = copied[key(event)]
            case .click, .appSwitch:
                if let i = previous, cards[i].kind == event.kind, cards[i].last.appName == event.appName, cards[i].last.windowTitle == event.windowTitle { at = i }
            default: break
            }
            if let at {
                cards[at].events.append(event)
            } else {
                at = cards.count
                cards.append(HistoryCard(id: offset, events: [event]))
            }
            if [.copy, .cut].contains(event.kind) { copied[key(event)] = at }
            previous = at
        }
        return cards.enumerated()
            .filter { $0.element.events.contains { filter.accepts($0) && span.contains($0.time) } }
            .sorted { $0.element.last.time != $1.element.last.time ? $0.element.last.time > $1.element.last.time : $0.offset > $1.offset }
            .map(\.element)
    }

    /// 同じ物かどうかを比べる文。ファイルは、貼り付けると場所が変わるので名前で比べる
    private static func key(_ event: HistoryEvent) -> String {
        let text = event.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard event.isFilePath else { return text.isEmpty ? event.listed.title : text }
        return "/" + text.split(whereSeparator: \.isNewline).map { $0.split(separator: "/").last.map(String.init) ?? "" }.joined(separator: "/")
    }

    /// アプリの印の色の番号。同じ名前はいつも同じ色で、Windows 版とも揃う
    static func tint(_ app: String) -> Int { app.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 9973 } % 6 }
}
