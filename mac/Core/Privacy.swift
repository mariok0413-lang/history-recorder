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

    /// 貼り付け（⌘V）の組み合わせか。それ以外のキーは呼び出し側で何も残さず捨てる。
    static func isPaste(command: Bool, control: Bool, characters: String?, keyCode: UInt16) -> Bool {
        guard command, !control else { return false }
        if let c = characters?.lowercased(), !c.isEmpty, c.allSatisfy(\.isASCII) { return c == "v" }
        return keyCode == 9 // かな入力などで文字が英字にならない時は、V のキーの位置で見る
    }
}
