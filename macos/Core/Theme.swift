import Foundation

/// パネルの見た目。名前・並び・最初の値（システムに合わせる）は Windows 版と同じ。
enum AppTheme: String, CaseIterable, Sendable {
    case system, light, dark, contrast

    var label: String {
        switch self {
        case .system: "システムに合わせる"
        case .light: "ライト"
        case .dark: "ダーク"
        case .contrast: "ハイコントラスト"
        }
    }
}
