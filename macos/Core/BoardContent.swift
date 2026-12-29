import AppKit

/// コピー・切り取り・ドラッグで運ばれている物を、記録に残す形にした物。
struct BoardContent: Equatable, Sendable {
    var short: String
    var summary: String
    var detail: String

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
            return BoardContent(
                short: names.joined(separator: ", "),
                summary: urls.count == 1 ? "ファイル：\(names[0])" : "ファイル \(urls.count) 件",
                detail: urls.map { $0.path(percentEncoded: false) }.joined(separator: "\n"))
        }
        guard let string, !string.isEmpty else { return nil }
        return text(string)
    }
}
