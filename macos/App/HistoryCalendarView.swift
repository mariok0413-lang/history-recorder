import SwiftUI

/// 上のカレンダーで日付を選び、下でその日の記録を見る。境目をドラッグすると、上下の広さを変えられる
struct HistoryCalendarView: View {
    let model: HistoryModel
    @State private var month = CalendarMonth.start(of: .now)
    @State private var goesForward = true
    /// カレンダーの高さ。0は最初の高さ
    @AppStorage("calendarHeight") private var chosen = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { area in
            let height = CalendarMonth.height(chosen, in: area.size.height)
            VStack(spacing: 0) {
                calendar.frame(height: height)
                Divider().opacity(0.5)
                DayRecords(model: model).frame(maxHeight: .infinity)
            }
            .overlay(alignment: .top) {
                RowHandle(height: height) { chosen = $0.map { CalendarMonth.height($0, in: area.size.height) } ?? 0 }
                    .offset(y: height - 6)
            }
        }
        .onChange(of: model.dayID, initial: true) { show(CalendarMonth.start(of: model.day)) } // 上の矢印で日付を変えた時も、その月を出す
    }

    private var calendar: some View {
        let shown = CalendarMonth(of: month, model.days), range = CalendarMonth.range(model.days)
        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                Button("前の月", systemImage: "chevron.left") { show(CalendarMonth.move(month, by: -1)) }.disabled(month <= range.lowerBound)
                Text(Timestamp.format(month, "yyyy年M月")).font(.headline).contentTransition(.numericText())
                Button("次の月", systemImage: "chevron.right") { show(CalendarMonth.move(month, by: 1)) }.disabled(month >= range.upperBound)
                Text("\(shown.total)件").foregroundStyle(.secondary)
                Spacer()
                Button("今日") { model.go(to: .now); show(range.upperBound) }.labelStyle(.titleOnly)
            }
            .monospacedDigit().labelStyle(.iconOnly).buttonStyle(.borderless)
            HStack(spacing: 4) {
                ForEach(Array(CalendarMonth.weekdays.enumerated()), id: \.offset) { n, name in
                    Text(name).font(.caption).foregroundStyle(Self.color(n) ?? .secondary).frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            MonthGrid(month: shown, selected: model.dayID) { model.go(to: $0) }
                .id(month)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(x: goesForward ? 60 : -60).combined(with: .opacity), removal: .opacity))
        }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 10)
        .clipped()
    }

    private func show(_ next: Date) {
        guard next != month else { return }
        goesForward = next > month
        withAnimation(HistoryModel.spring) { month = next }
    }

    /// 日曜と土曜の色
    static func color(_ weekday: Int) -> Color? { Contrast.shared.isOn ? nil : weekday == 0 ? .pink : weekday == 6 ? .blue : nil }
}

private struct MonthGrid: View {
    let month: CalendarMonth
    let selected: String
    let choose: (Date) -> Void

    var body: some View {
        GeometryReader { area in
            let gap = 4.0, weeks = Double(month.weeks)
            let size = CGSize(width: max(1, (area.size.width - gap * 6) / 7), height: max(1, (area.size.height - gap * (weeks - 1)) / weeks))
            ForEach(month.days) { day in
                let at = month.blanks + day.number - 1
                DayCell(day: day, weekday: at % 7, size: size, isSelected: Timestamp.dayName(day.day) == selected) { choose(day.day) }
                    .frame(width: size.width, height: size.height)
                    .offset(x: Double(at % 7) * (size.width + gap), y: Double(at / 7) * (size.height + gap))
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("カレンダー")
    }
}

private struct DayCell: View {
    let day: CalendarDay
    let weekday: Int
    let size: CGSize
    let isSelected: Bool
    let choose: () -> Void
    @State private var hovering = false

    private var isToday: Bool { Calendar.current.isDateInToday(day.day) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Contrast.radius(9)) }

    var body: some View {
        Button(action: choose) {
            // 低くした時は、日付と件数を横に並べる
            let layout = size.height < 34 ? AnyLayout(HStackLayout(spacing: 3)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                Text("\(day.number)").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isToday ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(numberColor))
                    .padding(.horizontal, isToday ? 6 : 0)
                    .background { if isToday { Capsule().fill(Contrast.danger) } }
                Text(day.count == 0 ? "−" : size.height < 34 ? "\(day.count)" : "\(day.count)件").font(.system(size: 11))
                    .foregroundStyle(.primary)
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 2)
            .frame(width: size.width, height: size.height)
            .background { shape.fill(.tint.opacity(Double(day.level) * (Contrast.shared.isOn ? 0.07 : 0.11))) }
            .overlay { shape.strokeBorder(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(hovering ? 0.35 : 0)), lineWidth: isSelected ? 2 : 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!day.canChoose)
        .onHover { inside in withAnimation(.smooth(duration: 0.15)) { hovering = inside && day.canChoose } }
        .accessibilityLabel("\(Timestamp.format(day.day, "M月d日"))、\(day.count == 0 ? "記録なし" : "\(day.count)件")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// 選べない日は、ボタンの方で薄くなる
    private var numberColor: Color { day.canChoose ? HistoryCalendarView.color(weekday) ?? .primary : .primary }
}

/// カレンダーと記録の間。ドラッグで上下の広さを変え、ダブルクリックで元に戻す
private struct RowHandle: View {
    let height: CGFloat
    let set: (CGFloat?) -> Void
    @State private var start: CGFloat?
    @State private var isActive = false

    var body: some View {
        Color.clear
            .frame(height: 12)
            .overlay { Capsule().fill(.tint).frame(width: 56, height: 4).opacity(isActive || start != nil ? 0.9 : 0) }
            .overlay { Capsule().fill(.secondary).frame(width: 36, height: 3).opacity(isActive || start != nil ? 0 : 0.45) }
            .contentShape(.rect)
            .onHover { inside in withAnimation(.smooth(duration: 0.18)) { isActive = inside } }
            .pointerStyle(.rowResize)
            .gesture(TapGesture(count: 2).onEnded { set(nil) })
            .simultaneousGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged {
                    if start == nil { start = height }
                    set(start! + $0.translation.height)
                }
                .onEnded { _ in start = nil })
            .help("ドラッグで高さを変更、ダブルクリックで元の高さに戻す")
            .accessibilityElement()
            .accessibilityLabel("カレンダーの高さ")
            .accessibilityValue("\(Int(height))")
            .accessibilityAdjustableAction { set(height + ($0 == .increment ? 20 : -20)) }
    }
}

// MARK: - その日の記録

private struct DayRecords: View {
    let model: HistoryModel
    @State private var opened: Set<Int> = []

    var body: some View {
        let total = model.hours.reduce(0) { $0 + $1.items.count }
        VStack(spacing: 0) {
            HStack {
                Text("\(Timestamp.format(model.day, "M月d日"))（\(model.day.weekday)）").fontWeight(.semibold)
                Spacer()
                Text(total == 0 ? "記録なし" : "\(total)件").foregroundStyle(.secondary)
            }
            .monospacedDigit().contentTransition(.numericText())
            .padding(.horizontal, 18).padding(.top, 11).padding(.bottom, 5)
            ZStack {
                Color.clear
                if model.hours.isEmpty {
                    if model.isLoaded { NoRecords(model: model) }
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(model.hours) { hour in
                                Text("\(hour.hour)時台").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                                    .padding(.horizontal, 6).padding(.top, 8).padding(.bottom, 2)
                                    .accessibilityAddTraits(.isHeader)
                                ForEach(hour.items) { item in
                                    RecordRow(event: item.event, isOpen: opened.contains(item.id), imageURL: item.event.imageFile.flatMap(model.imageURL)) {
                                        withAnimation(HistoryModel.spring) { opened.formSymmetricDifference([item.id]) }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 12).padding(.bottom, 16)
                    }
                    .id(model.hoursDay) // 日付を変えたら、一番上から見せる
                    .transition(.opacity)
                }
            }
            .clipped()
        }
        .onChange(of: model.dayID) { opened = [] }
    }
}

private struct RecordRow: View {
    let event: HistoryEvent
    let isOpen: Bool
    let imageURL: URL?
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        let text = event.kind == .appSwitch ? event.windowTitle : event.listed.title
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines).firstLine
        VStack(alignment: .leading, spacing: 4) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Image(systemName: event.kind.symbol).font(.system(size: 14)).foregroundStyle(event.kind.color)
                        .frame(width: 30, height: 30).background(event.kind.color.opacity(0.15), in: .circle)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title.isEmpty ? event.appName : title).fontWeight(.medium)
                        Text("\(event.kind.label)　\(event.route ?? event.appName)").font(.callout).foregroundStyle(.secondary)
                    }
                    .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(Timestamp.format(event.time, "HH:mm")).font(.callout).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(6)
                .background(.primary.opacity(hovering ? 0.06 : 0), in: .rect(cornerRadius: Contrast.radius(9)))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { inside in withAnimation(.smooth(duration: 0.15)) { hovering = inside } }
            .help(isOpen ? "詳細を閉じる" : "詳細を表示")
            .accessibilityValue(isOpen ? "開いています" : "閉じています")
            if isOpen {
                MemberView(event: event, showsKind: false, window: event.windowTitle, imageURL: imageURL)
                    .font(.callout)
                    .padding(.leading, 46).padding(.trailing, 8).padding(.bottom, 8)
                    .transition(.opacity)
            }
        }
    }
}
