import SwiftUI

/// 設定の「履歴をまとめて削除」。アプリ・操作・期間を選び、件数を見てから消す。
struct EraseHistory: View {
    let model: HistoryModel
    @State private var step = Step.closed
    @State private var filter = TreeFilter()
    @State private var tally: Tally?
    @State private var period = Period.all
    /// 「過去1時間」「今日」の終わり。確認している間に、消す範囲が動かないように決めておく
    @State private var now = Date.now
    @State private var start = Date.now
    @State private var end = Date.now

    private enum Step: Equatable { case closed, choosing, confirming, erasing, done(Int?) }

    enum Period: CaseIterable {
        case all, hour, today, custom

        var label: String {
            switch self {
            case .all: "全期間"
            case .hour: "過去1時間"
            case .today: "今日"
            case .custom: "日時を指定"
            }
        }
    }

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
                Picker("期間", selection: $period) {
                    ForEach(Period.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .onChange(of: period) { now = .now }
                if period == .custom {
                    Group {
                        DatePicker("開始", selection: $start)
                        DatePicker("終了", selection: $end)
                    }
                    .environment(\.calendar, Calendar(identifier: .gregorian)) // 和暦の設定でも、一覧と同じ西暦にする
                    if isReversed {
                        Label("終了は、開始より後にしてください", systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(.orange)
                    }
                }
                HStack {
                    Text(tally == nil ? "集計中…" : "\(count) 件").foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button("キャンセル") { step = .closed }
                    Button("削除…") { Task { await confirm() } }.disabled(count == 0)
                }
            case .confirming:
                Text("\(spanText)の、\(target)の記録 \(count) 件を削除します。この操作は元に戻せません。").fixedSize(horizontal: false, vertical: true)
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
        .animation(HistoryModel.spring, value: period)
    }

    private var count: Int { tally?.count(filter, in: span) ?? 0 }

    private var isReversed: Bool { period == .custom && Self.minute(end) < Self.minute(start) }

    private var span: TimeSpan {
        switch period {
        case .all: TimeSpan()
        case .hour: TimeSpan(from: now.addingTimeInterval(-3600), until: now)
        case .today: TimeSpan(from: Calendar.current.startOfDay(for: now), until: now)
        // 画面に出るのは分までなので、終了の1分は丸ごと入れる
        case .custom: TimeSpan(from: Self.minute(start), until: Self.minute(end).addingTimeInterval(60))
        }
    }

    private var spanText: String {
        guard period == .custom else { return period.label }
        return "\(Timestamp.format(start, "yyyy/MM/dd HH:mm")) 〜 \(Timestamp.format(end, "yyyy/MM/dd HH:mm"))"
    }

    private static func minute(_ time: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: (time.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60)
    }

    private var target: String {
        let apps = filter.apps.isEmpty ? "すべてのアプリ" : filter.apps.sorted().map { "「\($0)」" }.joined()
        let kinds = TreeFilter.kinds.filter(filter.kinds.contains).map(\.label)
        return "\(apps)の\(kinds.isEmpty ? "すべての操作" : kinds.joined(separator: "・"))"
    }

    private func open() {
        filter = TreeFilter()
        tally = nil
        period = .all
        now = .now
        end = now
        start = Calendar.current.startOfDay(for: now)
        step = .choosing
        Task { tally = await model.tally() }
    }

    /// 選んでいる間に増えた記録も数え直してから、確認へ進む
    private func confirm() async {
        now = .now
        tally = await model.tally()
        if step == .choosing, count > 0 { step = .confirming }
    }

    private func erase() async {
        step = .erasing
        step = .done(await model.erase(filter, in: span))
    }
}
