import AppKit
import Testing

@Suite(.serialized)
struct BoardContentTests {
    /// 本物のクリップボードには触らず、テスト用の置き場所で確かめる
    @Test func readsFilesTextAndLinksButNothingElse() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }

        func put(_ objects: [any NSPasteboardWriting]) -> BoardContent? {
            board.clearContents()
            board.writeObjects(objects)
            return BoardContent.read(board, expecting: board.changeCount)
        }
        let file = put([URL(filePath: "/tmp/写真.png") as NSURL])
        #expect(file == BoardContent(short: "写真.png", summary: "ファイル：写真.png", detail: "/tmp/写真.png", files: ["/tmp/写真.png"]))
        #expect(put([URL(filePath: "/tmp/a") as NSURL, URL(filePath: "/tmp/b") as NSURL])?.summary == "ファイル 2 件")
        #expect(put(["一行目\n二行目" as NSString]) == BoardContent(short: "一行目", summary: "一行目", detail: "一行目\n二行目"))
        #expect(put([try #require(NSURL(string: "https://example.com/"))])?.summary == "https://example.com/")

        // ブラウザのタブなど、アプリの中だけの印は残さない
        let item = NSPasteboardItem()
        item.setData(Data([1]), forType: .init("com.example.tab"))
        #expect(put([item]) == nil)
        // 読む間に入れ替わった物は使わない
        #expect(BoardContent.read(board, expecting: board.changeCount - 1) == nil)
    }

    @Test func dragSaysWhereFromAndWhereTo() {
        let photo = BoardContent(short: "写真.png", summary: "ファイル：写真.png", detail: "/例/写真.png")
        let desktop = BoardContent.Place(app: "Finder", title: "デスクトップ", isFolder: true)
        let papers = BoardContent.Place(app: "Finder", title: "書類", isFolder: true)
        let mail = BoardContent.Place(app: "メール", title: "新規メッセージ", isFolder: false)
        #expect(photo.moving(from: desktop, to: papers).summary == "ファイル：写真.png（デスクトップ → 書類）")
        #expect(photo.moving(from: desktop, to: mail).summary == "ファイル：写真.png（デスクトップ → メール）")
        #expect(photo.moving(from: mail, to: mail).summary == "ファイル：写真.png（メール の中）")
        #expect(photo.moving(from: desktop, to: mail).detail
            == "/例/写真.png\n\nどこから：Finder「デスクトップ」\nどこへ：メール「新規メッセージ」")
        let long = BoardContent.text(String(repeating: "あ", count: 50)).moving(from: desktop, to: papers).summary
        #expect(long.hasSuffix("…（デスクトップ → 書類）"))
    }

    /// 「ドラッグ」の下には元の場所、「ドロップ」の下には動かした後の場所を出す。文字はどちらも全文
    @Test(arguments: [
        ("文字", "メモ\n", "", [], []),
        ("文字", "1行目\n2行目", "", ["1行目\n2行目"], ["1行目\n2行目"]),
        ("ファイル：写真.png", "/元/写真.png", "\n移した先：/先/写真 2.png", ["/元/写真.png"], ["/先/写真 2.png"]),
        ("ファイル：写真.png", "/元/写真.png", "", ["/元/写真.png"], []),
        ("ファイル 2 件", "/元/a\n/元/b", "\n移した先：/先/a\n移した先：/先/b", ["/元/a\n/元/b"], ["/先/a\n/先/b"]),
    ])
    func branchesShowTheirOwnPlace(summary: String, payload: String, arrived: String, drag: [String], drop: [String]) throws {
        let event = HistoryEvent(time: .now, kind: .drag, summary: summary, detail: payload + "\n\nどこから：A\nどこへ：B" + arrived)
        let node = try #require(TreeBuilder.build([event]).first?.children.first?.children.first)
        #expect(node.children.map { $0.children.map(\.content) }.last == [.item(name: try #require(event.drag).item, place: "B")])
        let shown = node.children.map { $0.children[0].children.map { if case .detail(let e) = $0.content { e.detail } else { "" } } }
        #expect(shown == [drag, drop])
    }

    @Test func followsMovedFiles() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "hr-move-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appending(path: "先"), withIntermediateDirectories: true)
        let files = ["a.txt", "b.txt", "残る.txt"].map { root.appending(path: $0) }
        for file in files { try Data("x".utf8).write(to: file) }

        let track = FileTrack(paths: files.prefix(2).map(\.path) + ["/ない/ファイル"])
        #expect(await track.moved(within: .zero) == [])
        async let moved = track.moved(within: .seconds(5))
        try await Task.sleep(for: .milliseconds(200))
        try fm.moveItem(at: files[0], to: root.appending(path: "先/a.txt"))
        try fm.moveItem(at: files[1], to: root.appending(path: "先/b 2.txt")) // 同じ名前があって、名前が変わった時
        #expect(await moved.map { URL(filePath: $0).pathComponents.suffix(2).joined(separator: "/") } == ["先/a.txt", "先/b 2.txt"])

        #expect(await FileTrack(paths: [files[2].path]).moved(within: .milliseconds(150)) == [])
    }

    @Test(arguments: [
        ("/先/a.txt", true), ("/先/a 2.txt", true), ("/先/aのコピー.txt", true), ("/先/aのコピー 3.txt", true), ("/先/a copy.txt", true),
        ("/元/a.txt", false), ("/先/a.pdf", false), ("/先/ab.txt", false), ("/先/a.txt.tmp", false), ("/先/a 2025年.txt", false),
    ])
    func recognizesPastedNames(path: String, expected: Bool) {
        #expect(FileArrival.isCopy(path, of: "/元/a.txt") == expected)
    }

    @Test func ignoresBackstagePlaces() {
        for path in ["/private/var/a", "/Users/n/Library/Caches/a", "/Users/n/.tmp/a"] { #expect(FileArrival.isBackstage(path)) }
        for path in ["/Users/n/Desktop/a", "/Volumes/USB/a", "/Users/n/Library/Mobile Documents/com~apple~CloudDocs/a", "/Users/n/.env"] {
            #expect(!FileArrival.isBackstage(path))
        }
    }

    /// 貼り付けの代わりに写して、できた場所を見つける。フォルダの中の同じ名前の物は選ばない
    @Test func findsPastedFiles() async throws {
        let fm = FileManager.default
        let root = fm.homeDirectoryForCurrentUser.appending(path: "hr-paste-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        for name in ["元/箱", "先"] { try fm.createDirectory(at: root.appending(path: name), withIntermediateDirectories: true) }
        let files = ["元/a.txt", "元/箱"].map { root.appending(path: $0) }
        for file in [files[0], files[1].appending(path: "箱")] { try Data("x".utf8).write(to: file) }
        try await Task.sleep(for: .milliseconds(500))

        let start = FileArrival.now
        try fm.copyItem(at: files[0], to: root.appending(path: "先/a 2.txt")) // 見始める前にできた物も拾う
        async let found = FileArrival.find(files.map { $0.path(percentEncoded: false) }, since: start, within: .seconds(8))
        try await Task.sleep(for: .milliseconds(300))
        try fm.copyItem(at: files[1], to: root.appending(path: "先/箱"))
        #expect(await found.map { $0.replacing(root.path(percentEncoded: false), with: "") } == ["/先/a 2.txt", "/先/箱"])
    }

    @Test func dragOpensIntoTwoBranches() throws {
        let photo = BoardContent(short: "写真.png", summary: "ファイル：写真.png", detail: "/例/写真.png")
        let moved = photo.moving(from: .init(app: "Finder", title: "デスクトップ", isFolder: true),
                                 to: .init(app: "メール", title: "新規", isFolder: false))
        let event = HistoryEvent(time: .now, kind: .drag, appName: "メール", summary: moved.summary, detail: moved.detail)
        let roots = TreeBuilder.build([event])
        let node = try #require(roots.first?.children.first?.children.first)
        #expect(node.children.map(\.content) == [.step("ドラッグ"), .step("ドロップ")])
        #expect(node.children[0].children[0].content == .item(name: "写真.png", place: "Finder「デスクトップ」"))
        #expect(node.children[1].children[0].content == .item(name: "写真.png", place: "メール「新規」"))
        // ファイルの場所は、もう一段開くと見られる
        #expect(node.children[0].children[0].children.count == 1)
        // 1回押すだけで、中の2つも開く
        #expect(TreeBuilder.opening(node.id, in: roots) == ["e0", "f0", "t0"])

        // 場所を残していない古い記録は、今まで通りの詳細で出す
        let old = HistoryEvent(time: .now, kind: .drag, summary: "ファイル：a.png", detail: "/例/a.png")
        #expect(TreeBuilder.build([old])[0].children[0].children[0].children.map(\.content) == [.detail(old)])
        // Windows 版の記録（場所ではなく名前だけ）
        let windows = HistoryEvent(time: .now, kind: .drag, summary: "ファイル：a.png（書類 → chrome）",
                                   detail: "a.png\n\nどこから：explorer「書類」\nどこへ：chrome")
        #expect(windows.drag == .init(item: "a.png", payload: "a.png", from: "explorer「書類」", to: "chrome", arrived: "a.png"))
    }

    @Test func menuItemsAreRecognized() {
        for name in ["貼り付け", "貼り付け お6V", "ペースト ⌘V", "ペーストしてスタイルを合わせる", "Paste and Match Style"] {
            #expect(Privacy.menuCommand(name) == .paste)
        }
        for name in ["切り取り", "カット ⌘X", "Cut"] { #expect(Privacy.menuCommand(name) == .cut) }
        for name in ["コピー", "ペーストボード", "貼り付け先", "カットアウト", "Cute", "すべて選択", ""] {
            #expect(Privacy.menuCommand(name) == nil)
        }
    }

    @Test func typedTitlesAreHidden() {
        #expect(Privacy.showsTypedTextInTitle(bundleID: "com.apple.Notes"))
        #expect(!Privacy.showsTypedTextInTitle(bundleID: "com.apple.Safari"))
        #expect(!Privacy.showsTypedTextInTitle(bundleID: nil))
    }

    @Test func newKindsKeepTheirNumbers() {
        #expect(EventKind.cut.rawValue == 6)
        #expect(EventKind.drag.rawValue == 7)
        #expect(TreeFilter.kinds.map(\.label) == ["クリック", "コピー", "切り取り", "貼り付け", "ドラッグ&ドロップ", "アクティブ"])
    }
}
