import Foundation

/// 記録してはいけない相手の判定。
enum Privacy {
    /// Windows 版と同じ顔ぶれ
    private static let passwordManagers = [
        "1password", "keepass", "bitwarden", "lastpass",
        "dashlane", "enpass", "roboform", "nordpass", "keeper",
    ]
    /// Mac に最初から入っているパスワード管理アプリ
    private static let applePasswordApps = ["com.apple.passwords", "com.apple.keychainaccess"]

    static func isPasswordManager(names: [String?], bundleID: String?) -> Bool {
        if let id = bundleID?.lowercased(), applePasswordApps.contains(where: id.hasPrefix) { return true }
        return names.compactMap { $0?.lowercased() }.contains { name in
            passwordManagers.contains { name.contains($0) }
        }
    }

    /// パスワード管理アプリが「これは秘密」「一時的」とコピーに付ける共通の印（nspasteboard.org）
    static func isConcealed(types: [String]) -> Bool {
        types.contains("org.nspasteboard.ConcealedType") || types.contains("org.nspasteboard.TransientType")
    }

    enum Shortcut { case paste, cut }

    /// ⌘ と一緒に押されたキーが、貼り付け（V）か切り取り（X）か。それ以外は nil で、呼び出し側は何も残さず捨てる。
    static func shortcut(control: Bool, characters: String?, keyCode: UInt16) -> Shortcut? {
        guard !control else { return nil }
        if let c = characters?.lowercased(), !c.isEmpty, c.allSatisfy(\.isASCII) {
            return c == "v" ? .paste : c == "x" ? .cut : nil
        }
        // かな入力などで文字が英字にならない時は、キーの位置で見る
        return keyCode == 9 ? .paste : keyCode == 7 ? .cut : nil
    }
}
