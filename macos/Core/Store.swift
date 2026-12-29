import Foundation

/// 保存先。logs/yyyy-MM-dd.jsonl（1行1件の JSON）と img/（クリック画像）を置く。
struct Store: Sendable {
    let root: URL
    var logDir: URL { root.appending(path: "logs", directoryHint: .isDirectory) }
    var imgDir: URL { root.appending(path: "img", directoryHint: .isDirectory) }

    static var standard: Store {
        if let sampleRoot { return Store(root: sampleRoot) }
        return Store(root: URL.applicationSupportDirectory.appending(path: "HistoryRecorder", directoryHint: .isDirectory))
    }

    /// 開発中に見本データで表示だけを確かめる時の保存先。この時は記録を始めない。
    static var sampleRoot: URL? {
        #if DEBUG
        ProcessInfo.processInfo.environment["HISTORY_RECORDER_ROOT"].map { URL(filePath: $0, directoryHint: .isDirectory) }
        #else
        nil
        #endif
    }

    func prepare() throws {
        let fm = FileManager.default
        // 中身は個人的な記録なので、本人だけが読めるようにする
        for dir in [root, logDir, imgDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }

    func logURL(for day: Date) -> URL {
        logDir.appending(path: "\(Timestamp.dayName(day)).jsonl")
    }

    /// 記録に書かれた名前から画像の場所を作る。img/ の外は指せないようにする。
    func imageURL(_ name: String) -> URL? {
        let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        guard !last.isEmpty, last != ".", last != ".." else { return nil }
        return imgDir.appending(path: last)
    }

    func append(_ event: HistoryEvent) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var data = try encoder.encode(event)
        data.append(0x0A)

        let url = logURL(for: event.time)
        if !FileManager.default.fileExists(atPath: url.path) {
            try prepare()
            try data.write(to: url)
            return
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    /// 指定した日より前の記録と、そこに名前が書いてある画像を消す。ほかのファイルには触らない。
    func deleteLogs(before day: Date) {
        let fm = FileManager.default
        let limit = Timestamp.dayName(day)
        for url in (try? fm.contentsOfDirectory(at: logDir, includingPropertiesForKeys: nil)) ?? [] {
            let name = url.deletingPathExtension().lastPathComponent
            guard url.pathExtension == "jsonl", name.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil, name < limit else { continue }
            for image in read(url).compactMap(\.imageFile).compactMap(imageURL) { try? fm.removeItem(at: image) }
            try? fm.removeItem(at: url)
        }
    }

    func load(day: Date) -> [HistoryEvent] { read(logURL(for: day)) }

    private func read(_ url: URL) -> [HistoryEvent] {
        guard var data = try? Data(contentsOf: url) else { return [] }
        // Windows 版が作るファイルの先頭には BOM が付く
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = Data(data.dropFirst(3)) }
        let decoder = JSONDecoder()
        return data.split(separator: 0x0A).compactMap { line in
            // 壊れた行と空行は読み飛ばす
            try? decoder.decode(HistoryEvent.self, from: Data(line))
        }
    }
}
