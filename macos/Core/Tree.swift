import Foundation

/// ツリーの1項目。時刻 → アプリ → 操作 の順で、続けてした同じ操作は1つにまとめる。
struct TreeNode: Identifiable, Sendable {
    enum Content: Hashable, Sendable {
        case minute(String)
        /// 題名は、どの操作も同じウインドウの時だけ。count は操作の数
        case app(name: String, title: String, count: Int)
        /// 切り替えただけのアプリをまとめる「アクティブ」の枝
        case active
        /// 「アクティブ」の中の1件。切り替えた時刻と、その時のアプリ
        case switched(time: Date, name: String, title: String)
        /// 1件だけの操作。開かなくても全部読めるように並べる
        case event(HistoryEvent)
        /// 続けてした同じ操作をまとめる枝。時刻は一番新しい操作の物
        case run(EventKind, time: Date, count: Int)
        /// まとめた枝の中の1件
        case member(HistoryEvent)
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
    func contains(minutes: Int) -> Bool { !isReversed && from <= minutes && minutes <= until }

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
    /// 同じ操作がこの回数以上続いたら、1行にまとめる
    static let runLength = 2

    /// 「時刻 → アプリ → 操作」に新しい順で組み立てる。
    /// id は古い側の記録を基準に決めるので、新しい記録が増えても変わらない（開閉の状態が保たれる）。
    /// everySwitch は、省かずに全部の「アクティブ」を並べる時（タイムラインの詳細と中身を揃えるため）。
    static func build(_ events: [HistoryEvent], filter: TreeFilter = TreeFilter(), in span: TimeSpan = TimeSpan(), every interval: GroupInterval = .one, everySwitch: Bool = false) -> [TreeNode] {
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
            // 使った順のまま、同じアプリの操作が続く所を1つにまとめる。切り替えただけのアプリは、間に入っても分けない
            let operations = minute.items.filter { $0.element.kind != .appSwitch }
            var nodes = chunks(operations, by: \.element.appName).map { (time: $0.items[0].element.time, node: app($0.key, $0.items)) }
            let operated = Set(operations.map(\.element.appName))
            let switches = minute.items.filter {
                $0.element.kind == .appSwitch && (everySwitch || !operated.contains($0.element.appName))
            }
            if let newest = switches.first {
                nodes.append((newest.element.time, TreeNode(id: "s\(heading.text)", content: .active, children: switched(switches, merging: !everySwitch))))
            }
            nodes.sort { $0.time > $1.time }
            roots.append(TreeNode(id: "m\(minute.key)", content: .minute(heading.text), children: nodes.map(\.node)))
        }
        return roots
    }

    /// 操作のあるアプリの枝。切り替えは枝ができること自体で分かるので、行を出さない（記録には残る）
    private static func app(_ name: String, _ items: [Item]) -> TreeNode {
        let titles = Set(items.map(\.element.windowTitle))
        func window(_ event: HistoryEvent) -> String { titles.count > 1 ? event.windowTitle : "" }
        return TreeNode(
            id: "a\(items.last!.offset)",
            content: .app(name: name, title: titles.count == 1 ? titles.first! : "", count: items.count),
            children: chunks(items, by: \.element.kind).flatMap { run in
                let isLong = run.items.count >= runLength
                let nodes = run.items.map { item in
                    let event = item.element.tidied
                    return TreeNode(id: "e\(item.offset)", content: isLong ? .member(event) : .event(event), window: window(event))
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
    private static func switched(_ items: [Item], merging: Bool) -> [TreeNode] {
        chunks(items, by: { [$0.element.appName, $0.element.windowTitle] + (merging ? [] : [String($0.offset)]) }).map { group in
            TreeNode(id: "a\(group.items.last!.offset)",
                     content: .switched(time: group.items.last!.element.time, name: group.key[0], title: group.key[1]))
        }
    }

    /// 押した時に一緒に開く枝。時刻の見出しを開いたら、アプリの中まで見えるようにする。
    static func opening(_ id: String, in roots: [TreeNode]) -> Set<String> {
        Set(roots.first { $0.id == id }?.children.map(\.id) ?? []).union([id])
    }

    /// 開ける枝の全部
    static func branches(_ roots: [TreeNode]) -> Set<String> {
        roots.reduce(into: []) { found, node in
            guard !node.children.isEmpty else { return }
            found.insert(node.id)
            found.formUnion(branches(node.children))
        }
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
