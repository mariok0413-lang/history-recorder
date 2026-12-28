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
        if Self.accessibilityTrusted(prompt: false) { now.insert(.accessibility) }
        if CGPreflightScreenCaptureAccess() { now.insert(.screen) }
        if NSPasteboard.general.accessBehavior == .alwaysAllow { now.insert(.clipboard) }
        guard now != granted else { return false }
        granted = now
        return true
    }

    func request(_ item: Item) {
        switch item {
        case .accessibility:
            // 確認を出す指定で呼ばないと、設定の一覧にこのアプリが載らない
            _ = Self.accessibilityTrusted(prompt: true)
            // 確認が出ないこともあるので、設定画面も必ず開く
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

    /// macOS 27.3 から、許可は「すべてのアプリ」と「選んだアプリだけ」に分かれた。
    /// どのアプリの操作も記録するので「すべてのアプリ」を求める。
    /// 古い SDK でもビルドできるよう、定数は実行時に探す。
    private static let allApplicationsOptions: [String: String]? = {
        func constant(_ name: String) -> String? {
            guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
            return symbol.assumingMemoryBound(to: CFString?.self).pointee as String?
        }
        guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let all = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        return [key: all]
    }()

    private static func accessibilityTrusted(prompt: Bool) -> Bool {
        var options: [String: Any] = allApplicationsOptions ?? [:]
        options["AXTrustedCheckOptionPrompt"] = prompt
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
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
