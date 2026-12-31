import SwiftUI

/// 上のタブで日付を選び、その日の操作をカードで見る。
struct HistoryCardsView: View {
    let model: HistoryModel
    @State private var opened: Set<Int> = []
    @State private var swipe = SwipeWatcher()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            DayTabs(model: model)
            Divider().opacity(0.5)
            ZStack {
                Color.clear
                if model.cards.isEmpty {
                    if model.isLoaded { NoRecords(model: model) }
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 9, alignment: .top)], spacing: 9) {
                            ForEach(model.cards) { card in
                                CardView(card: card, isOpen: opened.contains(card.id), imageURL: model.imageURL) {
                                    withAnimation(HistoryModel.spring) { opened.formSymmetricDifference([card.id]) }
                                }
                            }
                        }
                        .padding(12)
                    }
                    .id(model.cardsDay) // 日付を変えたら、一番上から見せる
                    .transition(slide)
                }
            }
            .clipped()
            .contentShape(.rect)
            .onHover { swipe.isOn = $0 }
            .onDisappear { swipe.isOn = false }
        }
        .onChange(of: model.dayID) { opened = [] }
        .onAppear {
            swipe.onSwipe = { [model] step in
                guard let now = model.days.firstIndex(where: { $0.id == model.dayID }), model.days.indices.contains(now + step) else { return }
                model.go(to: model.days[now + step].day)
            }
        }
    }

    /// 選んだタブのある側から入ってくる（新しい日付は左、前の日付は右）
    private var slide: AnyTransition {
        if reduceMotion { return .opacity }
        let side: CGFloat = model.movingForward ? -1 : 1
        return .asymmetric(insertion: .offset(x: 60 * side).combined(with: .opacity), removal: .opacity)
    }
}

/// カードの上での、2本指の左右スワイプを見る。縦に送る動きには触らない。
@MainActor
private final class SwipeWatcher {
    var onSwipe: (Int) -> Void = { _ in }
    private var monitor: Any?
    private var swipe = DaySwipe()

    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            if isOn {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    MainActor.assumeIsolated { self?.take(event) == true } ? nil : event
                }
            } else if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }

    /// 横のスワイプとして受け取ったら true
    private func take(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas else { return false }
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) { swipe.begin() }
        // 指を離した後の勢いでは、日付を変えない
        guard event.momentumPhase.isEmpty else { return swipe.isSideways == true }
        if let step = swipe.move(x: event.scrollingDeltaX, y: event.scrollingDeltaY) { onSwipe(step) }
        return swipe.isSideways == true
    }
}

// MARK: - 日付のタブ

private struct DayTabs: View {
    let model: HistoryModel
    @State private var wheel = SidewaysWheel()

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 4) {
                    ForEach(model.days) { day in
                        DayTab(day: day, isSelected: day.id == model.dayID) { model.go(to: day.day) }.id(day.id)
                    }
                }
                .padding(.horizontal, 12)
            }
            .scrollIndicators(.hidden)
            .frame(height: 58)
            .onChange(of: model.dayID, initial: true) { withAnimation(HistoryModel.spring) { scroll.scrollTo(model.dayID, anchor: .center) } }
            .onChange(of: model.days.isEmpty) { scroll.scrollTo(model.dayID, anchor: .center) }
        }
        .onHover { wheel.isOn = $0 }
        .onDisappear { wheel.isOn = false }
        .accessibilityLabel("日付")
    }
}

/// 普通のマウスのホイール（縦だけ）でも、横に並んだタブを送れるようにする。
@MainActor
private final class SidewaysWheel {
    private var monitor: Any?

    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            if isOn {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
                    guard !event.hasPreciseScrollingDeltas, event.scrollingDeltaX == 0, let copy = event.cgEvent?.copy() else { return event }
                    for (vertical, sideways) in [(CGEventField.scrollWheelEventDeltaAxis1, CGEventField.scrollWheelEventDeltaAxis2),
                                                 (.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2),
                                                 (.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2)] {
                        copy.setIntegerValueField(sideways, value: copy.getIntegerValueField(vertical))
                        copy.setIntegerValueField(vertical, value: 0)
                    }
                    return NSEvent(cgEvent: copy) ?? event
                }
            } else if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}

private struct DayTab: View {
    let day: DayCount
    let isSelected: Bool
    let choose: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(Timestamp.format(day.day, "M/d")).fontWeight(.semibold)
                    Text(day.day.weekday).font(.caption)
                }
                Text(day.count == 0 ? "−" : "\(day.count)件").font(.caption).foregroundStyle(isSelected ? .primary : .secondary)
            }
            .monospacedDigit().fixedSize()
            .padding(.horizontal, 9).padding(.vertical, 5)
            .frame(minWidth: 62)
            .chosenDay(isSelected, hovering: hovering, radius: 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(.smooth(duration: 0.15)) { hovering = inside } }
        .accessibilityLabel("\(Timestamp.format(day.day, "M月d日"))、\(day.count == 0 ? "記録なし" : "\(day.count)件")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - カード

private struct CardView: View {
    let card: HistoryCard
    let isOpen: Bool
    let imageURL: (String) -> URL?
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if card.kind == .appSwitch {
                front
            } else {
                // 開いた後の詳細は、文を選んだり画像を拡大したりするので、押しても閉じない
                Button(action: toggle) { front.background(.primary.opacity(hovering ? 0.06 : 0)).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .onHover { inside in withAnimation(.smooth(duration: 0.15)) { hovering = inside } }
                    .help(isOpen ? "詳細を閉じる" : "詳細を表示")
                    .accessibilityValue(isOpen ? "開いています" : "閉じています")
            }
            if isOpen {
                VStack(alignment: .leading, spacing: 10) {
                    Divider()
                    ForEach(Array(card.events.enumerated()), id: \.offset) { _, event in
                        MemberView(event: event, showsKind: true, window: event.windowTitle, imageURL: event.imageFile.flatMap(imageURL))
                    }
                }
                .font(.callout)
                .padding(.horizontal, 13).padding(.bottom, 11)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.primary.opacity(0.055), radius: 14, edge: Contrast.frame)
        .clipShape(.rect(cornerRadius: Contrast.radius(14)))
    }

    /// いつも見えている所。どこを押しても開閉する
    private var front: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if !card.text.isEmpty { Text(card.text).font(.system(size: 15, weight: .semibold)).lineLimit(3).help(card.text) }
            HStack(spacing: 6) {
                SpotView(spot: card.from)
                if !card.to.isEmpty {
                    Image(systemName: "arrow.right").font(.system(size: 17, weight: .medium)).foregroundStyle(card.kind.color).accessibilityLabel("から")
                    let places = card.to, shown = places.count > 4 && !isOpen ? 3 : places.count
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(places.prefix(shown), id: \.self) { SpotView(spot: $0) }
                        if shown < places.count { Text("ほか\(places.count - shown)か所").font(.callout).foregroundStyle(.secondary).padding(.leading, 9) }
                    }
                }
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: card.kind.symbol).foregroundStyle(card.kind.color)
            Text(card.label).fontWeight(.semibold).foregroundStyle(card.kind.color).lineLimit(1)
            if !card.isCarried, card.events.count > 1 { Text("\(card.events.count)件").foregroundStyle(.secondary) }
            Spacer(minLength: 4)
            Text(card.time).foregroundStyle(.secondary).fixedSize()
            if card.kind != .appSwitch {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 22, height: 22).background(.primary.opacity(0.08), in: .circle)
            }
        }
        .monospacedDigit()
    }
}

/// 元のアプリや先のアプリ
private struct SpotView: View {
    let spot: HistoryCard.Spot

    private static let tints: [Color] = [.blue, .orange, .teal, .indigo, .pink, .green]

    var body: some View {
        let tint = Self.tints[Cards.tint(spot.app)]
        HStack(spacing: 9) {
            Text(spot.app.prefix(1).uppercased()).font(.system(size: 15, weight: .bold)).foregroundStyle(tint)
                .frame(width: 30, height: 30).background(tint.opacity(0.17), in: .rect(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(spot.app).fontWeight(.semibold)
                if !spot.detail.isEmpty { Text(spot.detail).font(.callout).foregroundStyle(.secondary) }
            }
            .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .surface(Color(nsColor: .windowBackgroundColor).opacity(0.75), radius: 10)
        .help(spot.detail.isEmpty ? spot.app : "\(spot.app)　\(spot.detail)")
        .accessibilityElement(children: .combine)
    }
}
