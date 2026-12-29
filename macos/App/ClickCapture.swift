import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// クリックした場所のまわりを切り抜き、赤い四角を描いて保存する。
enum ClickCapture {
    static let cropSize = CGSize(width: 560, height: 360)
    /// 部品の枠が分からない時の四角。隣のボタンまで囲まない大きさにする（Windows 版は 76）。
    static let fallbackBox: CGFloat = 36

    struct Shot: @unchecked Sendable { // CGImage は変更できないので、別の処理へ渡しても安全
        let image: CGImage
        let crop: CGRect
    }

    /// 押した瞬間に近い画面を残すため、部品を調べ終わるのを待たずに撮る。この時点では保存しない。
    static func shoot(click: CGPoint, hiding excluded: Set<String> = []) async -> Shot? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.frame.contains(click) }) else { return nil }
            // 自分自身とパスワード管理アプリ、「記録しないアプリ」のウィンドウは、近くにあっても写さない
            let hidden = content.applications.filter {
                $0.processID == ProcessInfo.processInfo.processIdentifier
                    || Privacy.isPasswordManager(names: [$0.applicationName], bundleID: $0.bundleIdentifier)
                    || !excluded.isEmpty && (excluded.contains($0.applicationName)
                        || NSRunningApplication(processIdentifier: $0.processID)?.localizedName.map(excluded.contains) == true)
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
        guard let image = drawTarget(on: shot.image, crop: shot.crop, box: box, click: click) else { return nil }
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

    /// 押した部品を明るく残して赤い枠で囲み、押した点そのものに丸い印を付ける。
    static func drawTarget(on image: CGImage, crop: CGRect, box: CGRect, click: CGPoint) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        // 以降は「切り抜きの左上が原点・ポイント単位」で描く
        let scale = CGFloat(image.width) / crop.width
        ctx.translateBy(x: 0, y: CGFloat(image.height))
        ctx.scaleBy(x: scale, y: -scale)

        let all = CGRect(origin: .zero, size: crop.size)
        let point = CGPoint(x: click.x - crop.minX, y: click.y - crop.minY)
        // 枠の線が部品に重ならないよう少し外側に描き、画像の外へはみ出す分は端に寄せる
        let frame = box.offsetBy(dx: -crop.minX, dy: -crop.minY).insetBy(dx: -4, dy: -4)
            .intersection(all.insetBy(dx: 2, dy: 2))
        let radius = min(7, frame.width / 2, frame.height / 2)
        let outline = CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let red = CGColor(srgbRed: 1, green: 59 / 255, blue: 48 / 255, alpha: 1)
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

        // 枠の外を暗くして、押した所へ目が行くようにする
        ctx.addRect(all)
        ctx.addPath(outline)
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.42))
        ctx.fillPath(using: .evenOdd)

        // 背景が赤でも白でも見えるように、白い縁の上に赤を重ねる
        func stroke(_ path: CGPath, width: CGFloat) {
            for (color, extra) in [(white, 2.0), (red, 0.0)] {
                ctx.addPath(path)
                ctx.setStrokeColor(color)
                ctx.setLineWidth(width + extra)
                ctx.strokePath()
            }
        }
        func circle(_ r: CGFloat) -> CGPath {
            CGPath(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2), transform: nil)
        }
        stroke(outline, width: 2.5)
        // 小さいボタンは枠だけで場所が分かるので、絵柄を隠さないよう点だけにする
        let isSmall = max(frame.width, frame.height) < 60
        if !isSmall { stroke(circle(11), width: 2) }
        ctx.addPath(circle(isSmall ? 3.4 : 4.5))
        ctx.setFillColor(white)
        ctx.fillPath()
        ctx.addPath(circle(isSmall ? 2.3 : 3.2))
        ctx.setFillColor(red)
        ctx.fillPath()
        return ctx.makeImage()
    }
}
