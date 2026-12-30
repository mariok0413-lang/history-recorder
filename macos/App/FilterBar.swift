import SwiftUI

/// アプリと操作で絞り込む行。ツリーに出す物と、まとめて消す物を選ぶのに使う。
struct FilterBar: View {
    @Binding var filter: TreeFilter
    let apps: [String]
    /// 渡した時だけ「日時」も選べる（まとめて削除には、別に「期間」がある）
    var history: HistoryModel?
    @State private var open: Group?

    private enum Group { case apps, kinds, date }

    private var isActive: Bool { filter.isActive || history?.isDateFiltered == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                button(.apps, "アプリ", chosen: filter.apps.sorted())
                button(.kinds, "操作", chosen: TreeFilter.kinds.filter(filter.kinds.contains).map(\.label))
                if let history { button(.date, "日時", chosen: dateText(history)).layoutPriority(1) }
                if isActive {
                    Button("解除") {
                        withAnimation(HistoryModel.spring) { open = nil }
                        filter = TreeFilter()
                        history?.resetDate()
                    }
                    .buttonStyle(.borderless)
                    .transition(.opacity)
                }
                Spacer(minLength: 0)
            }
            if open == .date, let history {
                dateFields(history)
                    .padding(10)
                    .surface(.quaternary.opacity(0.4), radius: 10)
                    .transition(.offset(y: -8).combined(with: .opacity))
            } else if let open {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 6) {
                        switch open {
                        case .apps:
                            ForEach(apps, id: \.self) { name in
                                Toggle(name, isOn: contains(name, in: \.apps)).lineLimit(1).help(name)
                            }
                        case .kinds:
                            ForEach(TreeFilter.kinds, id: \.self) { kind in
                                Toggle(kind.label, isOn: contains(kind, in: \.kinds))
                            }
                        case .date: EmptyView()
                        }
                    }
                    .toggleStyle(.checkbox)
                    .padding(10)
                }
                .frame(maxHeight: 170)
                .fixedSize(horizontal: false, vertical: true)
                .surface(.quaternary.opacity(0.4), radius: 10)
                .transition(.offset(y: -8).combined(with: .opacity))
            }
        }
        .animation(HistoryModel.spring, value: isActive)
    }

    private func dateText(_ history: HistoryModel) -> [String] {
        guard history.isDateFiltered else { return [] }
        // 今日なら日付を省いて、短くする
        let day = history.canGoForward ? Timestamp.format(history.day, "MM/dd") : "", times = history.appliedTimes
        guard times.isActive else { return [day] }
        func text(_ minutes: Int) -> String { Timestamp.format(DayTimes.date(minutes, on: history.day), "HH:mm") }
        return ["\(day) \(text(times.from))〜\(text(times.until))".trimmingCharacters(in: .whitespaces)]
    }

    private func dateFields(_ history: HistoryModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("日付")
                Spacer()
                DatePicker("日付", selection: Binding(get: { history.day }, set: { history.go(to: $0) }), in: ...Date.now, displayedComponents: .date)
            }
            HStack(spacing: 6) {
                Text("時間")
                Spacer()
                DatePicker("開始", selection: time(\.from, history), displayedComponents: .hourAndMinute)
                Text("〜")
                DatePicker("終了", selection: time(\.until, history), displayedComponents: .hourAndMinute)
            }
            if history.times.isReversed {
                Label("終了は、開始より後にしてください", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(Contrast.warning)
            }
        }
        .labelsHidden()
        .environment(\.calendar, Calendar(identifier: .gregorian)) // 和暦の設定でも、一覧と同じ西暦にする
    }

    private func time(_ part: WritableKeyPath<DayTimes, Int>, _ history: HistoryModel) -> Binding<Date> {
        Binding {
            DayTimes.date(history.times[keyPath: part], on: history.day)
        } set: {
            history.times[keyPath: part] = DayTimes.minutes($0)
        }
    }

    private func button(_ group: Group, _ title: String, chosen: [String]) -> some View {
        Button {
            withAnimation(HistoryModel.spring) { open = open == group ? nil : group }
        } label: {
            HStack(spacing: 4) {
                Text("\(title)：\(chosen.isEmpty ? "すべて" : chosen.joined(separator: "・"))").lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(open == group ? 180 : 0))
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(chosen.isEmpty ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
            .surface(chosen.isEmpty ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.tint.opacity(0.18)), radius: 13, edge: chosen.isEmpty ? Contrast.thin : Contrast.yellow)
            .contentShape(.rect(cornerRadius: Contrast.radius(13)))
        }
        .buttonStyle(.plain)
        .accessibilityValue(open == group ? "開いています" : "閉じています")
    }

    private func contains<T: Hashable>(_ item: T, in set: WritableKeyPath<TreeFilter, Set<T>>) -> Binding<Bool> {
        Binding {
            filter[keyPath: set].contains(item)
        } set: { on in
            if on { filter[keyPath: set].insert(item) } else { filter[keyPath: set].remove(item) }
        }
    }
}
