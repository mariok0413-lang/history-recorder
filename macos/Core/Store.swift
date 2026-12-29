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
        for url in logs() where url.deletingPathExtension().lastPathComponent < limit {
            for image in read(url).compactMap(\.imageFile).compactMap(imageURL) { try? fm.removeItem(at: image) }
            try? fm.removeItem(at: url)
        }
    }

    /// 保存してある全部の日の記録が、どのアプリのどの操作で何件あるか。
    func tally() -> Tally {
        var counts: [Tally.Key: Int] = [:]
        for event in logs().flatMap(read) { counts[.init(app: event.appName, kind: event.kind), default: 0] += 1 }
        return Tally(counts: counts)
    }

    /// 全部の日から、条件に当てはまる記録と、その画像を消す。消した件数を返す。
    /// 条件が「すべて」の時は、読めない行と、記録から外れて残っていた画像（start より前の物）も消す。
    func erase(_ filter: TreeFilter, before start: Date) throws -> Int {
        let fm = FileManager.default
        var erased = 0
        for url in logs() {
            var kept: [Data] = [], keptImages: Set<String> = [], images: Set<String> = []
            var hits = 0
            for (line, event) in lines(try Data(contentsOf: url)) {
                guard let event else {
                    if filter.isActive { kept.append(line) }
                    continue
                }
                if filter.accepts(event) {
                    hits += 1
                    event.imageFile.map { _ = images.insert($0) }
                } else {
                    kept.append(line)
                    event.imageFile.map { _ = keptImages.insert($0) }
                }
            }
            if kept.isEmpty {
                try fm.removeItem(at: url)
            } else if hits > 0 {
                // 途中で止まっても元の記録が壊れないよう、書き終えてから入れ替える
                try Data(kept.map { $0 + [0x0A] }.joined()).write(to: url, options: .atomic)
            }
            erased += hits
            for image in images.subtracting(keptImages).compactMap(imageURL) where fm.fileExists(atPath: image.path) {
                try fm.removeItem(at: image)
            }
        }
        if !filter.isActive {
            for url in (try? fm.contentsOfDirectory(at: imgDir, includingPropertiesForKeys: [.creationDateKey])) ?? []
            where url.lastPathComponent.wholeMatch(of: /click-\d{8}-\d{6}-\d{3}\.png/) != nil {
                guard let made = try url.resourceValues(forKeys: [.creationDateKey]).creationDate, made < start else { continue }
                try fm.removeItem(at: url)
            }
        }
        return erased
    }

    /// 記録のファイル（yyyy-MM-dd.jsonl）だけを並べる。
    private func logs() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: logDir, includingPropertiesForKeys: nil)) ?? []).filter {
            $0.pathExtension == "jsonl" && $0.deletingPathExtension().lastPathComponent.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil
        }
    }

    func load(day: Date) -> [HistoryEvent] { read(logURL(for: day)) }

    private func read(_ url: URL) -> [HistoryEvent] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return lines(data).compactMap(\.event) // 壊れた行と空行は読み飛ばす
    }

    private func lines(_ data: Data) -> [(line: Data, event: HistoryEvent?)] {
        // Windows 版が作るファイルの先頭には BOM が付く
        let body = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        let decoder = JSONDecoder()
        return body.split(separator: 0x0A).map { ($0, try? decoder.decode(HistoryEvent.self, from: Data($0))) }
    }
}

/// 保存してある記録の件数。消す前に「何件消えるか」を見せるのに使う。
struct Tally: Sendable {
    struct Key: Hashable, Sendable { let app: String, kind: EventKind }
    var counts: [Key: Int] = [:]

    var apps: [String] {
        Set(counts.keys.map(\.app)).subtracting([""]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func count(_ filter: TreeFilter) -> Int {
        counts.filter { filter.accepts(app: $0.key.app, kind: $0.key.kind) }.values.reduce(0, +)
    }
}
