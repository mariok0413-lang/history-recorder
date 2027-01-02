import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class HistoryModel {
    let permissions = Permissions()
    private(set) var day = Date.now
    private(set) var rows: [TreeRow] = []
    private(set) var isLoaded = false
    private(set) var isRecording = false
    private(set) var errorMessage: String?
    /// 日付を進めたか戻したか（画面の流れる向き）
    private(set) var movingForward = true
    var showsGuide = false
    let options = RecordingOptions()
    let updater = Updater()
    let review = ReviewDesk()
    /// ツリーに出す物の絞り込み。日付を変えても続き、開き直すと「すべて」に戻る
    var filter = TreeFilter() {
        didSet { if isLoaded, filter != oldValue { rebuild(followNewest: false) } }
    }
    /// 見たい時間帯。終わりが始まりより前の間は、直してもらうまで前の時間帯のままにする
    var times = DayTimes() {
        didSet {
            guard !times.isReversed, times != appliedTimes else { return }
            appliedTimes = times
            focus = nil
            if isLoaded { rebuild(followNewest: false) }
        }
    }
    private(set) var appliedTimes = DayTimes()
    /// 今日の全部の時間から変えてあるか
    var isDateFiltered: Bool { times.isActive || canGoForward }
    /// 何分ごとに見出しを付けるか
    var interval = GroupInterval(rawValue: UserDefaults.standard.integer(forKey: intervalKey)) ?? .ten {
        didSet {
            guard interval != oldValue else { return }
            UserDefaults.standard.set(interval.rawValue, forKey: Self.intervalKey)
            expanded = [] // 見出しが変わるので、開け閉めは最初の形に戻す
            if isLoaded { rebuild(followNewest: false) }
        }
    }
    /// 表示中の日に記録のあるアプリ（絞り込みの候補）。選んだままの物は、その日に無くても外せるように残す
    private(set) var dayApps: Set<String> = []
    var appNames: [String] { dayApps.union(filter.apps).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    /// ツリー・タイムライン・カード・カレンダーのどれで見せるか。次に開いた時も同じにする
    var look = HistoryLook(rawValue: UserDefaults.standard.string(forKey: lookKey) ?? "") ?? .tree {
        didSet {
            guard look != oldValue else { return }
            UserDefaults.standard.set(look.rawValue, forKey: Self.lookKey)
            pinnedSlot = nil
            if look != .tree {
                if focus != nil { focus = nil; rebuild(followNewest: false) }
                loadDays()
            }
        }
    }
    /// タイムラインの日付の一覧と、表示中の日の棒
    private(set) var days: [DayCount] = []
    private(set) var slots: [TimeSlot] = []
    private(set) var cards: [HistoryCard] = []
    /// 今出ているカードの日付。読み終わるまでは前の日付のまま
    private(set) var cardsDay = ""
    /// カレンダーの下に並べる、表示中の日の記録
    private(set) var hours: [HourRecords] = []
    /// 今並んでいる記録の日付。読み終わるまでは前の日付のまま
    private(set) var hoursDay = ""
    /// 棒を押して、開いたままにしている時間
    var pinnedSlot: Int?
    /// ツリーで見せたい見出し
    var revealed: String?
    /// タイムラインの詳細から来た時に、ツリーをその10分間だけにしている時間（0時からの分）
    private(set) var focus: Int?
    private(set) var focusCount = 0
    var focusLabel: String { focus.map { TimeSlot(start: $0).label } ?? "" }

    @ObservationIgnored private var dayTally: Tally?
    @ObservationIgnored private var dayTurn = 0
    /// 今の絞り込みで数えた結果。記録が増えた時は、全部を数え直さずに足す
    @ObservationIgnored private var counted: (filter: TreeFilter, times: DayTimes, days: [DayCount], hours: ClosedRange<Int>)?
    @ObservationIgnored private let store = Store.standard
    @ObservationIgnored private let recorder: Recorder
    @ObservationIgnored private var events: [HistoryEvent] = []
    @ObservationIgnored private var roots: [TreeNode] = []
    @ObservationIgnored private var expanded: Set<String> = []
    @ObservationIgnored private var showsToday = true
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var started = false
    /// 記録のファイルを書き換える仕事。同時に動かさないよう、前の物が終わるのを待つ
    @ObservationIgnored private var cleaning: Task<Void, Never>?
    /// まとめて消している間に起きた操作。終わってから書く
    @ObservationIgnored private var held: [HistoryEvent] = []
    private(set) var isErasing = false
    /// 書いた記録の数。読んでいる間に増えたかを見るのに使う
    @ObservationIgnored private var written = 0

    static let spring = Animation.smooth(duration: 0.42, extraBounce: 0.04)
    private static let intervalKey = "groupMinutes"
    private static let lookKey = "historyLook"
    private static let guideKey = "didShowPermissionGuide"

    init() {
        recorder = Recorder(store: store, options: options)
        recorder.onEvent = { [weak self] in self?.recorded($0) }
    }

    var dayText: String { Timestamp.format(day, "yyyy/MM/dd") }
    var dayID: String { Timestamp.dayName(day) }
    var canGoForward: Bool { !Calendar.current.isDateInToday(day) }

    // MARK: - 起動

    var needsFirstGuide: Bool {
        Store.sampleRoot == nil && !UserDefaults.standard.bool(forKey: Self.guideKey)
    }

    func start() async {
        guard !started else { return }
        started = true
        do { try store.prepare() } catch { report(error) }
        load(day: .now)
        if look != .tree { loadDays() }
        if Store.sampleRoot != nil { return }

        if needsFirstGuide {
            showsGuide = true // 初回は、何を記録するかを見てもらってから始める
        } else {
            setRecording(true) // 許可が足りない時は、パネルの印から案内を開ける
        }
        var cleaned = ""
        while !Task.isCancelled {
            let today = Timestamp.dayName(.now)
            if cleaned != today { // 起動した時と、日付が変わった時
                cleaned = today
                review.refresh(store: store) // 古い記録を消す前に、使い始めた日を決める
                deleteOldLogs()
            }
            updater.checkIfDue()
            try? await Task.sleep(for: .seconds(1))
            if permissions.refresh() { recorder.permissionsChanged() }
        }
    }

    func finishGuide() {
        UserDefaults.standard.set(true, forKey: Self.guideKey)
        showsGuide = false
        setRecording(true)
    }

    // MARK: - 古い記録

    /// 設定で選んだ日数より前の記録を消す。「消さない」の時は何もしない。
    func deleteOldLogs() {
        guard options.retention != .forever, Store.sampleRoot == nil,
              let limit = Calendar.current.date(byAdding: .day, value: -options.retention.rawValue, to: .now) else { return }
        let store = store, previous = cleaning
        cleaning = Task {
            await previous?.value
            await Self.delete(store, before: limit)
            if day < limit { load(day: day) } // 消した日を見ていたら、表示も合わせる
            reloadDays()
        }
    }

    @concurrent private static func delete(_ store: Store, before day: Date) async { store.deleteLogs(before: day) }

    // MARK: - まとめて消す

    func tally() async -> Tally { await Self.tally(store) }

    /// 条件と期間に当てはまる記録を消す。消した件数を返す（消しきれなかった時は nil）。
    func erase(_ filter: TreeFilter, in span: TimeSpan) async -> Int? {
        guard !isErasing else { return nil }
        isErasing = true
        let store = store, previous = cleaning
        let work = Task { () -> Int? in
            await previous?.value
            return await Self.erase(store, filter, span)
        }
        cleaning = Task { _ = await work.value }
        let count = await work.value
        isErasing = false
        for event in held { recorded(event) }
        held = []
        load(day: day)
        reloadDays()
        return count
    }

    @concurrent private static func tally(_ store: Store) async -> Tally { store.tally() }
    @concurrent private static func erase(_ store: Store, _ filter: TreeFilter, _ span: TimeSpan) async -> Int? {
        try? store.erase(filter, in: span, before: .now)
    }

    // MARK: - 記録

    func setRecording(_ on: Bool) {
        on ? recorder.start() : recorder.stop()
        withAnimation(.smooth(duration: 0.3)) { isRecording = recorder.isRecording }
    }

    private func recorded(_ event: HistoryEvent) {
        if isErasing { return held.append(event) }
        do {
            try store.append(event)
            written += 1
            count(event)
            if errorMessage != nil { withAnimation(Self.spring) { errorMessage = nil } }
        } catch {
            report(error)
        }
        // 今日を開いたまま日付が変わったら、新しい日へ移る
        if showsToday, !Calendar.current.isDate(event.time, inSameDayAs: day), event.time > day {
            show(day: event.time, forward: true)
            return
        }
        let isShown = Calendar.current.isDate(event.time, inSameDayAs: day) && isLoaded
        if isShown { events.append(event) }
        guard isShown || look != .tree, refresh == nil else { return }
        refresh = Task {
            try? await Task.sleep(for: .milliseconds(350)) // 続けて起きた操作はまとめて反映する
            refresh = nil
            guard isLoaded else { return }
            rebuild(followNewest: true)
        }
    }

    private func report(_ error: any Error) {
        withAnimation(Self.spring) { errorMessage = "記録を保存できません：\(error.localizedDescription)" }
    }

    // MARK: - 表示

    func moveDay(by days: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: days, to: day) else { return }
        guard days < 0 || canGoForward else { return }
        show(day: next, forward: days > 0)
    }

    func go(to next: Date) {
        guard !Calendar.current.isDate(next, inSameDayAs: day), next <= .now else { return }
        show(day: next, forward: next > day)
    }

    /// 日時の絞り込みをやめて、今日の全部に戻る
    func resetDate() {
        times = DayTimes()
        go(to: .now)
    }

    private func show(day next: Date, forward: Bool) {
        movingForward = forward
        pinnedSlot = nil
        focus = nil
        withAnimation(Self.spring) {
            isLoaded = false
            rows = []
            day = next
        }
        load(day: next)
    }

    private func load(day target: Date) {
        showsToday = Calendar.current.isDateInToday(target)
        loading?.cancel()
        let store = store
        loading = Task {
            var loaded: [HistoryEvent], before: Int
            // 読んでいる間に増えた分も拾えるよう、増えなくなるまで読み直す（画面は止めない）
            repeat {
                before = written
                loaded = await Self.read(store, target)
                guard !Task.isCancelled else { return }
            } while before != written
            events = loaded
            expanded = []
            withAnimation(Self.spring) { isLoaded = true }
            rebuild(followNewest: false)
        }
    }

    @concurrent private static func read(_ store: Store, _ day: Date) async -> [HistoryEvent] { store.load(day: day) }

    private func rebuild(followNewest: Bool) {
        let previous = roots.first
        dayApps = Set(events.filter { !$0.isBackgroundSwitch }.map(\.appName).filter { !$0.isEmpty })
        if let focus {
            // 詳細に出ていた物と同じ中身を、全部開いて見せる
            let known = followNewest ? TreeBuilder.branches(roots) : []
            let shown = focusSpan(focus)
            roots = TreeBuilder.build(events, filter: filter, in: shown, every: .ten, everySwitch: true)
            focusCount = events.count { !$0.isBackgroundSwitch && filter.accepts($0) && shown.contains($0.time) }
            expanded.formUnion(TreeBuilder.branches(roots).subtracting(known))
            withAnimation(Self.spring) { rows = TreeBuilder.rows(roots, expanded: expanded) }
            return rebuildTimeline()
        }
        roots = TreeBuilder.build(events, filter: filter, in: appliedTimes.span(on: day), every: interval)
        // 一番新しい時刻は開いておく。前の時刻を閉じていた人には、勝手に開いて見せない。
        if let newest = roots.first {
            let follow = !followNewest || previous.map { expanded.contains($0.id) } ?? true
            if follow, previous?.id != newest.id || !followNewest {
                expanded.insert(newest.id)
            }
            if expanded.contains(newest.id) {
                let known = Set(followNewest && previous?.id == newest.id ? previous!.children.map(\.id) : [])
                expanded.formUnion(newest.children.map(\.id).filter { !known.contains($0) })
            }
        }
        withAnimation(Self.spring) { rows = TreeBuilder.rows(roots, expanded: expanded) }
        rebuildTimeline()
    }

    func toggle(_ row: TreeRow) {
        guard row.isExpandable else { return }
        if expanded.remove(row.id) == nil { expanded.formUnion(TreeBuilder.opening(row.id, in: roots)) }
        withAnimation(Self.spring) { rows = TreeBuilder.rows(roots, expanded: expanded) }
    }

    // MARK: - タイムライン

    /// 日付の一覧のための集計。タイムラインを初めて開いた時に読み、後は記録のたびに足す
    private func loadDays() {
        guard dayTally == nil else { return rebuildTimeline() }
        let store = store, turn = dayTurn
        Task {
            var loaded: Tally, before: Int
            repeat {
                before = written
                loaded = await Self.tally(store)
            } while before != written
            guard turn == dayTurn else { return } // 読んでいる間に記録が消された。新しい方の集計に任せる
            dayTally = loaded
            counted = nil
            rebuildTimeline()
        }
    }

    private func reloadDays() {
        dayTally = nil
        counted = nil
        dayTurn += 1
        if look != .tree { loadDays() }
    }

    private func count(_ event: HistoryEvent) {
        guard dayTally != nil else { return }
        dayTally?.add(event)
        guard var now = counted, !event.isBackgroundSwitch else { return }
        let day = Calendar.current.startOfDay(for: event.time), minutes = DayTimes.minutes(event.time)
        let accepted = now.filter.accepts(event) && now.times.contains(minutes: minutes)
        if let i = now.days.firstIndex(where: { $0.day == day }) {
            now.days[i].count += accepted ? 1 : 0
        } else {
            now.days.append(DayCount(day: day, id: Timestamp.dayName(day), count: accepted ? 1 : 0))
        }
        // 初めての記録の時は、仮の時間の範囲を使っているので数え直す
        counted = now.days.count == 1 ? nil : now
        counted?.hours = min(now.hours.lowerBound, minutes / 60)...max(now.hours.upperBound, minutes / 60)
    }

    private func rebuildTimeline() {
        guard look != .tree, let dayTally else { return }
        if counted == nil || counted!.filter != filter || counted!.times != appliedTimes {
            counted = (filter, appliedTimes, dayTally.days(filter, times: appliedTimes), dayTally.hours ?? 9...18)
        }
        guard let counted else { return }
        // 今日と表示中の日は、記録がなくても選べるように並べる
        var list = counted.days
        for extra in [Date.now, day].map(Calendar.current.startOfDay) where !list.contains(where: { $0.day == extra }) {
            list.append(DayCount(day: extra, id: Timestamp.dayName(extra), count: 0))
        }
        list.sort { $0.day > $1.day }
        withAnimation(Self.spring) {
            days = list
            // 読んでいる途中は、前の日の棒を残しておく（一度消えてちらつかないようにするため）
            if isLoaded {
                let span = appliedTimes.span(on: day)
                if look == .timeline { slots = Timeline.slots(events, filter: filter, in: span, hours: counted.hours) }
                if look == .cards {
                    cards = Cards.build(events, filter: filter, in: span)
                    cardsDay = dayID
                }
                if look == .calendar {
                    hours = CalendarMonth.hours(events, filter: filter, in: span)
                    hoursDay = dayID
                }
            }
        }
        if let pinnedSlot, slots.first(where: { $0.start == pinnedSlot })?.events.isEmpty != false { self.pinnedSlot = nil }
    }

    /// タイムラインの詳細に出ている記録だけを、ツリーで全部開いて見せる
    func reveal(_ slot: TimeSlot) {
        guard !slot.events.isEmpty else { return }
        // 先に中身を入れ替える。切り替えと同時に変えると、前のツリーが残って見えることがあるため
        focus = slot.start
        expanded = []
        rebuild(followNewest: false)
        withAnimation(Self.spring) { look = .tree }
    }

    /// 10分間だけの表示をやめて、その日の全部に戻る。見ていた時刻が見える所まで送る
    func showAll() {
        guard let start = focus else { return }
        focus = nil
        expanded = []
        let time = events.filter { !$0.isBackgroundSwitch && filter.accepts($0) && focusSpan(start).contains($0.time) }.map(\.time).max()
        rebuild(followNewest: false)
        guard let time else { return }
        let id = "m\(interval.heading(time).start)"
        expanded.formUnion(TreeBuilder.opening(id, in: roots))
        withAnimation(Self.spring) { rows = TreeBuilder.rows(roots, expanded: expanded) }
        revealed = id
    }

    /// その10分間と、日時の絞り込みの両方に入る時間
    private func focusSpan(_ start: Int) -> TimeSpan {
        DayTimes(from: max(start, appliedTimes.from), until: min(start + Timeline.step - 1, appliedTimes.until)).span(on: day)
    }

    func imageURL(_ name: String) -> URL? { store.imageURL(name) }

    func openFolder() {
        try? store.prepare()
        NSWorkspace.shared.open(store.root)
    }
}
