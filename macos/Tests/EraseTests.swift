import Foundation
import Testing

struct EraseTests {
    private let store: Store
    private let fm = FileManager.default

    init() throws {
        store = Store(root: fm.temporaryDirectory.appending(path: "hr-erase-\(UUID().uuidString)"))
        try store.prepare()
        func add(_ day: String, _ kind: EventKind, _ app: String, image: String? = nil) throws {
            try store.append(HistoryEvent(time: #require(Timestamp.date(from: "2026-12-\(day)T10:00:00")), kind: kind, appName: app, imageFile: image))
            if let image { try Data("x".utf8).write(to: store.imgDir.appending(path: image)) }
        }
        try add("01", .copy, "メモ")
        try add("01", .click, "Safari", image: "click-20261201-100000-000.png")
        try add("02", .click, "メモ", image: "click-20261202-100000-000.png")
        try add("02", .appSwitch, "Safari")
        // 読めない行、記録から外れた画像、関係ないファイル
        let log = store.logDir.appending(path: "2026-12-02.jsonl")
        try (Data([0xEF, 0xBB, 0xBF]) + Data(contentsOf: log) + Data("こわれた行\n".utf8)).write(to: log)
        for name in ["click-20261203-100000-000.png", "photo.png"] { try Data("x".utf8).write(to: store.imgDir.appending(path: name)) }
        try Data("x".utf8).write(to: store.logDir.appending(path: "memo.txt"))
    }

    /// 電源が落ちるなどして最後の行が途中で切れていても、次の記録は読める
    @Test func appendsAfterBrokenLine() throws {
        let time = try #require(Timestamp.date(from: "2026-12-05T10:00:00")), log = store.logURL(for: time)
        try store.append(HistoryEvent(time: time, kind: .copy, appName: "前"))
        try (Data(contentsOf: log) + Data(#"{"Time":"2026-12-05T10:0"#.utf8)).write(to: log)
        for name in ["次", "その次"] { try store.append(HistoryEvent(time: time, kind: .copy, appName: name)) }
        #expect(store.load(day: time).map(\.appName) == ["前", "次", "その次"])
        #expect(try String(contentsOf: log, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).count == 5)
    }

    private func names(_ dir: URL) throws -> [String] { try fm.contentsOfDirectory(atPath: dir.path).sorted() }
    private func erase(_ filter: TreeFilter, in span: TimeSpan = TimeSpan()) throws -> Int {
        let expected = store.tally().count(filter, in: span)
        let count = try store.erase(filter, in: span, before: .now.addingTimeInterval(5))
        #expect(count == expected) // 見せた件数と、消えた件数が同じ
        #expect(store.tally().count(filter, in: span) == 0)
        return count
    }

    @Test func byApp() throws {
        defer { try? fm.removeItem(at: store.root) }
        #expect(store.tally().apps == ["Safari", "メモ"])
        #expect(try erase(TreeFilter(apps: ["メモ"])) == 2)
        #expect(store.tally().count(TreeFilter()) == 2)
        #expect(try names(store.imgDir) == ["click-20261201-100000-000.png", "click-20261203-100000-000.png", "photo.png"])
        let rest = try String(contentsOf: store.logDir.appending(path: "2026-12-02.jsonl"), encoding: .utf8)
        #expect(rest.contains("こわれた行")) // 分からない行は、選んで消す時には残す
    }

    @Test func byKindAndBoth() throws {
        defer { try? fm.removeItem(at: store.root) }
        #expect(try erase(TreeFilter(apps: ["Safari"], kinds: [.click])) == 1)
        #expect(try names(store.logDir) == ["2026-12-01.jsonl", "2026-12-02.jsonl", "memo.txt"])
        #expect(try erase(TreeFilter(kinds: [.click])) == 1)
        #expect(store.tally().count(TreeFilter()) == 2)
    }

    /// 期間の始まりは含み、終わりは含まない。期間の外と、分からない行・画像は残す
    @Test func bySpan() throws {
        defer { try? fm.removeItem(at: store.root) }
        let at = { (text: String) in try #require(Timestamp.date(from: "2026-12-\(text)")) }
        #expect(try erase(TreeFilter(), in: TimeSpan(from: at("01T10:00:01"), until: at("02T10:00:00"))) == 0)
        #expect(try names(store.logDir) == ["2026-12-01.jsonl", "2026-12-02.jsonl", "memo.txt"])
        #expect(try erase(TreeFilter(apps: ["メモ"]), in: TimeSpan(from: at("02T10:00:00"), until: at("02T10:01:00"))) == 1)
        #expect(try String(contentsOf: store.logDir.appending(path: "2026-12-02.jsonl"), encoding: .utf8).contains("こわれた行"))
        #expect(try erase(TreeFilter(), in: TimeSpan(until: at("02T00:00:00"))) == 2)
        #expect(store.tally().count(TreeFilter()) == 1)
        #expect(try names(store.imgDir) == ["click-20261203-100000-000.png", "photo.png"])
    }

    @Test func nothingMatches() throws {
        defer { try? fm.removeItem(at: store.root) }
        let before = try Data(contentsOf: store.logDir.appending(path: "2026-12-02.jsonl"))
        #expect(try erase(TreeFilter(apps: ["ない"])) == 0)
        #expect(try Data(contentsOf: store.logDir.appending(path: "2026-12-02.jsonl")) == before)
    }

    @Test func everything() throws {
        defer { try? fm.removeItem(at: store.root) }
        #expect(try erase(TreeFilter()) == 4)
        #expect(try names(store.logDir) == ["memo.txt"])
        #expect(try names(store.imgDir) == ["photo.png"]) // ほかのファイルには触らない
    }

    @Test func keepsImageMadeAfterStart() throws {
        defer { try? fm.removeItem(at: store.root) }
        _ = try store.erase(TreeFilter(), before: .distantPast)
        #expect(try names(store.imgDir) == ["click-20261203-100000-000.png", "photo.png"])
    }
}
