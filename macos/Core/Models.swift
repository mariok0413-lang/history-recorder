import Foundation

/// 操作の種類。保存ファイルには Windows 版と同じ番号で書く。
struct EventKind: RawRepresentable, Hashable, Sendable {
    let rawValue: Int

    static let appSwitch = EventKind(rawValue: 0)
    static let copy = EventKind(rawValue: 1)
    static let paste = EventKind(rawValue: 2)
    static let click = EventKind(rawValue: 3)
    static let fileCreated = EventKind(rawValue: 4)
    static let fileSaved = EventKind(rawValue: 5)
    static let cut = EventKind(rawValue: 6)
    static let drag = EventKind(rawValue: 7)

    var label: String {
        switch self {
        case .appSwitch: "アクティブ"
        case .copy: "コピー"
        case .paste: "貼り付け"
        case .click: "クリック"
        case .fileCreated: "ファイル作成"
        case .fileSaved: "ファイル保存"
        case .cut: "切り取り"
        case .drag: "ドラッグ&ドロップ"
        default: "操作 \(rawValue)"
        }
    }
}

/// 1件の記録。JSON の項目名は Windows 版（Models.cs）と同じ。
struct HistoryEvent: Hashable, Sendable {
    var time: Date
    var kind: EventKind
    var appName = ""
    var windowTitle = ""
    var summary = ""
    var detail = ""
    var imageFile: String?
    var elementName: String?

    /// コピー・切り取り・貼り付けをした場所。ファイルならそのパス、パスの無い物なら「Safari　ニュース」のようにアプリと題名。
    var place: (label: String, text: String)? {
        guard [.copy, .cut, .paste].contains(kind) else { return nil }
        if isFilePath { return ("場所：", detail.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let names = [appName, windowTitle].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return names.isEmpty ? nil : ("アプリ：", names.joined(separator: "　"))
    }

    /// 詳細が、文字ではなくファイルのパスか。文字の貼り付けは、要約と詳細が同じ文になる。
    var isFilePath: Bool {
        guard detail.hasPrefix("/") else { return false }
        return switch kind {
        case .copy, .cut: rowText.hasPrefix("ファイル")
        case .paste: rowText != detail.firstLine
        default: false
        }
    }
}

extension HistoryEvent {
    /// 操作した所。アプリと、その中の場所（ウィンドウの題名など）
    struct Spot: Hashable, Sendable {
        var app: String
        var detail: String

        init(app: String, detail: String) { (self.app, self.detail) = (app, detail) }

        /// 「Finder「書類」」の形の文から
        init(_ place: String) {
            let line = place.firstLine.trimmingCharacters(in: .whitespaces)
            guard let open = line.firstIndex(of: "「"), line.hasSuffix("」") else { self.init(app: line, detail: ""); return }
            self.init(app: line[..<open].trimmingCharacters(in: .whitespaces), detail: String(line[line.index(after: open)...].dropLast()))
        }
    }

    struct Drag: Equatable {
        var item: String
        /// 運んだ物の全部（ファイルの場所や、文字の全文）
        var payload: String
        var from: String
        var to: String
        /// 「ドロップ」の下で見せる物。ファイルなら動かした後の場所（分からなければ空）、文字なら運んだ物と同じ
        var arrived: String
    }

    /// 詳細の文（「どこから：」「どこへ：」の行。Windows 版と同じ形）から、運んだ物と場所を取り出す。
    /// 場所を残していない古い記録では nil。
    var drag: Drag? {
        guard kind == .drag, let start = detail.range(of: "\n\nどこから：", options: .backwards),
              let middle = detail.range(of: "\nどこへ：", range: start.upperBound..<detail.endIndex) else { return nil }
        let payload = String(detail[..<start.lowerBound])
        let item = if summary.hasPrefix("ファイル：") {
            payload.split(separator: "/").last.map(String.init) ?? payload
        } else if payload.hasPrefix("/"), summary.hasPrefix("ファイル ") {
            "ファイル \(payload.split(separator: "\n").count) 件"
        } else {
            payload.firstLine.truncated(to: 60, suffix: "…")
        }
        // 「どこへ：」の後に、「移した先：」の行がファイルの数だけ続くことがある
        let places = detail[middle.upperBound...].components(separatedBy: "\n移した先：")
        let isFile = payload.hasPrefix("/") && summary.hasPrefix("ファイル")
        return Drag(item: item, payload: payload,
                    from: String(detail[start.upperBound..<middle.lowerBound]), to: places[0],
                    arrived: isFile ? places.dropFirst().joined(separator: "\n") : payload)
    }
}

extension HistoryEvent {
    /// Mac が裏で動かしている部品（確認の画面やロック画面など）。今は記録しないが、前の記録に残っている分も一覧に出さない。
    private static let backgroundTools: Set<String> = [
        "coreautha", "loginwindow", "UserNotificationCenter", "SecurityAgent",
        "universalAccessAuthWarn", "CoreServicesUIAgent", "ScreenSaverEngine",
    ]

    /// 一覧に出す時の形。前に読み違えたボタンの名前から、絵の分を外す（保存データはそのまま）。
    var tidied: HistoryEvent {
        guard kind == .click, let name = elementName else { return self }
        let tidy = ButtonName.tidy(name)
        guard tidy != name else { return self }
        var event = self
        event.elementName = tidy
        event.detail = tidy ?? ""
        event.summary = Self.clickSummary(tidy)
        return event
    }

    static func clickSummary(_ name: String?) -> String {
        name.map { "「\($0.truncated(to: 60, suffix: "…"))」をクリック" } ?? "クリック"
    }

    var isBackgroundSwitch: Bool { Self.isBackgroundSwitch(app: appName, kind: kind) }
    static func isBackgroundSwitch(app: String, kind: EventKind) -> Bool { kind == .appSwitch && backgroundTools.contains(app) }

    /// 種類の名前はすぐ左に出ているので、要約の頭で同じ言葉を繰り返さない（保存データはそのまま）。
    var rowText: String {
        let text = summary.firstLine
        if text == kind.label { return "" }
        let prefix = kind.label + "："
        return text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text
    }

    /// 狭い所に添える「どこから → どこへ」。同じアプリの中で動かした時は、アプリ名の代わりに場所を出す
    var route: String? {
        guard let drag else { return nil }
        let from = Spot(drag.from), to = Spot(drag.to)
        if from.app == to.app, !from.detail.isEmpty, !to.detail.isEmpty, from.detail != to.detail { return "\(from.detail) → \(to.detail)" }
        return "\(from.app) → \(to.app)"
    }

    /// 一覧に並べる時の文。開かなくても全部読めるよう、詳細まで入れる。
    var listed: (title: String, note: String) {
        let whole = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        if let drag {
            var notes = ["\(drag.from) → \(drag.to)"]
            let moved = drag.payload.trimmingCharacters(in: .whitespacesAndNewlines)
            if moved.hasPrefix("/") {
                notes.append("ドラッグ：\(moved)")
                if !drag.arrived.isEmpty { notes.append("ドロップ：\(drag.arrived)") }
                return (drag.item, notes.joined(separator: "\n"))
            }
            return (moved.isEmpty ? drag.item : moved, notes[0])
        }
        if whole.isEmpty { return (rowText.isEmpty ? kind.label : rowText, "") }
        if isFilePath { return (rowText, "") } // パスは「場所：」の行に出す
        if rowText.hasPrefix("ファイル"), whole.hasPrefix("/") { return (rowText, whole) }
        return (whole, "")
    }
}

extension HistoryEvent: Codable {
    enum CodingKeys: String, CodingKey {
        case time = "Time", kind = "Kind", appName = "AppName", windowTitle = "WindowTitle"
        case summary = "Summary", detail = "Detail", imageFile = "ImageFile", elementName = "ElementName"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let text = try c.decode(String.self, forKey: .time)
        guard let date = Timestamp.date(from: text) else {
            throw DecodingError.dataCorruptedError(forKey: .time, in: c, debugDescription: "bad time: \(text)")
        }
        time = date
        kind = EventKind(rawValue: try c.decode(Int.self, forKey: .kind))
        appName = try c.decodeIfPresent(String.self, forKey: .appName) ?? ""
        windowTitle = try c.decodeIfPresent(String.self, forKey: .windowTitle) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        imageFile = try c.decodeIfPresent(String.self, forKey: .imageFile)
        elementName = try c.decodeIfPresent(String.self, forKey: .elementName)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Timestamp.string(from: time), forKey: .time)
        try c.encode(kind.rawValue, forKey: .kind)
        try c.encode(appName, forKey: .appName)
        try c.encode(windowTitle, forKey: .windowTitle)
        try c.encode(summary, forKey: .summary)
        try c.encode(detail, forKey: .detail)
        // Windows 版と同じく、無い時も項目を省かず null を書く
        try c.encode(imageFile, forKey: .imageFile)
        try c.encode(elementName, forKey: .elementName)
    }
}

/// .NET の DateTime と行き来できる時刻の文字列。
/// Windows 版は「2026-12-27T21:09:00.1234567+09:00」の形で書く（小数は 0〜7 桁）。
/// 時差の印が無い場合は、この Mac の時刻として読む。
enum Timestamp {
    static func string(from date: Date, timeZone: TimeZone = .current) -> String {
        formatter("yyyy-MM-dd'T'HH:mm:ss.SSSxxx", timeZone).string(from: date)
    }

    static func date(from text: String, timeZone: TimeZone = .current) -> Date? {
        guard text.count >= 19 else { return nil }
        let base = String(text.prefix(19))
        var rest = text.dropFirst(19)

        var fraction = 0.0
        if rest.first == "." {
            let digits = rest.dropFirst().prefix { $0.isASCII && $0.isNumber }
            guard let value = Double("0." + digits) else { return nil }
            fraction = value
            rest = rest.dropFirst(1 + digits.count)
        }

        let zone: TimeZone
        if rest.isEmpty {
            zone = timeZone
        } else if rest == "Z" {
            zone = .gmt
        } else {
            let parts = rest.dropFirst().split(separator: ":").compactMap { Int($0) }
            guard let sign = rest.first, sign == "+" || sign == "-", parts.count == 2,
                  let parsed = TimeZone(secondsFromGMT: (sign == "-" ? -1 : 1) * (parts[0] * 3600 + parts[1] * 60))
            else { return nil }
            zone = parsed
        }
        // 時差が書いてあれば、足し算だけで決まる。件数が多い日でもすぐ読めるよう、時間のかかる formatter は使わない
        guard rest.isEmpty else {
            return seconds(base).map { Date(timeIntervalSince1970: $0 - Double(zone.secondsFromGMT())).addingTimeInterval(fraction) }
        }
        return formatter("yyyy-MM-dd'T'HH:mm:ss", zone).date(from: base)?.addingTimeInterval(fraction)
    }

    /// 「yyyy-MM-ddTHH:mm:ss」を、時差を考えない 1970 年からの秒数にする。あり得ない日時なら nil
    private static func seconds(_ text: String) -> Double? {
        let c = Array(text.utf8)
        guard c.count == 19, c[4] == 0x2D, c[7] == 0x2D, c[10] == 0x54, c[13] == 0x3A, c[16] == 0x3A else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for i in range {
                guard (0x30...0x39).contains(c[i]) else { return nil }
                value = value * 10 + Int(c[i] - 0x30)
            }
            return value
        }
        guard let y = number(0..<4), let m = number(5..<7), let d = number(8..<10),
              let hour = number(11..<13), let minute = number(14..<16), let second = number(17..<19),
              y > 0, (1...12).contains(m), hour < 24, minute < 60, second < 60 else { return nil }
        let isLeap = y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)
        let days = [31, isLeap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard d >= 1, d <= days[m - 1] else { return nil }
        let past = y - 1
        let day = past * 365 + past / 4 - past / 100 + past / 400 + days[..<(m - 1)].reduce(0, +) + d - 1 - 719_162
        return Double(day * 86400 + hour * 3600 + minute * 60 + second)
    }

    static func dayName(_ date: Date) -> String { format(date, "yyyy-MM-dd") }

    static func format(_ date: Date, _ pattern: String) -> String {
        formatter(pattern, .current).string(from: date)
    }

    /// 和暦などの設定に影響されないよう、必ず西暦で扱う。
    private static func formatter(_ pattern: String, _ zone: TimeZone) -> DateFormatter {
        let key = "HistoryRecorder|\(pattern)|\(zone.identifier)"
        let cache = Thread.current.threadDictionary
        if let cached = cache[key] as? DateFormatter { return cached }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = zone
        f.dateFormat = pattern
        cache[key] = f
        return f
    }
}

extension String {
    /// Windows 版と同じ数え方（UTF-16）で切り詰める。絵文字などを途中で割らない。
    func truncated(to limit: Int, suffix: String) -> String {
        guard utf16.count > limit else { return self }
        var used = 0
        var end = startIndex
        while end < endIndex {
            let size = self[end].utf16.count
            if used + size > limit { break }
            used += size
            end = index(after: end)
        }
        return self[..<end] + suffix
    }

    var firstLine: String {
        String(prefix { !$0.isNewline })
    }
}
