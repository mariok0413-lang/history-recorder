import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// クリックした場所のまわりを切り抜き、赤い四角を描いて保存する。
enum ClickCapture {
    static let cropSize = CGSize(width: 560, height: 360)
    static let fallbackBox: CGFloat = 76

    struct Shot: @unchecked Sendable { // CGImage は変更できないので、別の処理へ渡しても安全
        let image: CGImage
        let crop: CGRect
    }

    /// 押した瞬間に近い画面を残すため、部品を調べ終わるのを待たずに撮る。この時点では保存しない。
    static func shoot(click: CGPoint) async -> Shot? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.frame.contains(click) }) else { return nil }
            // 自分自身とパスワード管理アプリのウィンドウは、近くにあっても写さない
            let hidden = content.applications.filter {
                $0.processID == ProcessInfo.processInfo.processIdentifier
                    || Privacy.isPasswordManager(names: [$0.applicationName], bundleID: $0.bundleIdentifier)
            }
            let filter = SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: [])
            let crop = cropRect(click: click, screen: display.frame)
            let scale = CGFloat(filter.pointPixelScale)

            let config = SCStreamConfiguration()
            config.sourceRect = crop.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            config.width = Int(crop.width * scale)
            config.height = Int(crop.height * scale)
            config.showsCursor = false
            return Shot(image: try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config), crop: crop)
        } catch {
            return nil
        }
    }

    @concurrent
    static func save(_ shot: Shot, click: CGPoint, bounds: CGRect?, time: Date, to dir: URL) async -> String? {
        let box = targetBox(click: click, bounds: bounds, crop: shot.crop)
        guard let image = drawTarget(on: shot.image, crop: shot.crop, box: box) else { return nil }
        let name = "click-\(Timestamp.format(time, "yyyyMMdd-HHmmss-SSS")).png"
        let url = dir.appending(path: name)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? name : nil
    }

    static func cropRect(click: CGPoint, screen: CGRect) -> CGRect {
        let w = min(cropSize.width, screen.width), h = min(cropSize.height, screen.height)
        let x = max(screen.minX, min(click.x - w / 2, screen.maxX - w))
        let y = max(screen.minY, min(click.y - h / 2, screen.maxY - h))
        return CGRect(x: x.rounded(), y: y.rounded(), width: w, height: h)
    }

    static func targetBox(click: CGPoint, bounds: CGRect?, crop: CGRect) -> CGRect {
        // 切り抜きを覆うほど大きい枠（画面全体など）は、押した場所の目印にならないので使わない
        if let b = bounds, !(b.width > crop.width * 0.98 && b.height > crop.height * 0.98), b.intersects(crop) { return b }
        return CGRect(x: click.x - fallbackBox / 2, y: click.y - fallbackBox / 2, width: fallbackBox, height: fallbackBox)
    }

    private static func drawTarget(on image: CGImage, crop: CGRect, box: CGRect) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        // 以降は「切り抜きの左上が原点・ポイント単位」で描く
        let scale = CGFloat(image.width) / crop.width
        ctx.translateBy(x: 0, y: CGFloat(image.height))
        ctx.scaleBy(x: scale, y: -scale)
        let r = box.offsetBy(dx: -crop.minX, dy: -crop.minY)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 69 / 255, blue: 58 / 255, alpha: 1))
        ctx.stroke(r, width: 3)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.stroke(r.insetBy(dx: -2, dy: -2), width: 1)
        return ctx.makeImage()
    }
}
