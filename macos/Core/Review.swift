import Foundation

/// アプリの中から送るレビュー。送るのはここにある物だけで、記録した履歴は含めない。項目は Windows 版と同じ。
struct Review: Encodable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Encodable, Sendable { case request = "要望", bug = "不具合", comment = "感想" }

    static let maxLength = 200

    var app = "History Recorder"
    var stars = 0
    var kind: Kind?
    var message = ""
    var months = 0

    var canSend: Bool { (1...5).contains(stars) }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(app, forKey: .app)
        try c.encode(stars, forKey: .stars)
        try c.encode(kind?.rawValue ?? "", forKey: .kind)
        try c.encode(text, forKey: .message)
        try c.encode(months, forKey: .months)
        try c.encode("Mac", forKey: .os)
    }

    private enum CodingKeys: String, CodingKey { case app, stars, kind, message, months, os }

    private var text: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// 受け取る側と同じ数え方（UTF-16）にする。変換の途中の文字を消さないよう、切らずに知らせる
    var isTooLong: Bool { message.utf16.count > Self.maxLength }

    /// 受け取る側の返事が「成功」か
    static func accepted(_ data: Data) -> Bool {
        struct Reply: Decodable { let ok: Bool }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.ok == true
    }

    /// 使い始めてから、まるまる何か月たったか
    static func months(from start: Date, to now: Date, calendar: Calendar = .current) -> Int {
        max(0, calendar.dateComponents([.month], from: start, to: now).month ?? 0)
    }

    /// 感想をお願いする案内を出す時期か（使い始めてから2週間。画面では「半月」と書く）
    static func isNoticeDue(from start: Date, to now: Date, calendar: Calendar = .current) -> Bool {
        (calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: now)).day ?? 0) >= 14
    }

    /// 使い始めた日。前からある記録の方が古ければ、そちらにする
    static func firstDay(saved: Date?, oldestLog: Date?, now: Date) -> Date { saved ?? min(oldestLog ?? now, now) }
}
