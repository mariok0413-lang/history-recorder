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

    /// 打った文の1行目が、そのままウィンドウの題名になるアプリ。題名を残すと打った文字を残すことになるので、残さない。
    static func showsTypedTextInTitle(bundleID: String?) -> Bool {
        ["com.apple.Notes", "com.apple.Stickies"].contains(bundleID)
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

    /// メニューの中で押した項目の名前が、貼り付けか切り取りか。
    /// 名前は画面から読み取るので、右端の「⌘V」が「お6V」のように付いてくることがある。
    static func menuCommand(_ name: String) -> Shortcut? {
        let text = name.trimmingCharacters(in: .whitespaces).lowercased()
        func matches(_ words: [String]) -> Bool {
            words.contains { word in
                guard text.hasPrefix(word) else { return false }
                // 「ペーストボード」「貼り付け先」のような、別の言葉は含めない
                return text.dropFirst(word.count).first.map { $0.isWhitespace || $0 == "⌘" } ?? true
            }
        }
        if matches(["貼り付け", "貼付け", "ペースト", "paste"]) || text.hasPrefix("ペーストして") || text.hasPrefix("貼り付けて") {
            return .paste
        }
        return matches(["切り取り", "切り取る", "カット", "cut"]) ? .cut : nil
    }
}
