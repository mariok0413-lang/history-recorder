import Testing
@testable import HistoryRecorder

struct ThemeTests {
    /// 保存する名前を変えると、選んだテーマが最初に戻ってしまう。表示名と並びは Windows 版と同じ
    @Test func names() {
        #expect(AppTheme.allCases.map(\.rawValue) == ["system", "light", "dark", "contrast"])
        #expect(AppTheme.allCases.map(\.label) == ["システムに合わせる", "ライト", "ダーク", "ハイコントラスト"])
    }
}
