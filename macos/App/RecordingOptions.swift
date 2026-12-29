import Foundation
import Observation

/// 何を記録するかと、いつまで残すかの設定。項目と最初の値は Windows 版と同じ。
@MainActor @Observable
final class RecordingOptions {
    var copies: Bool { didSet { save(copies, "recordsCopies") } }
    var cuts: Bool { didSet { save(cuts, "recordsCuts") } }
    var pastes: Bool { didSet { save(pastes, "recordsPastes") } }
    var clicks: Bool { didSet { save(clicks, "recordsClicks") } }
    /// ボタン以外の場所のクリックも残すか
    var allClicks: Bool { didSet { save(allClicks, "recordsAllClicks") } }
    var drags: Bool { didSet { save(drags, "recordsDrags") } }
    /// 記録しないアプリの名前
    var excludedApps: [String] { didSet { save(excludedApps, "excludedApps") } }
    var retention: Retention { didSet { save(retention.rawValue, "retentionDays") } }

    enum Retention: Int, CaseIterable {
        case forever = 0, month = 30, quarter = 90, year = 365

        var label: String {
            switch self {
            case .forever: "しない"
            default: "\(span)後"
            }
        }

        var span: String { self == .year ? "1年" : "\(rawValue)日" }
    }

    init() {
        let saved = UserDefaults.standard
        copies = saved.object(forKey: "recordsCopies") as? Bool ?? true
        cuts = saved.object(forKey: "recordsCuts") as? Bool ?? true
        drags = saved.object(forKey: "recordsDrags") as? Bool ?? true
        pastes = saved.object(forKey: "recordsPastes") as? Bool ?? true
        clicks = saved.object(forKey: "recordsClicks") as? Bool ?? true
        allClicks = saved.bool(forKey: "recordsAllClicks")
        excludedApps = saved.stringArray(forKey: "excludedApps") ?? []
        retention = Retention(rawValue: saved.integer(forKey: "retentionDays")) ?? .forever
    }

    private func save(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }
}
