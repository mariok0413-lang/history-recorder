import CryptoKit
import Foundation
import Security

/// 「0.1.0」のような版の番号。数字と点だけの物しか読まない。
struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    let description: String
    private let parts: [Int]

    init?(_ text: String) {
        guard text.wholeMatch(of: /[0-9]{1,6}(\.[0-9]{1,6}){1,3}/) != nil else { return nil }
        let numbers = text.split(separator: ".").compactMap { Int($0) }
        description = text
        parts = numbers + Array(repeating: 0, count: 4 - numbers.count)
    }

    /// 1.0 より前は、試しの版どうしで更新できるようにする
    var isBeta: Bool { parts[0] == 0 }

    static func == (a: Self, b: Self) -> Bool { a.parts == b.parts }
    static func < (a: Self, b: Self) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}

/// 入れられる新しい版。確かめるための値（SHA-256）がない物は、ここまで来ない。
struct AppUpdate: Equatable, Sendable {
    let version: AppVersion
    let url: URL
    let sha256: String

    static let feed = URL(string: "https://api.github.com/repos/mariok0413-lang/history-recorder/releases?per_page=100")!
    static let source = "https://github.com/mariok0413-lang/history-recorder/releases/download/"

    /// 更新専用のファイルが先。中身は配布用と同じで、名前だけ分けて件数を区別する。付いていないリリースでは、配布用を使う
    static let files = ["HistoryRecorder-Update.dmg", "HistoryRecorder.dmg"]

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let digest: String?
            let browser_download_url: String
        }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    /// GitHub のリリース一覧から、今より新しい Mac 版を選ぶ。Windows 版（v0.3.1 など）も同じ一覧に並んでいる。
    static func newest(in list: Data, after current: AppVersion, source: String = source) throws -> AppUpdate? {
        try JSONDecoder().decode([Release].self, from: list).compactMap { release -> AppUpdate? in
            guard !release.draft, !release.prerelease || current.isBeta,
                  release.tag_name.hasPrefix("mac-v"),
                  let version = AppVersion(String(release.tag_name.dropFirst(5))), version > current,
                  let asset = files.lazy.compactMap({ file in release.assets.first { $0.name == file } }).first,
                  asset.browser_download_url == "\(source)\(release.tag_name)/\(asset.name)",
                  let url = URL(string: asset.browser_download_url),
                  let digest = asset.digest?.lowercased(), digest.wholeMatch(of: /sha256:[0-9a-f]{64}/) != nil
            else { return nil }
            return AppUpdate(version: version, url: url, sha256: String(digest.dropFirst(7)))
        }.max { $0.version < $1.version }
    }
}

enum UpdateError: Error {
    case notWritable, damaged, wrongApp, failed(String)
}

/// 落とした DMG を確かめて、アプリを入れ替える。どこで失敗しても、今のアプリには手を付けないまま終わる。
enum UpdateInstaller {
    static let appName = "History Recorder.app"

    /// DMG から直接開いている時などは、入れ替えられない
    static func canReplace(_ app: URL) -> Bool {
        FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
    }

    static func install(dmg: URL, update: AppUpdate, over app: URL) throws {
        let fm = FileManager.default
        guard canReplace(app) else { throw UpdateError.notWritable }
        let hash = SHA256.hash(data: try Data(contentsOf: dmg, options: .mappedIfSafe))
        guard hash.map({ String(format: "%02x", $0) }).joined() == update.sha256 else { throw UpdateError.damaged }

        // 入れ替えが一瞬で済むように、今のアプリと同じディスクの上で用意する
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? fm.removeItem(at: work) }
        let volume = work.appending(path: "dmg", directoryHint: .isDirectory)
        try fm.createDirectory(at: volume, withIntermediateDirectories: false)
        let disk = try attach(dmg, at: volume)
        let fresh = work.appending(path: appName, directoryHint: .isDirectory)
        do {
            defer { _ = try? retry { try run("/usr/bin/hdiutil", "detach", "-quiet", "-force", disk) } }
            try fm.copyItem(at: volume.appending(path: appName), to: fresh)
        }
        try check(fresh, version: update.version, sameAs: app)
        _ = try fm.replaceItemAt(app, withItemAt: fresh, options: .usingNewMetadataOnly)
    }

    /// 同じアプリの、一覧に書いてあった通りの版で、署名が壊れていないこと
    private static func check(_ fresh: URL, version: AppVersion, sameAs app: URL) throws {
        let new = try info(fresh)
        guard let id = new["CFBundleIdentifier"] as? String, id == (try info(app))["CFBundleIdentifier"] as? String,
              let text = new["CFBundleShortVersionString"] as? String, AppVersion(text) == version
        else { throw UpdateError.wrongApp }
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(fresh as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
        else { throw UpdateError.damaged }
    }

    private static func info(_ app: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: app.appending(path: "Contents/Info.plist"))
        return try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] ?? [:]
    }

    /// DMG をつなぎ、外す時に使うディスクの名前を返す。場所で外すと、中身だけが閉じてディスクが残ることがあるため。
    private static func attach(_ dmg: URL, at volume: URL) throws -> String {
        let output = try retry {
            try run("/usr/bin/hdiutil", "attach", "-plist", "-nobrowse", "-noautoopen", "-readonly", "-mountpoint", volume.path, dmg.path)
        }
        let info = try PropertyListSerialization.propertyList(from: output, format: nil) as? [String: Any]
        let entries = info?["system-entities"] as? [[String: Any]] ?? []
        let whole = entries.first { ($0["content-hint"] as? String)?.contains("partition_scheme") == true }
        return whole?["dev-entry"] as? String ?? volume.path
    }

    /// Mac が忙しいと断られることがあるので、待つ時間を延ばしながら6回まで試す（待つのは合わせて約10秒）
    private static func retry<T>(_ work: () throws -> T) throws -> T {
        for wait in [0.5, 1, 2, 3, 4] {
            if let result = try? work() { return result }
            Thread.sleep(forTimeInterval: wait)
        }
        return try work()
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: String...) throws -> Data {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.failed("\(tool) \(process.terminationStatus)") }
        return output
    }

    /// このアプリが終わるのを待ってから、入れ替えた方を開く。2つ同時に動くと、古い方へ譲ってしまうため。
    static func reopenAfterExit(_ app: URL) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [
            "-c", #"i=0; while kill -0 "$1" 2>/dev/null && [ $i -lt 150 ]; do sleep 0.1; i=$((i+1)); done; exec /usr/bin/open "$2""#,
            "sh", String(ProcessInfo.processInfo.processIdentifier), app.path,
        ]
        try process.run()
    }
}
