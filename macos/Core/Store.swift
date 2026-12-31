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
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        // 電源が落ちるなどして最後の行が書きかけの時は、行を分けて、今回の記録まで読めなくならないようにする
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data([0x0A]) { data.insert(0x0A, at: 0) }
        }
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

    /// 残っている中で、いちばん古い記録の日
    func oldestDay() -> Date? {
        logs().map { $0.deletingPathExtension().lastPathComponent }.min().flatMap { Timestamp.date(from: $0 + "T00:00:00") }
    }

    /// 保存してある全部の日の記録が、どのアプリのどの操作で、いつあったか。
    func tally() -> Tally {
        var times: [Tally.Key: [Date]] = [:]
        for event in logs().flatMap(read) { times[.init(app: event.appName, kind: event.kind), default: []].append(event.time) }
        return Tally(times: times.mapValues { $0.sorted() })
    }

    /// 条件と期間の両方に当てはまる記録と、その画像を消す。消した件数を返す。
    /// 条件が「すべて」で全期間の時は、読めない行と、記録から外れて残っていた画像（start より前の物）も消す。
    func erase(_ filter: TreeFilter, in span: TimeSpan = TimeSpan(), before start: Date) throws -> Int {
        let fm = FileManager.default
        var erased = 0
        let isPartial = filter.isActive || span.isActive
        for url in logs() {
            var kept: [Data] = [], keptImages: Set<String> = [], images: Set<String> = []
            var hits = 0
            for (line, event) in lines(try Data(contentsOf: url)) {
                guard let event else {
                    if isPartial { kept.append(line) }
                    continue
                }
                if filter.accepts(event), span.contains(event.time) {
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
        if !isPartial {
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

/// 消す期間。from から until の手前まで。決めていない側は限りなし
struct TimeSpan: Equatable, Sendable {
    var from: Date?
    var until: Date?

    var isActive: Bool { from != nil || until != nil }
    func contains(_ time: Date) -> Bool { from.map { $0 <= time } ?? true && until.map { time < $0 } ?? true }
}

/// 保存してある記録の件数。消す前に「何件消えるか」を見せるのに使う。
struct Tally: Sendable {
    struct Key: Hashable, Sendable { let app: String, kind: EventKind }
    /// 古い順に並んだ時刻
    var times: [Key: [Date]] = [:]

    var apps: [String] {
        Set(times.keys.map(\.app)).subtracting([""]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func count(_ filter: TreeFilter, in span: TimeSpan = TimeSpan()) -> Int {
        times.filter { filter.accepts(app: $0.key.app, kind: $0.key.kind) }.values.reduce(0) { sum, times in
            let from = span.from.map { Self.position(of: $0, in: times) } ?? 0
            let until = span.until.map { Self.position(of: $0, in: times) } ?? times.count
            return sum + max(0, until - from)
        }
    }

    /// その時刻より前に何件あるか。件数が多くてもすぐ分かるよう、半分ずつ絞って探す
    private static func position(of time: Date, in times: [Date]) -> Int {
        var low = 0, high = times.count
        while low < high {
            let middle = (low + high) / 2
            if times[middle] < time { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
