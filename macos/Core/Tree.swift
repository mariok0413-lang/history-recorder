import Foundation

/// ツリーの1項目。時刻 → アプリ → 操作 → 詳細 の4段。
struct TreeNode: Identifiable, Sendable {
    enum Content: Hashable, Sendable {
        case minute(String)
        case app(name: String, title: String)
        case event(HistoryEvent)
        case detail(HistoryEvent)
    }

    let id: String
    let content: Content
    var children: [TreeNode] = []
}

/// 画面に並べる1行。ガイド線を描くのに必要な情報を持つ。
struct TreeRow: Identifiable, Hashable, Sendable {
    let id: String
    let content: TreeNode.Content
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
    static let kinds: [EventKind] = [.click, .copy, .cut, .paste, .drag]

    var apps: Set<String> = []
    var kinds: Set<EventKind> = []

    var isActive: Bool { !apps.isEmpty || !kinds.isEmpty }

    /// アプリだけで絞った時は、切り替わっただけの枝も残す。操作で絞った時は、当てはまる操作だけにする。
    func accepts(_ event: HistoryEvent) -> Bool {
        (apps.isEmpty || apps.contains(event.appName)) && (kinds.isEmpty || kinds.contains(event.kind))
    }
}

enum TreeBuilder {
    /// 「分 → アプリ → 操作」に新しい順で組み立てる。
    /// id は古い側の記録を基準に決めるので、新しい記録が増えても変わらない（開閉の状態が保たれる）。
    static func build(_ events: [HistoryEvent], filter: TreeFilter = TreeFilter()) -> [TreeNode] {
        // 番号を付けてから絞るので、絞り込みを変えても id は変わらない
        let sorted = events.enumerated().filter { filter.accepts($0.element) }.sorted {
            $0.element.time != $1.element.time ? $0.element.time > $1.element.time : $0.offset < $1.offset
        }
        var roots: [TreeNode] = []
        for minute in chunks(sorted, by: { Timestamp.format($0.element.time, "yyyy/MM/dd HH:mm") }) {
            let apps = chunks(minute.items, by: { [$0.element.appName, $0.element.windowTitle] }).map { group in
                TreeNode(
                    id: "a\(group.items.last!.offset)",
                    content: .app(name: group.key[0], title: group.key[1]),
                    // アプリの切り替えは枝ができること自体で分かるので、行は出さない（Windows版と同じ。記録には残る）
                    children: group.items.filter { $0.element.kind != .appSwitch }.map { item in
                        TreeNode(
                            id: "e\(item.offset)",
                            content: .event(item.element),
                            children: item.element.hasDetail
                                ? [TreeNode(id: "d\(item.offset)", content: .detail(item.element))] : []
                        )
                    }
                )
            }
            roots.append(TreeNode(id: "m\(minute.key)", content: .minute(minute.key), children: apps))
        }
        return roots
    }

    static func rows(_ roots: [TreeNode], expanded: Set<String>) -> [TreeRow] {
        var rows: [TreeRow] = []
        func visit(_ nodes: [TreeNode], depth: Int, passThrough: [Bool]) {
            for (i, node) in nodes.enumerated() {
                let isLast = i == nodes.count - 1
                let isOpen = !node.children.isEmpty && expanded.contains(node.id)
                rows.append(TreeRow(
                    id: node.id, content: node.content, depth: depth,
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
