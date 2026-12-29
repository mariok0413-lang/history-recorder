import SwiftUI

/// 設定の「履歴をまとめて削除」。アプリと操作を選び、件数を見てから消す。
struct EraseHistory: View {
    let model: HistoryModel
    @State private var step = Step.closed
    @State private var filter = TreeFilter()
    @State private var tally: Tally?

    private enum Step: Equatable { case closed, choosing, confirming, erasing, done(Int?) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("履歴をまとめて削除") {
                if case .closed = step { Button("選択") { open() } }
                if case .done = step { Button("選択") { open() } }
            }
            switch step {
            case .closed: EmptyView()
            case .choosing:
                FilterBar(filter: $filter, apps: tally?.apps ?? [])
                HStack {
                    Text(tally == nil ? "集計中…" : "全期間で \(count) 件").foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button("キャンセル") { step = .closed }
                    Button("削除…") { step = .confirming }.disabled(count == 0)
                }
            case .confirming:
                Text("\(target)の記録 \(count) 件を、全期間から削除します。この操作は元に戻せません。").fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("キャンセル") { step = .choosing }
                    Button("削除", role: .destructive) { Task { await erase() } }.foregroundStyle(.red)
                }
            case .erasing:
                HStack { ProgressView().controlSize(.small); Text("削除中…").foregroundStyle(.secondary) }
            case .done(let count?):
                Label("\(count) 件を削除しました", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.secondary)
            case .done(nil):
                Label("一部の記録を削除できませんでした。もう一度お試しください", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
            }
        }
        .animation(HistoryModel.spring, value: step)
    }

    private var count: Int { tally?.count(filter) ?? 0 }

    private var target: String {
        let apps = filter.apps.isEmpty ? "すべてのアプリ" : filter.apps.sorted().map { "「\($0)」" }.joined()
        let kinds = TreeFilter.kinds.filter(filter.kinds.contains).map(\.label)
        return "\(apps)の\(kinds.isEmpty ? "すべての操作" : kinds.joined(separator: "・"))"
    }

    private func open() {
        filter = TreeFilter()
        tally = nil
        step = .choosing
        Task { tally = await model.tally() }
    }

    private func erase() async {
        step = .erasing
        step = .done(await model.erase(filter))
    }
}
