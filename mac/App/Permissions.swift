import AppKit
import ApplicationServices
import Observation

/// 記録に必要な許可の状態。
@MainActor @Observable
final class Permissions {
    enum Item: CaseIterable, Identifiable {
        case accessibility, screen, clipboard
        var id: Self { self }
    }

    private(set) var granted: Set<Item> = []
    /// 画面収録は、許可しても起動し直すまで有効にならないことがある
    private(set) var askedForScreen = false

    var allGranted: Bool { granted.count == Item.allCases.count }

    init() { refresh() }

    /// 変化があれば true
    @discardableResult
    func refresh() -> Bool {
        var now: Set<Item> = []
        if AXIsProcessTrusted() { now.insert(.accessibility) }
        if CGPreflightScreenCaptureAccess() { now.insert(.screen) }
        if NSPasteboard.general.accessBehavior == .alwaysAllow { now.insert(.clipboard) }
        guard now != granted else { return false }
        granted = now
        return true
    }

    func request(_ item: Item) {
        switch item {
        case .accessibility:
            // 確認を出す指定（true）で呼ばないと、設定の一覧にこのアプリが載らない
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            open("Privacy_Accessibility")
        case .screen:
            askedForScreen = true
            if !CGRequestScreenCaptureAccess() { open("Privacy_ScreenCapture") }
        case .clipboard:
            // 一度読もうとすると確認が出て、設定の一覧にこのアプリが載る
            Task {
                await Self.touchClipboard()
                refresh()
                if !granted.contains(.clipboard) { open("Privacy_Pasteboard") }
            }
        }
    }

    @concurrent private static func touchClipboard() async {
        _ = NSPasteboard.general.string(forType: .string)
    }

    private func open(_ anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }

    func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
            guard error == nil else { return }
            // 案内のシートを開いたままだと通常の終了は止められ、2つ同時に動いてしまう。
            // 記録は1件ごとに書き終えているので、ここで終わって問題ない。
            exit(0)
        }
    }
}
