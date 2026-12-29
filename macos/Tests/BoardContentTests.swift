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
        #expect(file == BoardContent(short: "写真.png", summary: "ファイル：写真.png", detail: "/tmp/写真.png"))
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

    /// 続きを開けるかどうかは、「ドラッグ」と「ドロップ」でそろえる
    @Test(arguments: [("メモ\n", 0), ("/例/写真.png", 1), ("1行目\n2行目", 1)])
    func bothBranchesOpenTheSame(payload: String, count: Int) throws {
        let event = HistoryEvent(time: .now, kind: .drag, summary: payload.hasPrefix("/") ? "ファイル：写真.png" : "文字",
                                 detail: payload + "\n\nどこから：A\nどこへ：B")
        let node = try #require(TreeBuilder.build([event]).first?.children.first?.children.first)
        #expect(node.children.map { $0.children[0].children.count } == [count, count])
        let ids = node.children.flatMap { $0.children[0].children.map(\.id) }
        #expect(Set(ids).count == ids.count)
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
        #expect(windows.drag == .init(item: "a.png", payload: "a.png", from: "explorer「書類」", to: "chrome"))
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
        #expect(TreeFilter.kinds.map(\.label) == ["クリック", "コピー", "切り取り", "貼り付け", "ドラッグ&ドロップ"])
    }
}
