import AppKit

/// 貼り付け（⌘V）が押されたことだけを知らせる。「入力監視」の許可がある時だけ動く。
/// 見るだけの監視なので、キー入力を変えたり止めたりはできない。
@MainActor
final class PasteWatcher {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let onPaste: () -> Void

    init(onPaste: @escaping () -> Void) { self.onPaste = onPaste }

    func start() {
        guard tap == nil, CGPreflightListenEventAccess() else { return }
        let callback: CGEventTapCallBack = { _, type, event, info in
            if let info {
                let watcher = Unmanaged<PasteWatcher>.fromOpaque(info).takeUnretainedValue()
                let command = event.flags.contains(.maskCommand)
                // ⌘ が押されていないキーは、何のキーかも調べずに捨てる
                let isPaste = type == .keyDown && command && {
                    let key = NSEvent(cgEvent: event)
                    return Privacy.isPaste(command: true, control: event.flags.contains(.maskControl),
                                           characters: key?.charactersIgnoringModifiers, keyCode: key?.keyCode ?? 0)
                }()
                let wasDisabled = type == .tapDisabledByTimeout || type == .tapDisabledByUserInput
                MainActor.assumeIsolated {
                    if wasDisabled, let tap = watcher.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                    if isPaste { watcher.onPaste() }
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
