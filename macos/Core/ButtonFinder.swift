import CoreGraphics
import Foundation
import Vision

/// 切り抜いた画像だけを手がかりに、押したボタンの枠と名前を読み取る。
/// ほかのアプリの中身に触れる許可は使わない。処理はすべてこの Mac の中で行う。
enum ButtonFinder {
    struct Result: Sendable {
        var frame: CGRect?
        var name: String?
        /// ボタンや項目を押したと言えるか。余白・文章・大きな絵なら false
        var isButton = false
    }

    /// click と結果の枠は、画像の左上を原点にしたポイント単位。
    static func find(in image: CGImage, size: CGSize, click: CGPoint, readsName: Bool) async -> Result {
        let button = Pixels(image, size: size).flatMap { shape(in: $0, click: click) }
        let sized = button.map { $0.width <= 340 && $0.height <= 64 } ?? false
        guard readsName else { return Result(frame: button, isButton: sized) }

        // 文字を読むのは、押した場所のすぐ近くだけ
        let around = CGRect(x: click.x - 190, y: click.y - 60, width: 380, height: 120)
            .intersection(CGRect(origin: .zero, size: size)).integral
        let lines = await text(in: image, scale: CGFloat(image.width) / size.width, area: around)
        if let button {
            let inside = lines.filter { button.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
            let name = clean(inside.prefix(3).map(\.text).joined(separator: " "))
            // 吹き出しやカードのように、文章や何行もの文字を囲む枠はボタンとみなさない
            let rows = inside.map(\.box.midY)
            let isOneRow = (rows.max() ?? 0) - (rows.min() ?? 0) < 12
            return Result(frame: button, name: name, isButton: sized && isOneRow && (name?.count ?? 0) <= 40)
        }
        // 枠の見えない項目（メニューやリンクなど）は、押した文字そのものを囲む
        if let line = lines.first(where: { $0.box.insetBy(dx: -6, dy: -5).contains(click) }) {
            return Result(frame: line.box.insetBy(dx: -5, dy: -3), name: clean(line.text),
                          isButton: isLabel(line, among: lines))
        }
        return Result()
    }

    /// 枠のない文字が、メニューや一覧の項目らしいか。文章は長いか、上下の行と詰まっている。
    private static func isLabel(_ line: Line, among lines: [Line]) -> Bool {
        guard line.text.count <= 16, line.box.height <= 28 else { return false }
        return !lines.contains { other in
            let gap = abs(other.box.midY - line.box.midY)
            let overlaps = other.box.minX < line.box.maxX && other.box.maxX > line.box.minX
            return overlaps && gap > 4 && gap < line.box.height * 1.6
        }
    }

    private static func clean(_ text: String) -> String? {
        guard let text = ButtonName.tidy(text) else { return nil }
        // 「<」や「＋」などの絵を1文字と読み違えやすいので、数字のほかは1文字だけの名前を使わない
        guard text.count > 1 || text.allSatisfy(\.isNumber) else { return nil }
        return text.truncated(to: 100, suffix: "…")
    }

    /// 初回だけ文字を読む準備に時間がかかるので、記録を始める時に済ませておく。
    static func warmUp() async {
        guard let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = context.makeImage() else { return }
        _ = await text(in: image, scale: 1, area: CGRect(x: 0, y: 0, width: 64, height: 64))
    }

    // MARK: - 文字

    private struct Line {
        let text: String
        let box: CGRect
    }

    private static func text(in image: CGImage, scale: CGFloat, area: CGRect) async -> [Line] {
        let pixels = CGRect(x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale)
        guard let part = image.cropping(to: pixels) else { return [] }
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [Locale.Language(identifier: "ja-JP"), Locale.Language(identifier: "en-US")]
        guard let found = try? await request.perform(on: part) else { return [] }
        return found.compactMap { item in
            guard let best = item.topCandidates(1).first, best.confidence >= 0.3 else { return nil }
            let box = item.boundingBox.toImageCoordinates(area.size, origin: .upperLeft)
            return Line(text: best.string, box: box.offsetBy(dx: area.minX, dy: area.minY))
        }
    }

    // MARK: - 形

    /// 押した場所の地の色がつながっている範囲を広げていき、ボタンらしい大きさで止まればその枠を返す。
    static func shape(in p: Pixels, click: CGPoint) -> CGRect? {
        let cx = min(max(Int(click.x), 0), p.width - 1), cy = min(max(Int(click.y), 0), p.height - 1)

        // 文字や絵の上を押していても地の色から始められるよう、近くに多い色を3つまで候補にする
        // 色ごとの数と、その色の場所の見本
        var counts: [Int: (value: Int, sample: Int)] = [:]
        let reach = 9
        let xs = max(0, cx - reach)...min(p.width - 1, cx + reach)
        let ys = max(0, cy - reach)...min(p.height - 1, cy + reach)
        for y in ys { for x in xs { counts[p.color(x, y), default: (0, y * p.width + x)].value += 1 } }
        let common = counts.sorted { ($0.value.value, $0.key) > ($1.value.value, $1.key) }.prefix(3)
            .enumerated().filter { $0.offset == 0 || $0.element.value.value * 10 >= xs.count * ys.count }
            .map(\.element.value.sample)
        // 0 はまだ見ていない所。1から順に、何回目に広げた時に見たかを書く
        var seen = [Int](repeating: 0, count: p.width * p.height)
        var turn = 0
        var background: Set<Int> = [] // 背景だと分かって、途中でやめた回
        // 近い所から順に試す。「O」の穴のような小さすぎる所は枠にならず、次の場所へ進む。
        // 大きさでは選ばない（ボタンの後ろにあるカードなどを囲んでしまうため）
        var starts: [(x: Int, y: Int, distance: Int)] = []
        for y in ys {
            for x in xs {
                // 文字のふちのにじんだ色から始めると隣まで広がるので、多い色とほぼ同じ所だけから始める
                guard common.contains(where: { p.difference($0, y * p.width + x) <= 1 }) else { continue }
                let dx = x - cx, dy = y - cy
                starts.append((x: x, y: y, distance: dx * dx + dy * dy))
            }
        }
        var small: CGRect?
        starts.sort { $0.distance < $1.distance }
        for start in starts where seen[start.y * p.width + start.x] == 0 {
            turn += 1
            guard let frame = spread(in: p, from: (x: start.x, y: start.y), click: click,
                                     turn: turn, seen: &seen, background: &background) else { continue }
            if let letter = small {
                // 小さい形をすっぽり囲むボタンがあれば、小さい形は文字だったとみなす
                if frame.height <= 50, frame.contains(letter) { return frame }
            } else if max(frame.width, frame.height) < 18 {
                small = frame
            } else {
                return frame
            }
        }
        return small
    }

    private static func spread(in p: Pixels, from seed: (x: Int, y: Int), click: CGPoint,
                               turn: Int, seen: inout [Int], background: inout Set<Int>) -> CGRect? {
        let origin = seed.y * p.width + seed.x

        var stack = [origin]
        seen[origin] = turn
        var minX = seed.x, maxX = seed.x, minY = seed.y, maxY = seed.y, area = 0
        while let i = stack.popLast() {
            let x = i % p.width, y = i / p.width
            // 画像の端まで続くなら、ボタンではなく背景
            if x == 0 || y == 0 || x == p.width - 1 || y == p.height - 1 { background.insert(turn); return nil }
            area += 1
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            if maxX - minX > 420 || maxY - minY > 130 { background.insert(turn); return nil }
            for n in [i - 1, i + 1, i - p.width, i + p.width] where seen[n] != turn {
                let far = p.difference(n, origin)
                // 半透明やグラデーションのボタンのため、なだらかな変化は少しだけ許す
                if far <= 6 || (far <= 16 && p.difference(n, i) <= 1) {
                    // 途中でやめた背景とつながっているなら、ここも背景の続き。
                    // 見ないと、やめた跡との間に残ったすき間を枠と間違える
                    if background.contains(seen[n]) { background.insert(turn); return nil }
                    guard seen[n] == 0 else { continue }
                    seen[n] = turn
                    stack.append(n)
                }
            }
        }
        let frame = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        // すき間だらけの形は、部品ではなく部品と部品の間の背景
        guard frame.width >= 12, frame.height >= 10, Double(area) >= 0.45 * frame.width * frame.height,
              frame.insetBy(dx: -2, dy: -2).contains(click) else { return nil }
        return frame
    }

    /// 1ポイント1画素に縮めた画像
    struct Pixels {
        let width: Int
        let height: Int
        private var data: [UInt8]

        init?(_ image: CGImage, size: CGSize) {
            width = Int(size.width)
            height = Int(size.height)
            data = [UInt8](repeating: 0, count: width * height * 4)
            guard width > 2, height > 2, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            let w = width, h = height
            let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
                guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.interpolationQuality = .medium // 細かく補うと、ふちに元の絵にない色が出る
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            if !drawn { return nil }
        }

        func color(_ x: Int, _ y: Int) -> Int {
            let i = (y * width + x) * 4
            return Int(data[i]) << 16 | Int(data[i + 1]) << 8 | Int(data[i + 2])
        }

        func difference(_ a: Int, _ b: Int) -> Int {
            var most = 0
            for c in 0..<3 { most = max(most, abs(Int(data[a * 4 + c]) - Int(data[b * 4 + c]))) }
            return most
        }
    }
}

/// 読み取った名前の前後から、横にある絵（矢印・閉じる印・点など）を文字と読み違えた物を外す。
enum ButtonName {
    static func tidy(_ text: String) -> String? {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines)[...]
        while let first = name.first, isPicture(first, next: name.dropFirst().first, brackets: "」』）】〉》)]}", loose: "・•、。") {
            name = name.dropFirst().drop(while: \.isWhitespace)
        }
        while let last = name.last, isPicture(last, next: name.dropLast().last, brackets: "「『（【〈《([{", loose: "・•、") {
            name = name.dropLast()
            while name.last?.isWhitespace == true { name = name.dropLast() }
        }
        // 記号しか残らないなら、名前ではなく絵
        return name.contains { $0.isLetter || $0.isNumber } ? String(name) : nil
    }

    /// next は、名前の中側で隣り合う文字
    private static func isPicture(_ mark: Character, next: Character?, brackets: String, loose: String) -> Bool {
        // 相手のない括弧と、名前の端には来ない点
        if brackets.contains(mark) || loose.contains(mark) { return true }
        // 「+81」「×2」「C++」「10時〜」のように、くっついている時は名前の一部
        if "+=-<^~〜～−×".contains(mark) { return next?.isWhitespace ?? true || "×<".contains(mark) && next?.isNumber != true }
        if ">＞＜|｜".contains(mark) { return true }
        guard mark.unicodeScalars.count <= 2, let scalar = mark.unicodeScalars.first else { return false }
        // ℃ や ™ などの、文字の代わりに使う記号は残す
        if (0x2100...0x214F).contains(scalar.value) || (0x3200...0x33FF).contains(scalar.value) || scalar.value < 0x2000 { return false }
        // 矢印・図形・♥ や ♪ など
        return scalar.properties.generalCategory == .otherSymbol || (0x2190...0x21FF).contains(scalar.value)
            || (0x25A0...0x25FF).contains(scalar.value)
    }
}
