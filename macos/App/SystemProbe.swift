import AppKit

/// 記録の相手になるアプリ。
struct AppInfo: Equatable, Sendable {
    let pid: pid_t
    let name: String
    let isExcluded: Bool
    let isRegular: Bool
    /// 題名に、打った文が出るアプリか
    let hidesTitle: Bool

    init(_ app: NSRunningApplication) {
        pid = app.processIdentifier
        name = app.localizedName ?? app.bundleIdentifier ?? ""
        isRegular = app.activationPolicy == .regular
        hidesTitle = Privacy.showsTypedTextInTitle(bundleID: app.bundleIdentifier)
        // 自分自身は、名前ではなくプロセス ID で見分ける
        isExcluded = pid == ProcessInfo.processInfo.processIdentifier
            || Privacy.isPasswordManager(
                names: [app.localizedName, app.executableURL?.lastPathComponent],
                bundleID: app.bundleIdentifier)
    }
}

/// 画面に出ているウィンドウの一覧から、名前と持ち主を調べる。
/// 「画面収録」の許可だけで足り、ほかのアプリを操作できる「アクセシビリティ」の許可は使わない。
enum SystemProbe {
    /// 手前から順に並ぶ
    private static func windows() -> [[String: Any]] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        return CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
    }

    static func windowTitle(pid: pid_t) -> String {
        for window in windows() where window[kCGWindowOwnerPID as String] as? pid_t == pid
            && window[kCGWindowLayer as String] as? Int == 0 {
            if let title = window[kCGWindowName as String] as? String, !title.isEmpty { return title }
        }
        return ""
    }

    /// その画面で、全画面のアプリを使っているか。frame は左上が原点の画面座標、notch は画面の上の切り欠きの高さ。
    static func isFullScreen(_ frame: CGRect, notch: CGFloat) -> Bool {
        var covered = false
        for window in windows() {
            guard let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary), frame.intersects(bounds) else { continue }
            switch window[kCGWindowLayer as String] as? Int {
            case Int(CGWindowLevelForKey(.mainMenuWindow)):
                if bounds.width >= frame.width { return false } // メニューバーが見えている
            case 0:
                if bounds.width >= frame.width, bounds.height >= frame.height - notch - 1 { covered = true }
            default: break
            }
        }
        return covered
    }

    /// そのアプリのウィンドウのうち、その場所に見えている物の題名。Finder ならフォルダの名前になる。
    static func windowTitle(pid: pid_t, at point: CGPoint) -> String {
        for window in windows() where window[kCGWindowOwnerPID as String] as? pid_t == pid {
            guard let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary), bounds.contains(point),
                  let title = window[kCGWindowName as String] as? String, !title.isEmpty else { continue }
            return title
        }
        return ""
    }

    /// その場所にあるのが、開いているメニュー（右クリックや、メニューバーの一覧）か。
    static func isMenu(at point: CGPoint) -> Bool {
        for window in windows() {
            guard window[kCGWindowAlpha as String] as? Double ?? 1 > 0,
                  let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary), bounds.contains(point) else { continue }
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            if layer == Int(CGWindowLevelForKey(.popUpMenuWindow)) { return true }
            if layer == 0 { return false } // 手前から見て、普通のウィンドウに当たったら終わり
        }
        return false
    }

    /// その場所に見えているウィンドウの持ち主。point は左上が原点の画面座標。
    static func owner(at point: CGPoint) -> AppInfo? {
        for window in windows() {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  window[kCGWindowAlpha as String] as? Double ?? 1 > 0,
                  let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary), bounds.contains(point),
                  let running = NSRunningApplication(processIdentifier: pid) else { continue }
            let app = AppInfo(running)
            if app.isExcluded || app.isRegular { return app }
        }
        return nil
    }
}
