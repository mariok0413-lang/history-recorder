import CryptoKit
import Foundation
import Testing

private let digest = String(repeating: "a", count: 64)

private func release(_ tag: String, draft: Bool = false, beta: Bool = false, name: String = "HistoryRecorder.dmg",
                     digest: String? = "sha256:\(digest)", url: String? = nil) -> [String: Any] {
    ["tag_name": tag, "draft": draft, "prerelease": beta, "assets": [[
        "name": name, "digest": digest as Any? ?? NSNull(), "size": 1,
        "browser_download_url": url ?? "\(AppUpdate.source)\(tag)/\(name)",
    ] as [String: Any]]]
}

private func newest(_ releases: [[String: Any]], after current: String = "0.1.0") throws -> String? {
    try AppUpdate.newest(in: JSONSerialization.data(withJSONObject: releases), after: #require(AppVersion(current)))?.version.description
}

struct UpdateListTests {
    @Test func comparesNumbersNotText() throws {
        #expect(try #require(AppVersion("0.10.0")) > #require(AppVersion("0.9.9")))
        #expect(AppVersion("1.0") == AppVersion("1.0.0"))
        for text in ["", "1", "1.0-beta", "v1.0", "1..0", "1.0.0.0.0", "-1.0", "１.０"] { #expect(AppVersion(text) == nil) }
    }

    @Test func picksNewestMacVersion() throws {
        #expect(try newest([release("mac-v0.2.0"), release("mac-v0.10.0"), release("mac-v0.9.0")]) == "0.10.0")
        #expect(try newest([release("mac-v0.1.0"), release("mac-v0.0.9")]) == nil) // 同じ物や古い物には戻さない
        #expect(try newest([]) == nil)
    }

    @Test func ignoresWindowsAndDrafts() throws {
        #expect(try newest([release("v9.0.0"), release("v9.0.0", name: "HistoryRecorder-Setup.exe"),
                            release("mac-v9.0.0", draft: true), release("mac-v9.0.0", name: "Other.dmg")]) == nil)
    }

    @Test func prefersTheUpdateFile() throws {
        func chosen(_ names: [String]) throws -> String? {
            var item = release("mac-v0.2.0")
            item["assets"] = names.flatMap { release("mac-v0.2.0", name: $0)["assets"] as! [[String: Any]] }
            return try AppUpdate.newest(in: JSONSerialization.data(withJSONObject: [item]), after: #require(AppVersion("0.1.0")))?.url.lastPathComponent
        }
        #expect(try chosen(["HistoryRecorder.dmg", "HistoryRecorder-Update.dmg"]) == "HistoryRecorder-Update.dmg")
        #expect(try chosen(["HistoryRecorder.dmg"]) == "HistoryRecorder.dmg") // 分ける前のリリース
    }

    @Test func offersBetaOnlyBeforeOne() throws {
        #expect(try newest([release("mac-v0.2.0", beta: true)]) == "0.2.0")
        #expect(try newest([release("mac-v1.2.0", beta: true)], after: "1.0.0") == nil)
    }

    @Test(arguments: [nil, "", "sha256:abc", "md5:\(digest)"])
    func needsDigest(digest: String?) throws {
        #expect(try newest([release("mac-v0.2.0", digest: digest)]) == nil)
    }

    @Test(arguments: [
        "https://example.com/mac-v0.2.0/HistoryRecorder.dmg", "http://github.com/mariok0413-lang/history-recorder/releases/download/mac-v0.2.0/HistoryRecorder.dmg",
        AppUpdate.source + "../../../../other/repo/releases/download/mac-v0.2.0/HistoryRecorder.dmg", AppUpdate.source + "v0.3.3/HistoryRecorder.dmg",
    ])
    func needsOurAddress(url: String) throws {
        #expect(try newest([release("mac-v0.2.0", url: url)]) == nil)
    }

    @Test func brokenListIsAnError() {
        #expect(throws: (any Error).self) { try AppUpdate.newest(in: Data("{}".utf8), after: AppVersion("0.1.0")!) }
    }
}

/// 小さな作り物のアプリと DMG で、入れ替えを最後まで通す。実際の更新は1つずつなので、ここも1つずつ動かす
@Suite(.serialized) struct UpdateInstallTests {
    private let root: URL
    private let app: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "hr-update-\(UUID().uuidString)")
        app = root.appending(path: "installed/\(UpdateInstaller.appName)")
        try Self.make(app, version: "0.1.0")
    }

    private static func run(_ tool: String, _ arguments: String...) throws {
        let process = try Process.run(URL(filePath: tool), arguments: arguments)
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }

    private static func make(_ app: URL, version: String, id: String = "test.app") throws {
        let mac = app.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: mac, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: mac.appending(path: "main"))
        try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "main", "CFBundlePackageType": "APPL",
        ], format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
    }

    private func install(version: String = "0.2.0", id: String = "test.app", listed: String = "0.2.0", sha256: String? = nil,
                         spoil: (URL) throws -> Void = { _ in }) throws {
        let source = root.appending(path: "source"), dmg = root.appending(path: "new.dmg")
        let fresh = source.appending(path: UpdateInstaller.appName)
        try Self.make(fresh, version: version, id: id)
        try spoil(fresh)
        try Self.run("/usr/bin/hdiutil", "create", "-quiet", "-srcfolder", source.path, "-format", "UDZO", dmg.path)
        let hash = try SHA256.hash(data: Data(contentsOf: dmg)).map { String(format: "%02x", $0) }.joined()
        try UpdateInstaller.install(
            dmg: dmg, update: AppUpdate(version: #require(AppVersion(listed)), url: dmg, sha256: sha256 ?? hash), over: app)
    }

    private var installed: String? {
        get throws {
            let data = try Data(contentsOf: app.appending(path: "Contents/Info.plist"))
            return (try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])?["CFBundleShortVersionString"] as? String
        }
    }

    @Test func replacesApp() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try install()
        #expect(try installed == "0.2.0")
        try Self.run("/usr/bin/codesign", "--verify", "--deep", "--strict", app.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: app.deletingLastPathComponent().path) == [UpdateInstaller.appName])
        // つないだディスクが残っていない
        let pipe = Pipe(), process = Process()
        process.executableURL = URL(filePath: "/usr/bin/hdiutil")
        process.arguments = ["info"]
        process.standardOutput = pipe
        try process.run()
        let disks = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(!disks.contains(root.lastPathComponent))
    }

    @Test(arguments: ["hash", "id", "version", "signature"])
    func keepsOldAppWhenWrong(problem: String) throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: UpdateError.self) {
            switch problem {
            case "hash": try install(sha256: digest)
            case "id": try install(id: "other.app")
            case "version": try install(version: "0.1.5")
            default: try install { try Data("x".utf8).write(to: $0.appending(path: "Contents/added")) }
            }
        }
        #expect(try installed == "0.1.0")
    }
}
