// DMG を開いた時の背景を描く。使い方：swift background.swift <書き出し先.png>
import AppKit

let size = NSSize(width: 640, height: 400)  // 見た目の大きさ（画像は2倍で書き出す）
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = size
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

func color(_ hex: Int) -> NSColor {
    NSColor(deviceRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func text(_ s: String, y: CGFloat, size fontSize: CGFloat, weight: NSFont.Weight, _ c: NSColor) {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize, weight: weight), .foregroundColor: c, .paragraphStyle: style]
    let h = (s as NSString).size(withAttributes: a).height
    (s as NSString).draw(in: NSRect(x: 0, y: size.height - y - h / 2, width: size.width, height: h), withAttributes: a)
}

NSGradient(starting: color(0xF8FBFF), ending: color(0xD9E9FB))!.draw(in: NSRect(origin: .zero, size: size), angle: -90)
text("History Recorder", y: 42, size: 26, weight: .bold, color(0x1D1D1F))

// アイコンの中心は make-dmg.sh の置き場所と同じ（上から155、左右170と470）。
// Finder のタブやパスのバーを出している人でも文が隠れないように、下の70ほどは空けておく
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 278, y: 245)); arrow.line(to: NSPoint(x: 360, y: 245))
arrow.move(to: NSPoint(x: 342, y: 263)); arrow.line(to: NSPoint(x: 360, y: 245)); arrow.line(to: NSPoint(x: 342, y: 227))
arrow.lineWidth = 7
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
color(0x0A84FF).setStroke()
arrow.stroke()

text("左のアイコンを、右のフォルダへドラッグしてください", y: 284, size: 15, weight: .medium, color(0x1D1D1F))
text("Drag the icon onto the folder to install", y: 308, size: 12, weight: .regular, color(0x5B6470))

try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
