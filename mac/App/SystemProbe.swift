import AppKit
import ApplicationServices

/// 記録の相手になるアプリ。
struct AppInfo: Equatable, Sendable {
    let pid: pid_t
    let name: String
    let isExcluded: Bool
    let isRegular: Bool

    init(_ app: NSRunningApplication) {
        pid = app.processIdentifier
        name = app.localizedName ?? app.bundleIdentifier ?? ""
        isRegular = app.activationPolicy == .regular
        // 自分自身は、名前ではなくプロセス ID で見分ける
        isExcluded = pid == ProcessInfo.processInfo.processIdentifier
            || Privacy.isPasswordManager(
                names: [app.localizedName, app.executableURL?.lastPathComponent],
                bundleID: app.bundleIdentifier)
    }
}

struct ElementInfo: Sendable {
    var name: String?
    var bounds: CGRect?
    var pid: pid_t?
}

/// アクセシビリティ機能で、ウィンドウ名とクリックした部品を調べる。
enum SystemProbe {
    static func windowTitle(pid: pid_t) -> String {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        guard let window = element(app, kAXFocusedWindowAttribute) else { return "" }
        return string(window, kAXTitleAttribute) ?? ""
    }

    /// point は左上が原点の画面座標。
    static func element(at point: CGPoint) -> ElementInfo? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.8)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return nil }

        var info = ElementInfo()
        var pid: pid_t = 0
        if AXUIElementGetPid(hit, &pid) == .success { info.pid = pid }
        info.bounds = bounds(hit)
        info.name = name(hit)

        // ボタンの中の絵や文字に当たった時は、外側のボタンの名前を使う
        var current = hit
        for _ in 0..<3 where info.name == nil {
            guard let parent = element(current, kAXParentAttribute) else { break }
            if let role = string(parent, kAXRoleAttribute), controls.contains(role), let found = name(parent) {
                info.name = found
                info.bounds = bounds(parent) ?? info.bounds
            }
            current = parent
        }
        return info
    }

    private static let controls: Set<String> = [
        kAXButtonRole, kAXMenuItemRole, kAXMenuBarItemRole, kAXRadioButtonRole, kAXCheckBoxRole,
        kAXPopUpButtonRole, kAXMenuButtonRole, kAXDisclosureTriangleRole, kAXCellRole, "AXLink", "AXDockItem",
    ]
    /// 広い入れ物。名前があっても「押した部品」ではないので使わない。
    private static let containers: Set<String> = [
        kAXApplicationRole, kAXWindowRole, kAXSheetRole, kAXGroupRole, kAXScrollAreaRole, kAXSplitGroupRole,
        kAXListRole, kAXOutlineRole, kAXTableRole, kAXBrowserRole, kAXLayoutAreaRole, kAXUnknownRole, "AXWebArea",
    ]

    private static func name(_ el: AXUIElement) -> String? {
        let role = string(el, kAXRoleAttribute) ?? kAXUnknownRole
        if containers.contains(role) { return nil }
        for attribute in [kAXTitleAttribute, kAXDescriptionAttribute] {
            if let text = clean(string(el, attribute)) { return text }
        }
        if let label = element(el, kAXTitleUIElementAttribute),
           let text = clean(string(label, kAXValueAttribute) ?? string(label, kAXTitleAttribute)) { return text }
        // 値を読むのは、画面に表示されているだけの文字に限る。入力欄の中身（打った文字）は絶対に読まない。
        if role == kAXStaticTextRole { return clean(string(el, kAXValueAttribute)) }
        if controls.contains(role) {
            for child in children(el).prefix(6) where string(child, kAXRoleAttribute) == kAXStaticTextRole {
                if let text = clean(string(child, kAXValueAttribute)) { return text }
            }
        }
        return clean(string(el, kAXHelpAttribute))
    }

    private static func clean(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text.truncated(to: 200, suffix: "…")
    }

    private static func copy(_ el: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, attribute as CFString, &value) == .success ? value : nil
    }

    private static func string(_ el: AXUIElement, _ attribute: String) -> String? {
        copy(el, attribute) as? String
    }

    private static func element(_ el: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = copy(el, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func children(_ el: AXUIElement) -> [AXUIElement] {
        copy(el, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func bounds(_ el: AXUIElement) -> CGRect? {
        guard let p = copy(el, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = copy(el, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }
}
