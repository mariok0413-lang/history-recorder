import Foundation

/// ツリーの1項目。時刻 → アプリ → 操作 → 詳細 の4段。
struct TreeNode: Identifiable, Sendable {
    enum Content: Hashable, Sendable {
        case minute(String)
        /// 題名は、どの操作も同じウインドウの時だけ。count は操作の数
        case app(name: String, title: String, count: Int)
        /// 切り替えただけのアプリをまとめる「アクティブ」の枝
        case active
        /// 「アクティブ」の中の1件。切り替えた時刻と、その時のアプリ
        case switched(time: Date, name: String, title: String)
        case event(HistoryEvent)
        /// 同じ操作をまとめる枝。時刻は一番新しい操作の物
        case run(EventKind, time: Date, count: Int)
        /// まとめた枝の中の1件
        case member(HistoryEvent)
        case detail(HistoryEvent)
        /// ドラッグ&ドロップの中の「ドラッグ」「ドロップ」
        case step(String)
        /// 運んだ物と、その場所
        case item(name: String, place: String)
    }

    let id: String
    let content: Content
    /// ちがうウインドウの操作が混ざる枝で、その行がどのウインドウの物か
    var window = ""
    var children: [TreeNode] = []
}

/// 画面に並べる1行。ガイド線を描くのに必要な情報を持つ。
struct TreeRow: Identifiable, Hashable, Sendable {
    let id: String
    let content: TreeNode.Content
    let window: String
    let depth: Int
    let isExpandable: Bool
    let isExpanded: Bool
    /// 同じ親の中で最後の項目か
    let isLast: Bool
    /// 祖先の各段（1段目から）で、縦線がこの行を通り抜けるか
    let passThrough: [Bool]
}

/// 見る物だけに絞る条件。空なら「すべて」。記録そのものには触らない。
struct TreeFilter: Equatable, Sendable {
    static let kinds: [EventKind] = [.click, .copy, .cut, .paste, .drag, .appSwitch]

    var apps: Set<String> = []
    var kinds: Set<EventKind> = []

    var isActive: Bool { !apps.isEmpty || !kinds.isEmpty }

    /// アプリだけで絞った時は「アクティブ」も残す。操作で絞った時は、当てはまる操作だけにする。
    func accepts(_ event: HistoryEvent) -> Bool { accepts(app: event.appName, kind: event.kind) }

    func accepts(app: String, kind: EventKind) -> Bool {
        (apps.isEmpty || apps.contains(app)) && (kinds.isEmpty || kinds.contains(kind))
    }
}

/// 1日の中の、見たい時間帯。0時からの分で持つので、日付を変えても同じ時間帯で見られる
struct DayTimes: Equatable, Sendable {
    var from = 0
    var until = 24 * 60 - 1

    var isActive: Bool { self != DayTimes() }
    var isReversed: Bool { until < from }

    /// 画面に出るのは分までなので、終わりの1分は丸ごと入れる
    func span(on day: Date) -> TimeSpan {
        isActive ? TimeSpan(from: Self.date(from, on: day), until: Self.date(until, on: day).addingTimeInterval(60)) : TimeSpan()
    }

    static func date(_ minutes: Int, on day: Date) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day
    }

    static func minutes(_ time: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// 何分ごとに見出しを付けてまとめるか。最初の値は10分
enum GroupInterval: Int, CaseIterable, Sendable {
    case one = 1, five = 5, ten = 10, thirty = 30

    var label: String { "\(rawValue)分" }

    /// その時刻が入る見出し。1分なら「02:24」、10分なら「02:20 〜 02:29」
    func heading(_ time: Date) -> (start: String, text: String) {
        let minute = Timestamp.format(time, "yyyy/MM/dd HH:mm")
        guard self != .one, let value = Int(minute.suffix(2)) else { return (minute, minute) }
        func at(_ minutes: Int) -> String { minute.dropLast(2) + (minutes < 10 ? "0" : "") + "\(minutes)" }
        let first = value / rawValue * rawValue
        return (at(first), "\(at(first)) 〜 \(at(first + rawValue - 1).suffix(5))")
    }
}

enum TreeBuilder {
    /// 同じ操作がこの回数以上あれば、1行にまとめる
    static let runLength = 2

    /// 「時刻 → アプリ → 操作」に新しい順で組み立てる。
    /// id は古い側の記録を基準に決めるので、新しい記録が増えても変わらない（開閉の状態が保たれる）。
    static func build(_ events: [HistoryEvent], filter: TreeFilter = TreeFilter(), in span: TimeSpan = TimeSpan(), every interval: GroupInterval = .one) -> [TreeNode] {
        // 番号を付けてから絞るので、絞り込みを変えても id は変わらない
        let sorted = events.enumerated().filter { !$0.element.isBackgroundSwitch && filter.accepts($0.element) && span.contains($0.element.time) }.sorted {
            $0.element.time != $1.element.time ? $0.element.time > $1.element.time : $0.offset < $1.offset
        }
        var roots: [TreeNode] = []
        // 見出しは分までで決まるので、同じ分の物は作り直さない
        var starts: [Int: String] = [:]
        func start(_ time: Date) -> String {
            let minute = Int((time.timeIntervalSince1970 / 60).rounded(.down))
            if let known = starts[minute] { return known }
            let made = interval.heading(time).start
            starts[minute] = made
            return made
        }
        for minute in chunks(sorted, by: { start($0.element.time) }) {
            let heading = interval.heading(minute.items[0].element.time)
            // 行き来した順ではなく、アプリごとに1つにまとめる。並びは、最後に使った物が上
            let apps = groups(minute.items, by: \.element.appName)
            var nodes: [(time: Date, node: TreeNode)] = []
            var switchedOnly: Set<String> = []
            for (name, items) in apps {
                if let last = items.first(where: { $0.element.kind != .appSwitch }) {
                    nodes.append((last.element.time, app(name, items)))
                } else {
                    switchedOnly.insert(name)
                }
            }
            let switches = minute.items.filter { switchedOnly.contains($0.element.appName) }
            if let newest = switches.first {
                nodes.append((newest.element.time, TreeNode(id: "s\(heading.text)", content: .active, children: switched(switches))))
            }
            nodes.sort { $0.time > $1.time }
            roots.append(TreeNode(id: "m\(minute.key)", content: .minute(heading.text), children: nodes.map(\.node)))
        }
        return roots
    }

    /// 操作のあるアプリの枝。切り替えは枝ができること自体で分かるので、行を出さない（記録には残る）
    private static func app(_ name: String, _ all: [Item]) -> TreeNode {
        let items = all.filter { $0.element.kind != .appSwitch }
        let titles = Set(items.map(\.element.windowTitle))
        return TreeNode(
            id: "a\(all.last!.offset)",
            content: .app(name: name, title: titles.count == 1 ? titles.first! : "", count: items.count),
            children: groups(items, by: \.element.kind).flatMap { run in
                let isLong = run.items.count >= runLength
                let nodes = run.items.map { item in
                    let event = item.element.tidied
                    return TreeNode(
                        id: "e\(item.offset)",
                        content: isLong ? .member(event) : .event(event),
                        window: titles.count > 1 ? event.windowTitle : "",
                        // まとめた枝は、開いた時に中身まで全部並べるので、もう一段は作らない
                        children: isLong ? [] : inside(event, offset: item.offset)
                    )
                }
                guard isLong else { return nodes }
                return [TreeNode(
                    id: "r\(run.items.last!.offset)",
                    content: .run(run.key, time: run.items[0].element.time, count: nodes.count),
                    children: nodes
                )]
            }
        )
    }

    /// 「アクティブ」の中身。同じウインドウが続く所は1件にする
    private static func switched(_ items: [Item]) -> [TreeNode] {
        chunks(items, by: { [$0.element.appName, $0.element.windowTitle] }).map { group in
            TreeNode(id: "a\(group.items.last!.offset)",
                     content: .switched(time: group.items.last!.element.time, name: group.key[0], title: group.key[1]))
        }
    }

    /// 操作を開いた時の中身。ドラッグ&ドロップは「ドラッグ」と「ドロップ」の枝に分ける。
    private static func inside(_ event: HistoryEvent, offset: Int) -> [TreeNode] {
        guard let drag = event.drag else {
            return event.hasDetail ? [TreeNode(id: "d\(offset)", content: .detail(event))] : []
        }
        // 名前だけでは分からない時（ファイルの場所や長い文字）は、もう一段開くと全部見られる
        func more(_ text: String, id: String) -> [TreeNode] {
            var whole = event
            whole.detail = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !whole.detail.isEmpty, whole.detail != drag.item.trimmingCharacters(in: .whitespacesAndNewlines) else { return [] }
            return [TreeNode(id: id, content: .detail(whole))]
        }
        return [
            TreeNode(id: "f\(offset)", content: .step("ドラッグ"), children: [
                TreeNode(id: "fi\(offset)", content: .item(name: drag.item, place: drag.from), children: more(drag.payload, id: "d\(offset)")),
            ]),
            TreeNode(id: "t\(offset)", content: .step("ドロップ"), children: [
                TreeNode(id: "ti\(offset)", content: .item(name: drag.item, place: drag.to), children: more(drag.arrived, id: "td\(offset)")),
            ]),
        ]
    }

    /// 開く時に一緒に開く枝。「ドラッグ」「ドロップ」は、1回押せば中身まで見えるようにする。
    static func opening(_ id: String, in roots: [TreeNode]) -> Set<String> {
        for node in roots {
            if node.id == id {
                return Set(node.children.filter { if case .step = $0.content { true } else { false } }.map(\.id)).union([id])
            }
            let found = opening(id, in: node.children)
            if !found.isEmpty { return found }
        }
        return []
    }

    /// 新しくまとまった枝のうち、さっきまで開いていた操作が入る枝。見ている途中の詳細が、急に隠れないように開いておく。
    static func newRuns(in roots: [TreeNode], since previous: [TreeNode], holding expanded: Set<String>) -> Set<String> {
        func runs(_ roots: [TreeNode]) -> [TreeNode] {
            roots.flatMap(\.children).flatMap(\.children).filter { if case .run = $0.content { true } else { false } }
        }
        let known = Set(runs(previous).map(\.id))
        return Set(runs(roots).filter { run in
            !known.contains(run.id) && run.children.contains { expanded.contains($0.id) }
        }.map(\.id))
    }

    static func rows(_ roots: [TreeNode], expanded: Set<String>) -> [TreeRow] {
        var rows: [TreeRow] = []
        func visit(_ nodes: [TreeNode], depth: Int, passThrough: [Bool]) {
            for (i, node) in nodes.enumerated() {
                let isLast = i == nodes.count - 1
                let isOpen = !node.children.isEmpty && expanded.contains(node.id)
                rows.append(TreeRow(
                    id: node.id, content: node.content, window: node.window, depth: depth,
                    isExpandable: !node.children.isEmpty, isExpanded: isOpen,
                    isLast: isLast, passThrough: passThrough
                ))
                if isOpen {
                    visit(node.children, depth: depth + 1, passThrough: depth == 0 ? [] : passThrough + [!isLast])
                }
            }
        }
        visit(roots, depth: 0, passThrough: [])
        return rows
    }

    private typealias Item = EnumeratedSequence<[HistoryEvent]>.Element

    /// 離れていても、同じ物を1つに集める。並びは、先に出てきた順
    private static func groups<K: Hashable>(_ items: [Item], by key: (Item) -> K) -> [(key: K, items: [Item])] {
        var places: [K: Int] = [:], result: [(key: K, items: [Item])] = []
        for item in items {
            let k = key(item)
            if let place = places[k] {
                result[place].items.append(item)
            } else {
                places[k] = result.count
                result.append((k, [item]))
            }
        }
        return result
    }

    private static func chunks<T, K: Equatable>(_ items: [T], by key: (T) -> K) -> [(key: K, items: [T])] {
        var result: [(key: K, items: [T])] = []
        for item in items {
            let k = key(item)
            if result.last?.key == k {
                result[result.count - 1].items.append(item)
            } else {
                result.append((k, [item]))
            }
        }
        return result
    }
}
