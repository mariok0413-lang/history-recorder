import SwiftUI

/// 左で日付を選び、右でその日の記録の量を時刻順の棒で見る。
struct HistoryTimelineView: View {
    let model: HistoryModel

    var body: some View {
        GeometryReader { area in
            let width = Self.listWidth(chosen, in: area.size.width)
            HStack(spacing: 0) {
                DayList(model: model).frame(width: width)
                Divider().opacity(0.5)
                DayGraph(model: model, listWidth: width)
            }
            .overlay(alignment: .topLeading) {
                ColumnHandle(width: width) { chosen = $0.map { Self.listWidth($0, in: area.size.width) } ?? 0 }
                    .offset(x: width - 6)
            }
        }
    }

    /// 日付の一覧の幅。0は最初の幅。グラフが狭くなりすぎない所で止める
    @AppStorage("dayListWidth") private var chosen = 0.0

    private static func listWidth(_ chosen: CGFloat, in total: CGFloat) -> CGFloat {
        chosen == 0 ? 148 : min(max(chosen, 140), max(140, min(360, total - 240)))
    }
}

/// 日付の一覧とグラフの間。ドラッグで幅を変え、ダブルクリックで元に戻す
private struct ColumnHandle: View {
    let width: CGFloat
    let set: (CGFloat?) -> Void
    @State private var start: CGFloat?
    @State private var isActive = false

    var body: some View {
        Color.clear
            .frame(width: 12)
            .overlay { Capsule().fill(.tint).frame(width: 4, height: 56).opacity(isActive || start != nil ? 0.9 : 0) }
            .contentShape(.rect)
            .onHover { inside in withAnimation(.smooth(duration: 0.18)) { isActive = inside } }
            .pointerStyle(.columnResize)
            .gesture(TapGesture(count: 2).onEnded { set(nil) })
            .simultaneousGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged {
                    if start == nil { start = width }
                    set(start! + $0.translation.width)
                }
                .onEnded { _ in start = nil })
            .help("ドラッグで幅を変更、ダブルクリックで元の幅に戻す")
            .accessibilityElement()
            .accessibilityLabel("日付の一覧の幅")
            .accessibilityValue("\(Int(width))")
            .accessibilityAdjustableAction { set(width + ($0 == .increment ? 20 : -20)) }
    }
}

// MARK: - 日付の一覧

private struct DayList: View {
    let model: HistoryModel

    var body: some View {
        let most = max(model.days.map(\.count).max() ?? 0, 1)
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(model.days.enumerated()), id: \.element.id) { i, day in
                        if i == 0 || !Calendar.current.isDate(day.day, equalTo: model.days[i - 1].day, toGranularity: .month) {
                            Text(Timestamp.format(day.day, "yyyy年M月")).font(.callout).foregroundStyle(.secondary)
                                .padding(.leading, 8).padding(.top, i == 0 ? 4 : 10)
                                .accessibilityAddTraits(.isHeader)
                        }
                        DayRow(day: day, share: CGFloat(day.count) / CGFloat(most), isSelected: day.id == model.dayID) { model.go(to: day.day) }
                            .id(day.id)
                    }
                }
                .padding(8)
            }
            .onChange(of: model.dayID, initial: true) { // 上の矢印で日付を変えた時も、一覧で見えるようにする
                withAnimation(HistoryModel.spring) { scroll.scrollTo(model.dayID) }
            }
        }
    }
}

private struct DayRow: View {
    let day: DayCount
    let share: CGFloat
    let isSelected: Bool
    let choose: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    Text(Timestamp.format(day.day, "d日")).fontWeight(.semibold)
                    Text(day.day.weekday).font(.callout)
                    Spacer(minLength: 2)
                    Text(day.count == 0 ? "−" : "\(day.count)件").font(.callout)
                        .foregroundStyle(isSelected ? .primary : .secondary)
                }
                .monospacedDigit().lineLimit(1)
                Capsule().fill(.quaternary).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { Capsule().fill(.tint).frame(width: $0.size.width * share) }
                    }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .foregroundStyle(day.count == 0 && !isSelected ? .secondary : .primary)
            .chosenDay(isSelected, hovering: hovering, radius: 9)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(.smooth(duration: 0.15)) { hovering = inside } }
        .accessibilityLabel("\(Timestamp.format(day.day, "M月d日"))、\(day.count == 0 ? "記録なし" : "\(day.count)件")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension Date {
    /// 和暦や英語の設定でも、いつも同じ1文字にする
    var weekday: String { ["日", "月", "火", "水", "木", "金", "土"][Calendar(identifier: .gregorian).component(.weekday, from: self) - 1] }
}

// MARK: - 棒

private struct DayGraph: View {
    let model: HistoryModel
    let listWidth: CGFloat
    /// なぞっている棒
    @State private var hovered: Int?
    @State private var wave = Wave()
    @FocusState private var isFocused: Bool

    private static let gap: CGFloat = 16

    var body: some View {
        let total = model.slots.reduce(0) { $0 + $1.events.count }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Timestamp.format(model.day, "M/d"))（\(model.day.weekday)）").font(.title3.bold())
                Spacer()
                Text(total == 0 ? "記録なし" : "\(total)件").foregroundStyle(.secondary)
            }
            .monospacedDigit().contentTransition(.numericText())
            Legend()
            GeometryReader { area in graph(area.size) }
        }
        .padding(.top, 12).padding(.bottom, 14)
        .padding(.horizontal, Self.gap)
        .onChange(of: model.dayID) { (hovered, wave.center) = (nil, nil) }
    }

    private func graph(_ size: CGSize) -> some View {
        let slots = model.slots, most = CGFloat(max(slots.map(\.events.count).max() ?? 0, 1))
        let step = slots.isEmpty ? 1 : min(26, size.height / CGFloat(slots.count)), reach = size.width * 0.58
        let shown = model.pinnedSlot.flatMap { pin in slots.firstIndex { $0.start == pin } } ?? hovered.flatMap { slots.indices.contains($0) && !slots[$0].events.isEmpty ? $0 : nil }
        // 1時間分が狭くて文字が入らない時は、時刻を飛ばし飛ばしに出す
        let every = max(1, Int((17 / (step * 6)).rounded(.up)))
        return ZStack(alignment: .topLeading) {
            ForEach(hours(slots).filter { $0.hour % every == 0 }, id: \.hour) { item in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(every == 1 ? "\(item.hour)時台" : "\(item.hour)時").fontWeight(.semibold)
                    if every == 1 { Text(item.count == 0 ? "−" : "\(item.count)件").foregroundStyle(.secondary) }
                }
                .font(.system(size: 13)).monospacedDigit().fixedSize()
                .padding(.top, every == 1 && step * 6 > 20 ? 2 : 0)
                .frame(width: size.width, height: step * 6, alignment: .topLeading)
                .overlay(alignment: .top) { Rectangle().fill(.primary.opacity(0.08)).frame(height: 1) }
                .offset(y: CGFloat(item.first) * step)
            }
            Bars(slots: slots, wave: wave, size: size, step: step, reach: reach, most: most, hovered: hovered, shown: shown) { model.pinnedSlot = $0 }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(.rect)
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): set(Int(point.y / step), slots, at: point.y)
            case .ended: set(nil, slots, at: nil)
            }
        }
        .onTapGesture(coordinateSpace: .local) { pin(Int($0.y / step), slots) }
        .focusable().focused($isFocused).focusEffectDisabled()
        .onKeyPress(.downArrow) { move(1, slots, step) }
        .onKeyPress(.upArrow) { move(-1, slots, step) }
        .onKeyPress(.return) { hovered.map { pin($0, slots) }; return .handled }
        .overlay(alignment: .topLeading) {
            if let shown {
                // 棒を隠さないよう、左側の日付の一覧にかかる位置に出す
                let width = max(250, size.width - reach + listWidth + Self.gap - 28)
                CardPlacement(target: (CGFloat(shown) + 0.5) * step, trailing: size.width - reach - 22, width: width) {
                    SlotCard(model: model, slot: slots[shown], isPinned: model.pinnedSlot != nil, room: size.height)
                    Pointer()
                }
                .allowsHitTesting(model.pinnedSlot != nil)
                .transition(.opacity.animation(.smooth(duration: 0.12)))
            }
        }
    }

    private func hours(_ slots: [TimeSlot]) -> [(hour: Int, first: Int, count: Int)] {
        stride(from: 0, to: slots.count, by: 60 / Timeline.step).map { i in
            (slots[i].start / 60, i, slots[i..<min(i + 60 / Timeline.step, slots.count)].reduce(0) { $0 + $1.events.count })
        }
    }

    private func set(_ index: Int?, _ slots: [TimeSlot], at y: CGFloat?) {
        if y != wave.center { withAnimation(.smooth(duration: 0.2)) { wave.center = y } }
        let next = index.flatMap { slots.indices.contains($0) ? $0 : nil }
        guard next != hovered else { return }
        withAnimation(.smooth(duration: 0.12)) { hovered = next }
    }

    private func pin(_ index: Int, _ slots: [TimeSlot]) {
        isFocused = true
        withAnimation(.smooth(duration: 0.15)) {
            model.pinnedSlot = slots.indices.contains(index) && !slots[index].events.isEmpty ? slots[index].start : nil
        }
    }

    private func move(_ by: Int, _ slots: [TimeSlot], _ step: CGFloat) -> KeyPress.Result {
        // 記録のある棒だけを順に選ぶ
        var i = (hovered ?? (by > 0 ? -1 : slots.count)) + by
        while slots.indices.contains(i), slots[i].events.isEmpty { i += by }
        if slots.indices.contains(i) { set(i, slots, at: (CGFloat(i) + 0.5) * step) }
        return .handled
    }
}

/// なぞっている高さ。動くたびに棒だけを描き直すよう、棒の画面だけが見る
@Observable private final class Wave {
    var center: CGFloat?
}

/// なぞった所の棒が波のように少し伸びて太くなる
private struct Bars: View {
    let slots: [TimeSlot]
    let wave: Wave
    let size: CGSize
    let step: CGFloat
    let reach: CGFloat
    let most: CGFloat
    let hovered: Int?
    let shown: Int?
    let pin: (Int) -> Void

    var body: some View {
        ForEach(Array(slots.enumerated()), id: \.element.id) { i, slot in
            let swell = swell(i), isEmpty = slot.events.isEmpty
            Bar(slot: slot)
                .frame(width: (isEmpty ? 5 : max(6, CGFloat(slot.events.count) / most * reach)) + swell * (isEmpty ? 4 : 10),
                       height: max(1.5, min(step - 1.5, isEmpty ? 2.5 : 5)) + swell * 2)
                .opacity(shown == nil || i == shown || i == hovered ? 1 : 0.45)
                .frame(width: size.width, height: step, alignment: .trailing)
                .offset(y: CGFloat(i) * step)
                .accessibilityElement()
                .accessibilityHidden(isEmpty)
                .accessibilityLabel("\(slot.label)、\(slot.events.count)件")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { pin(slot.start) }
        }
    }

    private func swell(_ i: Int) -> CGFloat {
        // 固定した棒は、なぞっていなくても伸びたまま
        i == shown && i != hovered ? 1 : wave.center.map { Timeline.swell(distance: (CGFloat(i) + 0.5) * step - $0, row: step) } ?? 0
    }
}

private struct Bar: View {
    let slot: TimeSlot

    var body: some View {
        RoundedRectangle(cornerRadius: 2).fill(slot.events.isEmpty ? AnyShapeStyle(.primary.opacity(0.25)) : AnyShapeStyle(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)))
    }

    private var stops: [Gradient.Stop] {
        var past = 0
        return slot.kinds.flatMap { item in
            let from = CGFloat(past) / CGFloat(slot.events.count)
            past += item.count
            return [Gradient.Stop(color: item.kind.color, location: from), Gradient.Stop(color: item.kind.color, location: CGFloat(past) / CGFloat(slot.events.count))]
        }
    }
}

private struct Legend: View {
    var body: some View {
        FlowLayout(spacing: 11, lineSpacing: 3) {
            ForEach(Timeline.kinds, id: \.self) { kind in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(kind.color).frame(width: 9, height: 9)
                    Text(kind.label)
                }
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}

// MARK: - 10分間の中身

private struct SlotCard: View {
    let model: HistoryModel
    let slot: TimeSlot
    let isPinned: Bool
    /// 出せる高さ
    let room: CGFloat

    /// なぞっている間は送れないので、見える分だけ並べる
    private static let peek = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(slot.label).font(.headline)
                Spacer(minLength: 4)
                Text("\(slot.events.count)件").font(.headline)
                if isPinned {
                    Button("閉じる", systemImage: "xmark") { withAnimation(.smooth(duration: 0.15)) { model.pinnedSlot = nil } }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            .monospacedDigit()
            FlowLayout(spacing: 11, lineSpacing: 4) {
                ForEach(slot.kinds, id: \.kind) { item in
                    Label("\(item.count)", systemImage: item.kind.symbol).labelStyle(Tight()).foregroundStyle(item.kind.color)
                        .accessibilityLabel("\(item.kind.label) \(item.count)件")
                }
            }
            .font(.callout).monospacedDigit()
            Divider()
            if isPinned {
                let height = max(80, min(300, room - 160))
                if slot.events.count > 30 { // 多い時は、見えている行だけを作る
                    ScrollView { LazyVStack(alignment: .leading, spacing: 5) { rows(slot.events.count) }.padding(.trailing, 4) }
                        .frame(height: height)
                } else {
                    ScrollView { lines(slot.events.count).padding(.trailing, 4) }
                        .frame(maxHeight: height)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                lines(limit)
            }
            if isPinned {
                Button { model.reveal(slot) } label: { Text("ツリーで表示").frame(maxWidth: .infinity) }
                    .prominent()
            } else {
                Text(slot.events.count > limit ? "ほか\(slot.events.count - limit)件　クリックですべて表示" : "クリックで固定").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Contrast.raised, in: .rect(cornerRadius: Contrast.radius(13)))
        .overlay { RoundedRectangle(cornerRadius: Contrast.radius(13)).strokeBorder(Contrast.shared.isOn ? AnyShapeStyle(Contrast.edge) : AnyShapeStyle(.primary.opacity(0.16))) }
        .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
    }

    private var limit: Int {
        // アプリの見出しも場所を取るので、行と一緒に数える
        var left = max(110, room - 170), count = 0
        for app in slot.apps {
            left -= 30
            for _ in app.events {
                left -= 24
                if left < 0 || count == Self.peek { return max(1, count) }
                count += 1
            }
        }
        return count
    }

    private func lines(_ most: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) { rows(most) }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rows(_ most: Int) -> some View {
        var left = most
        let shown = slot.apps.compactMap { app -> (name: String, count: Int, events: [HistoryEvent])? in
            guard left > 0 else { return nil }
            defer { left -= app.events.count }
            return (app.name, app.events.count, Array(app.events.prefix(left)))
        }
        return ForEach(Array(shown.enumerated()), id: \.offset) { _, app in
            HStack(spacing: 6) {
                Text(app.name).fontWeight(.semibold).lineLimit(1)
                Text("\(app.count)件").font(.callout).foregroundStyle(.secondary).fixedSize()
            }
            .padding(.top, 4)
            ForEach(Array(app.events.enumerated()), id: \.offset) { _, event in line(event) }
        }
    }

    private func line(_ event: HistoryEvent) -> some View {
        let text = event.kind == .appSwitch ? event.windowTitle : event.listed.title
        return HStack(spacing: 6) {
            Text(Timestamp.format(event.time, "HH:mm")).monospacedDigit().foregroundStyle(.secondary)
            if let route = event.route {
                // 行を増やさずに「どこから → どこへ」を添える。場所を空けるため、操作の名前は絵だけにする
                Image(systemName: event.kind.symbol).foregroundStyle(event.kind.color).accessibilityLabel(event.kind.label)
                Text(text.firstLine).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(route).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            } else {
                Label(event.kind.label, systemImage: event.kind.symbol).labelStyle(Tight()).foregroundStyle(event.kind.color).fixedSize()
                Text(text.trimmingCharacters(in: .whitespacesAndNewlines).firstLine).lineLimit(1).truncationMode(.tail)
            }
        }
        .font(.callout)
        .help(event.route == nil ? text : "\(text)\n\(event.listed.note)")
    }
}

/// 絵と文字の間を詰める
private struct Tight: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon; configuration.title }
    }
}

private struct Pointer: View {
    var body: some View {
        Triangle().fill(Contrast.raised)
            .overlay { Triangle().stroke(Contrast.shared.isOn ? AnyShapeStyle(Contrast.edge) : AnyShapeStyle(.primary.opacity(0.16))) }
            .frame(width: 7, height: 14)
    }

    private struct Triangle: Shape {
        func path(in rect: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: rect.minX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            }
        }
    }
}

/// 中身を棒の高さに合わせて置き、上下にはみ出さないように寄せる。
private struct CardPlacement: Layout {
    let target: CGFloat
    let trailing: CGFloat
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let height = min(subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil)).height, bounds.height)
        let top = max(0, min(bounds.height - height, target - height / 2))
        subviews[0].place(at: CGPoint(x: bounds.minX + trailing - width, y: bounds.minY + top), proposal: ProposedViewSize(width: width, height: height))
        let tip = max(top + 20, min(top + height - 20, target))
        subviews[1].place(at: CGPoint(x: bounds.minX + trailing - 1, y: bounds.minY + tip), anchor: .leading, proposal: .unspecified)
    }
}

/// 左から並べて、入らなければ次の行へ送る。
private struct FlowLayout: Layout {
    let spacing: CGFloat
    let lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity, frames = frames(width, subviews)
        return CGSize(width: width.isFinite ? width : frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .unspecified)
        }
    }

    private func frames(_ width: CGFloat, _ views: Subviews) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        return views.map { view in
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { (x, y, line) = (0, y + line + lineSpacing, 0) }
            defer { x += size.width + spacing; line = max(line, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}
