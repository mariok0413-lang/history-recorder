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
    /// ボタン以外の場所のクリックも残すか
    var recordsAllClicks = false {
        didSet { recorder.recordsAllClicks = recordsAllClicks }
    }

    @ObservationIgnored private let store = Store.standard
    @ObservationIgnored private let recorder: Recorder
    @ObservationIgnored private var events: [HistoryEvent] = []
    @ObservationIgnored private var roots: [TreeNode] = []
    @ObservationIgnored private var expanded: Set<String> = []
    @ObservationIgnored private var showsToday = true
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var started = false

    static let spring = Animation.smooth(duration: 0.42, extraBounce: 0.04)
    private static let guideKey = "didShowPermissionGuide"

    init() {
        recorder = Recorder(store: store)
        recordsAllClicks = recorder.recordsAllClicks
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
        if Store.sampleRoot != nil { return }

        if needsFirstGuide {
            showsGuide = true // 初回は、何を記録するかを見てもらってから始める
        } else {
            setRecording(true) // 許可が足りない時は、パネルの印から案内を開ける
        }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            if permissions.refresh() { recorder.permissionsChanged() }
        }
    }

    func finishGuide() {
        UserDefaults.standard.set(true, forKey: Self.guideKey)
        showsGuide = false
        setRecording(true)
    }

    // MARK: - 記録

    func setRecording(_ on: Bool) {
        on ? recorder.start() : recorder.stop()
        withAnimation(.smooth(duration: 0.3)) { isRecording = recorder.isRecording }
    }

    private func recorded(_ event: HistoryEvent) {
        do {
            try store.append(event)
            if errorMessage != nil { withAnimation(Self.spring) { errorMessage = nil } }
        } catch {
            report(error)
        }
        // 今日を開いたまま日付が変わったら、新しい日へ移る
        if showsToday, !Calendar.current.isDate(event.time, inSameDayAs: day), event.time > day {
            show(day: event.time, forward: true)
            return
        }
        guard Calendar.current.isDate(event.time, inSameDayAs: day), isLoaded else { return }
        events.append(event)
        guard refresh == nil else { return }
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

    private func show(day next: Date, forward: Bool) {
        movingForward = forward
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
            let loaded = await Self.read(store, target)
            guard !Task.isCancelled else { return }
            // 読んでいる間に増えた分も拾う
            events = showsToday ? store.load(day: target) : loaded
            expanded = []
            withAnimation(Self.spring) { isLoaded = true }
            rebuild(followNewest: false)
        }
    }

    @concurrent private static func read(_ store: Store, _ day: Date) async -> [HistoryEvent] { store.load(day: day) }

    private func rebuild(followNewest: Bool) {
        let previous = roots.first
        roots = TreeBuilder.build(events)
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
    }

    func toggle(_ row: TreeRow) {
        guard row.isExpandable else { return }
        if expanded.remove(row.id) == nil { expanded.insert(row.id) }
        withAnimation(Self.spring) { rows = TreeBuilder.rows(roots, expanded: expanded) }
    }

    func imageURL(_ name: String) -> URL? { store.imageURL(name) }

    func openFolder() {
        try? store.prepare()
        NSWorkspace.shared.open(store.root)
    }
}
