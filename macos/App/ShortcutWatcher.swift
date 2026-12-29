import AppKit

/// 貼り付け（⌘V）か切り取り（⌘X）が押されたことだけを知らせる。「入力監視」の許可がある時だけ動く。
/// 見るだけの監視なので、キー入力を変えたり止めたりはできない。
@MainActor
final class ShortcutWatcher {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let onShortcut: (Privacy.Shortcut) -> Void

    init(onShortcut: @escaping (Privacy.Shortcut) -> Void) { self.onShortcut = onShortcut }

    func start() {
        guard tap == nil, CGPreflightListenEventAccess() else { return }
        let callback: CGEventTapCallBack = { _, type, event, info in
            if let info {
                let watcher = Unmanaged<ShortcutWatcher>.fromOpaque(info).takeUnretainedValue()
                let command = event.flags.contains(.maskCommand)
                // ⌘ が押されていないキーは、何のキーかも調べずに捨てる
                var shortcut: Privacy.Shortcut?
                if type == .keyDown, command {
                    let key = NSEvent(cgEvent: event)
                    shortcut = Privacy.shortcut(control: event.flags.contains(.maskControl),
                                                characters: key?.charactersIgnoringModifiers, keyCode: key?.keyCode ?? 0)
                }
                let wasDisabled = type == .tapDisabledByTimeout || type == .tapDisabledByUserInput
                MainActor.assumeIsolated { [shortcut] in
                    if wasDisabled, let tap = watcher.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                    if let shortcut { watcher.onShortcut(shortcut) }
                }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue), callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        source = nil
        tap = nil
    }
}
