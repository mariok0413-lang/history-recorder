import AppKit
import Carbon.HIToolbox

/// どのアプリを使っていても効くショートカットキー。
/// 登録した組み合わせだけが OS から届く仕組みなので、ほかのキー入力は見ない。
enum HotKeyChoice: String, CaseIterable, Sendable {
    // 片手で押しやすい物も選べるように。並びは Windows 版（Ctrl+Alt+H / F / D / Q）と同じ
    case controlOptionH, controlOptionF, controlOptionD, controlOptionQ, off

    var label: String {
        switch self {
        case .controlOptionH: "⌃⌥H"
        case .controlOptionF: "⌃⌥F"
        case .controlOptionD: "⌃⌥D"
        case .controlOptionQ: "⌃⌥Q"
        case .off: "使わない"
        }
    }

    fileprivate var combination: (key: Int, modifiers: Int)? {
        switch self {
        case .controlOptionH: (kVK_ANSI_H, controlKey | optionKey)
        case .controlOptionF: (kVK_ANSI_F, controlKey | optionKey)
        case .controlOptionD: (kVK_ANSI_D, controlKey | optionKey)
        case .controlOptionQ: (kVK_ANSI_Q, controlKey | optionKey)
        case .off: nil
        }
    }
}

@MainActor
final class HotKey {
    static let shared = HotKey()
    private var action: (() -> Void)?
    private var registered: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// 登録できなければ false（ほかのアプリが同じ組み合わせを使っている時など）
    func register(_ choice: HotKeyChoice, action: @escaping () -> Void) -> Bool {
        if let registered { UnregisterEventHotKey(registered) }
        registered = nil
        self.action = action
        guard let combination = choice.combination else { return true }

        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                MainActor.assumeIsolated { HotKey.shared.action?() }
                return noErr
            }, 1, &type, nil, &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x4852_4543), id: 1) // "HREC"
        return RegisterEventHotKey(UInt32(combination.key), UInt32(combination.modifiers), id,
                                   GetApplicationEventTarget(), 0, &registered) == noErr
    }
}
