import AppKit

/// コピー・切り取り・ドラッグで運ばれている物を、記録に残す形にした物。
struct BoardContent: Equatable, Sendable {
    var short: String
    var summary: String
    var detail: String
    /// 運んでいるファイルの場所。文字の時は空
    var files: [String] = []

    /// 物をつかんだ、または離した場所
    struct Place {
        var app: String
        var title: String
        var isFolder: Bool

        /// 一覧に出す短い名前。フォルダならその名前、ほかはアプリの名前
        var name: String { isFolder && !title.isEmpty ? title : app }
        var full: String { title.isEmpty ? app : "\(app)「\(title)」" }
    }

    /// 「何を（どこから → どこへ）」の形にする。長い名前は、行き先が隠れないように縮める（全部は詳細に残る）。
    /// arrived は、動かした後のファイルの場所（分かった時だけ）。
    func moving(from: Place, to: Place, arrived: [String] = []) -> (summary: String, detail: String) {
        let route = from.name == to.name ? "\(to.name) の中" : "\(from.name) → \(to.name)"
        return ("\(summary.truncated(to: 36, suffix: "…"))（\(route)）", "\(detail)\n\nどこから：\(from.full)\nどこへ：\(to.full)"
            + arrived.map { "\n移した先：\($0)" }.joined())
    }

    static func text(_ text: String) -> BoardContent {
        let summary = text.firstLine.truncated(to: 60, suffix: "…")
        return BoardContent(short: summary, summary: summary, detail: text.truncated(to: 4000, suffix: "\n…（以下省略）"))
    }

    /// 読んでいる間に中身が入れ替わったら nil。文字でもファイルでもない物も nil。
    static func read(_ board: NSPasteboard, expecting count: Int) -> BoardContent? {
        // Finder でのコピーはファイル名も文字として入るため、ファイルを先に見る
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = board.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        let string = urls.isEmpty ? board.string(forType: .string) ?? board.string(forType: .URL) : nil
        guard board.changeCount == count else { return nil }
        if !urls.isEmpty {
            let names = urls.map(\.lastPathComponent)
            let files = urls.map { $0.path(percentEncoded: false) }
            return BoardContent(
                short: names.joined(separator: ", "),
                summary: urls.count == 1 ? "ファイル：\(names[0])" : "ファイル \(urls.count) 件",
                detail: files.joined(separator: "\n"), files: files)
        }
        guard let string, !string.isEmpty else { return nil }
        return text(string)
    }
}
