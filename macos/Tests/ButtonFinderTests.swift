import AppKit
import Testing

struct ButtonNameTests {
    /// 前後に付いた絵の読み違いだけを外し、名前の一部の記号は残す
    @Test(arguments: [
        ("♥ 02:30:36 クリック 5件", "02:30:36 クリック 5件"), ("♪ 02:30:36", "02:30:36"), ("」 02:30:36", "02:30:36"),
        ("> 設定", "設定"), ("← 戻る", "戻る"), ("ニュース ×", "ニュース"), ("ニュース✕", "ニュース"), ("保存 ■", "保存"),
        ("日時：すべて 〜", "日時：すべて"), ("・項目", "項目"), ("▶ ● 再生", "再生"),
        ("+81", "+81"), ("×2", "×2"), ("C++", "C++"), ("20℃", "20℃"), ("削除…", "削除…"), ("@neko", "@neko"), ("#話題", "#話題"),
        ("「保存」", "「保存」"), ("設定（詳細）", "設定（詳細）"), ("よろしい？", "よろしい？"), ("10時〜", "10時〜"), ("A > B", "A > B"),
    ])
    func tidiesNames(raw: String, expected: String) {
        #expect(ButtonName.tidy(raw) == expected)
    }

    @Test func picturesAloneHaveNoName() {
        for raw in ["♥", "> >", "・・・", "", "×"] { #expect(ButtonName.tidy(raw) == nil, "\(raw)") }
    }

    /// 前の記録も、一覧ではきれいに見せる
    @Test func tidiesOldRecords() {
        let old = HistoryEvent(time: .now, kind: .click, appName: "A", summary: "「♥ 開く」をクリック", detail: "♥ 開く", elementName: "♥ 開く")
        #expect(old.tidied.summary == "「開く」をクリック" && old.tidied.detail == "開く")
        let copy = HistoryEvent(time: .now, kind: .copy, appName: "A", summary: "コピー：♥ 開く", detail: "♥ 開く")
        #expect(copy.tidied == copy) // コピーした文は、そのまま
    }
}

struct ButtonFinderTests {
    private let size = CGSize(width: 560, height: 360)

    /// 暗い画面に、角の丸いボタン・枠のない文字・絵だけのボタンを描いた見本（実際の撮影と同じ2倍の細かさ）
    private func screen(background: CGFloat, button: CGFloat, label: String = "変更を保存") -> CGImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1120, pixelsHigh: 720, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
        context.translateBy(x: 0, y: 720)
        context.scaleBy(x: 2, y: -2)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSColor(white: background, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 560, height: 360).fill()
        // ボタンの後ろのカード
        NSColor(white: (background + button) / 2, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 150, y: 140, width: 300, height: 72), xRadius: 10, yRadius: 10).fill()
        NSColor(white: button, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 200, y: 160, width: 120, height: 32), xRadius: 8, yRadius: 8).fill()
        NSBezierPath(ovalIn: NSRect(x: 400, y: 160, width: 30, height: 30)).fill()
        let color = NSColor(white: background > 0.5 ? 0.05 : 0.95, alpha: 1)
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: color]
        (label as NSString).draw(at: NSPoint(x: 224, y: 166), withAttributes: style)
        ("Bluetooth" as NSString).draw(at: NSPoint(x: 60, y: 250), withAttributes: style)
        for (i, line) in ["これは長めの文章の1行目です。", "短い行", "ここで文章が終わります。"].enumerated() {
            (line as NSString).draw(at: NSPoint(x: 300, y: 250 + CGFloat(i) * 20), withAttributes: style)
        }
        return rep.cgImage!
    }

    @Test(arguments: [(0.12, 0.2), (0.95, 0.85)])
    func framesAndNamesAButton(background: Double, button: Double) async throws {
        let image = screen(background: background, button: button)
        // 文字の上と、文字のない端のどちらを押しても同じ枠になる
        for x in [250.0, 210] {
            let found = await ButtonFinder.find(in: image, size: size, click: CGPoint(x: x, y: 176), readsName: true)
            let frame = try #require(found.frame)
            #expect(abs(frame.minX - 200) <= 2 && abs(frame.maxX - 320) <= 2)
            #expect(abs(frame.minY - 160) <= 2 && abs(frame.maxY - 192) <= 2)
            #expect(found.name == "変更を保存")
        }
    }

    @Test func framesPlainTextAndRoundButtons() async throws {
        let image = screen(background: 0.12, button: 0.2)
        let text = await ButtonFinder.find(in: image, size: size, click: CGPoint(x: 90, y: 259), readsName: true)
        #expect(text.name == "Bluetooth")
        #expect(try #require(text.frame).width < 100)

        let round = await ButtonFinder.find(in: image, size: size, click: CGPoint(x: 415, y: 175), readsName: true)
        #expect(abs(try #require(round.frame).width - 30) <= 2)
        #expect(round.name == nil)
    }

    /// 「O」の穴を押しても、文字ではなくボタン全体を囲む
    @Test func insideALetterStillFindsTheButton() async throws {
        let image = screen(background: 0.12, button: 0.2, label: "OOOO")
        for x in stride(from: 224.0, through: 268, by: 2) {
            let found = await ButtonFinder.find(in: image, size: size, click: CGPoint(x: x, y: 175), readsName: false)
            let frame = try #require(found.frame)
            #expect(abs(frame.width - 120) <= 2, "x=\(x) frame=\(frame)")
        }
    }

    @Test func backgroundIsNotAButton() async {
        let image = screen(background: 0.12, button: 0.2)
        let found = await ButtonFinder.find(in: image, size: size, click: CGPoint(x: 480, y: 60), readsName: true)
        #expect(found.frame == nil && found.name == nil)
    }

    /// 記録するのはボタンと短い項目だけ。文章・余白・カードは残さない
    @Test(arguments: [(250.0, 176.0, true), (415, 175, true), (90, 259, true), // ボタン・絵のボタン・項目
                      (330, 257, false), (315, 278, false), (480, 60, false), (170, 150, false)]) // 文章・短い行・余白・カード
    func keepsOnlyButtons(x: Double, y: Double, expected: Bool) async {
        let image = screen(background: 0.12, button: 0.2)
        let found = await ButtonFinder.find(in: image, size: size, click: CGPoint(x: x, y: y), readsName: true)
        #expect(found.isButton == expected, "\(found)")
    }

    /// 文章のどこを押しても、文字と文字の間の背景を、何行にもまたがる枠と間違えない
    @Test func gapsInTextAreNotFrames() throws {
        let pixels = try #require(ButtonFinder.Pixels(screen(background: 0.12, button: 0.2), size: size))
        for y in stride(from: 246.0, through: 312, by: 2) {
            for x in stride(from: 296.0, through: 500, by: 2) {
                let frame = ButtonFinder.shape(in: pixels, click: CGPoint(x: x, y: y))
                #expect((frame?.height ?? 0) <= 20 && (frame?.width ?? 0) <= 20, "x=\(x) y=\(y) frame=\(String(describing: frame))")
            }
        }
    }

    @Test func leavesTypedTextAlone() async {
        let image = screen(background: 0.12, button: 0.2)
        let found = await ButtonFinder.find(in: image, size: size, click: CGPoint(x: 250, y: 176), readsName: false)
        #expect(found.name == nil && found.frame != nil)
    }
}
