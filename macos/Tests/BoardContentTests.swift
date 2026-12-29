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

    @Test func newKindsKeepTheirNumbers() {
        #expect(EventKind.cut.rawValue == 6)
        #expect(EventKind.drag.rawValue == 7)
        #expect(TreeFilter.kinds.map(\.label) == ["クリック", "コピー", "切り取り", "貼り付け", "ドラッグ&ドロップ"])
    }
}
