import CoreGraphics

/// 画面の端から出すパネルの、位置と出し入れの判定。座標は左下が原点。
enum EdgeSide: String, CaseIterable, Sendable {
    case right, left, off

    var label: String {
        switch self {
        case .right: "右端"
        case .left: "左端"
        case .off: "使わない"
        }
    }
}

/// アイコンやショートカットキーで開いた時に、パネルを出す場所。
enum PanelPosition: String, CaseIterable, Sendable {
    case edge, menuBar

    var label: String {
        switch self {
        case .edge: "画面の端"
        case .menuBar: "メニューバー"
        }
    }
}

/// パネルが出るまでに、マウスを端へ留めておく時間。
enum EdgeDelay: Int, CaseIterable, Sendable {
    case short = 300, normal = 500, long = 1000, longest = 2000

    var label: String {
        rawValue % 1000 == 0 ? "\(rawValue / 1000)秒" : "\(Double(rawValue) / 1000)秒"
    }
}

enum EdgeGeometry {
    static let minWidth: CGFloat = 480
    /// 上限は Windows 版と同じ
    static let maxWidth: CGFloat = 1200
    static let margin: CGFloat = 10
    /// メニューバーから出す時の高さ
    static let dropHeight: CGFloat = 720
    /// 画面の角は、ホットコーナーやメニューバーのために空けておく
    static let corner: CGFloat = 60

    /// マウスが端に触れている画面の番号。隣に別の画面が続いている端では出さない。
    static func touchedScreen(mouse: CGPoint, screens: [CGRect], side: EdgeSide) -> Int? {
        guard side != .off else { return nil }
        return screens.firstIndex { s in
            guard mouse.y >= s.minY + corner, mouse.y <= s.maxY - corner else { return false }
            let edge = side == .right ? s.maxX : s.minX
            guard abs(mouse.x - edge) <= 1.5, mouse.x >= s.minX, mouse.x <= s.maxX else { return false }
            let beyond = CGPoint(x: edge + (side == .right ? 5 : -5), y: mouse.y)
            return !screens.contains { $0.contains(beyond) }
        }
    }

    /// 中身に必要な幅を、画面からはみ出さない範囲に収める。
    static func fittedWidth(content: CGFloat, visible: CGRect) -> CGFloat {
        max(minWidth, min(content.rounded(.up), maxWidth, (visible.width * 0.92).rounded(.down)))
    }

    /// 縁をつかんで動かした時の幅。grab は、つかんだ時のマウスと縁のずれ
    static func draggedWidth(mouse: CGFloat, grab: CGFloat, screen: CGRect, visible: CGRect, side: EdgeSide) -> CGFloat {
        let edge = mouse - grab
        return fittedWidth(content: (side == .left ? edge - screen.minX : screen.maxX - edge) - margin, visible: visible)
    }

    static func panelFrame(visible: CGRect, screen: CGRect, side: EdgeSide, width: CGFloat = minWidth) -> CGRect {
        let w = min(width + margin * 2, screen.width)
        return CGRect(x: side == .left ? screen.minX : screen.maxX - w, y: visible.minY, width: w, height: visible.height)
    }

    /// アイコンの真下に置いた時の、右の縁の場所。画面からはみ出す時は、収まる所まで寄せる。
    static func dropRight(icon: CGFloat?, width: CGFloat, visible: CGRect) -> CGFloat {
        let half = width / 2 + margin
        return min(max((icon ?? visible.maxX) + half, visible.minX + half * 2), visible.maxX)
    }

    /// メニューバーから出す時に使える範囲。アイコンの下に、右の縁を決めて置く。
    /// 画面の端に出す時と同じ計算を使えるよう、画面をその範囲に切り詰めた形で返す。
    static func dropArea(right: CGFloat, visible: CGRect, screen: CGRect) -> (visible: CGRect, screen: CGRect) {
        let height = min(visible.height, dropHeight)
        return (CGRect(x: visible.minX, y: visible.maxY - height, width: right - visible.minX, height: height),
                CGRect(x: visible.minX, y: screen.minY, width: right - visible.minX, height: screen.height))
    }

    /// 少しはみ出したくらいでは引っ込めない。
    static func keepsOpen(mouse: CGPoint, panel: CGRect) -> Bool {
        panel.insetBy(dx: -24, dy: -24).contains(mouse)
    }
}
