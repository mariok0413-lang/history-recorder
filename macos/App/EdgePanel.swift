import AppKit
import Observation
import SwiftUI

/// 画面の端にマウスを当てると滑り出て、離れると引っ込むパネル。
/// 前面のアプリを切り替えずに見られるよう、アクティブにならないウィンドウを使う。
@MainActor @Observable
final class EdgePanelController {
    var side: EdgeSide {
        didSet {
            UserDefaults.standard.set(side.rawValue, forKey: Self.key)
            cancelOpening()
        }
    }
    /// アイコンやショートカットキーで開いた時に出す場所
    var position: PanelPosition {
        didSet {
            guard position != oldValue else { return }
            UserDefaults.standard.set(position.rawValue, forKey: Self.positionKey)
            moveToPosition()
        }
    }
    /// パネルの明るさ
    var theme = UserDefaults.standard.string(forKey: themeKey).flatMap(AppTheme.init) ?? .system {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: Self.themeKey)
            panel?.appearance = theme.appearance
            Contrast.shared.isOn = theme == .contrast
        }
    }
    var delay: EdgeDelay {
        didSet {
            UserDefaults.standard.set(delay.rawValue, forKey: Self.delayKey)
            cancelOpening()
        }
    }
    var hotKey: HotKeyChoice {
        didSet {
            UserDefaults.standard.set(hotKey.rawValue, forKey: Self.hotKeyKey)
            registerHotKey()
        }
    }
    /// 選んだ組み合わせを、ほかのアプリが先に使っている
    private(set) var hotKeyFailed = false
    private(set) var isOpen = false
    /// 今、メニューバーから下へ出しているか（画面の端から出している時は false）
    private(set) var dropsDown = false
    /// メニューバーのアイコンの場所
    @ObservationIgnored var iconFrame: () -> CGRect? = { nil }
    /// 固定中は、外を押しても、マウスが離れても引っ込めない
    var isPinned = false
    /// 記録の代わりに、パネルの中で開いている画面
    enum Page { case settings, review }
    var page: Page?
    /// パネルの幅。中身が横にはみ出さないよう、開いている枝に合わせて広げる
    private(set) var width = EdgeGeometry.minWidth

    /// 縁をドラッグして決めた幅。決めていない間は、中身に合わせて自動で変える
    private(set) var chosenWidth: CGFloat? = {
        let saved = UserDefaults.standard.double(forKey: widthKey)
        return saved > 0 ? saved : nil
    }()

    static let slide = Animation.spring(duration: 0.5, bounce: 0.16)
    private static let key = "edgePanelSide"
    private static let positionKey = "panelPosition"
    static let themeKey = "theme"
    private static let delayKey = "edgePanelDelay"
    private static let widthKey = "panelWidth"
    private static let hotKeyKey = "panelHotKey"

    #if DEBUG
    static let staysOpen = ProcessInfo.processInfo.environment["HISTORY_RECORDER_SHOW_EDGE"] != nil
    #endif

    @ObservationIgnored private let model: HistoryModel
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var screen: NSScreen?
    /// メニューバーから出している時の、右の縁。出している間は動かさない
    @ObservationIgnored private var dropRight: CGFloat?
    /// アイコンを押したことが「外を押した」とも数えられた時に、閉じてすぐ開き直さないための時刻
    @ObservationIgnored private var closedByClick = Date.distantPast
    /// 縁をつかんでいる間の、マウスと縁のずれ
    @ObservationIgnored private var grab: CGFloat?
    @ObservationIgnored private var rowWidths = RowWidths()
    /// 端から出した時だけ、マウスが離れたら引っ込める
    @ObservationIgnored private var openedByEdge = false
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var closing: Task<Void, Never>?

    init(model: HistoryModel) {
        self.model = model
        side = UserDefaults.standard.string(forKey: Self.key).flatMap(EdgeSide.init) ?? .right
        position = UserDefaults.standard.string(forKey: Self.positionKey).flatMap(PanelPosition.init) ?? .edge
        delay = EdgeDelay(rawValue: UserDefaults.standard.integer(forKey: Self.delayKey)) ?? .normal
        hotKey = UserDefaults.standard.string(forKey: Self.hotKeyKey).flatMap(HotKeyChoice.init) ?? .controlOptionH
    }

    func start() {
        guard monitors.isEmpty else { return }
        registerHotKey()
        let events: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseUp, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel,
        ]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated {
                self?.clickedOutside(type)
                self?.handle(type)
            }
        }) { monitors.append(m) }
        // Esc は、パネルを触っている間だけ見る（ほかのアプリへの入力は見ない）
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            let isEscape = event.keyCode == 53
            let closed = MainActor.assumeIsolated {
                guard isEscape, let self, self.isOpen, let panel = self.panel, panel.isKeyWindow,
                      // 日本語の変換を取り消す Esc では閉じない
                      (panel.firstResponder as? any NSTextInputClient)?.hasMarkedText() != true else { return false }
                if self.model.pinnedSlot != nil, self.page == nil { self.model.pinnedSlot = nil; return true }
                self.hide()
                return true
            }
            return closed ? nil : event
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.handle(type) }
            return event
        }) { monitors.append(m) }
        monitors.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        })
    }

    /// 出している間に、画面の大きさや数が変わった時は、今ある画面の端へ合わせ直す
    private func screensChanged() {
        cancelOpening()
        guard isOpen, let panel else { return }
        guard let now = NSScreen.screens.first(where: { $0 == screen }) ?? NSScreen.main ?? NSScreen.screens.first else { return }
        screen = now
        width = dropsDown ? placeDrop(on: now) : fittedWidth(on: now)
        panel.setFrame(frame(on: now), display: true)
    }

    /// 端に当てる方法を切っていても、キーやメニューからは右端に出す
    var openSide: EdgeSide { side == .off || dropsDown ? .right : side }

    private func registerHotKey() {
        hotKeyFailed = !HotKey.shared.register(hotKey) { [weak self] in self?.toggle() }
    }

    /// ショートカットキーやメニューから、マウスのある画面に出し入れする。
    func toggle() {
        isOpen ? hide() : open()
    }

    func clickedIcon() {
        if !isOpen, Date.now.timeIntervalSince(closedByClick) < 0.4 { return }
        toggle()
    }

    func openSettings() {
        page = .settings
        open()
    }

    /// マウスのある画面に出す。外を押すか Esc で引っ込む。
    func open() {
        guard !isOpen else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        cancelOpening()
        show(on: screen, byEdge: false)
        panel?.makeKey()
    }

    private func touched() -> NSScreen? {
        let screens = NSScreen.screens
        return EdgeGeometry.touchedScreen(mouse: NSEvent.mouseLocation, screens: screens.map(\.frame), side: side)
            .map { screens[$0] }
    }

    /// ほかのアプリの上を押した時だけ呼ばれる
    private func clickedOutside(_ type: NSEvent.EventType) {
        #if DEBUG
        if Self.staysOpen { return }
        #endif
        guard type == .leftMouseDown || type == .rightMouseDown, isOpen, !isPinned,
              let panel, !panel.frame.contains(NSEvent.mouseLocation) else { return }
        closedByClick = .now
        hide()
    }

    private func isFullScreen(_ screen: NSScreen) -> Bool {
        guard let top = NSScreen.screens.first?.frame.maxY else { return false }
        let f = screen.frame
        return SystemProbe.isFullScreen(CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height), notch: screen.safeAreaInsets.top)
    }

    private func handle(_ type: NSEvent.EventType) {
        switch type {
        case .mouseMoved, .leftMouseUp: mouseMoved()
        default: cancelOpening() // 端でクリックやスクロールをしている時は、別の操作の最中なので出さない
        }
    }

    private func cancelOpening() {
        opening?.cancel()
        opening = nil
    }

    private func mouseMoved() {
        // 物を掴んで動かしている間は、出したり引っ込めたりしない
        guard NSEvent.pressedMouseButtons == 0 else { return }
        #if DEBUG
        if Self.staysOpen { return } // 見た目を確かめる時だけ、出したままにする
        #endif
        if isOpen {
            guard let panel else { return }
            if EdgeGeometry.keepsOpen(mouse: NSEvent.mouseLocation, panel: panel.frame) {
                closing?.cancel()
                closing = nil
            } else if closing == nil, openedByEdge, !isPinned, page == nil {
                closing = Task {
                    try? await Task.sleep(for: .milliseconds(280))
                    guard !Task.isCancelled else { return }
                    hide()
                }
            }
        } else if touched() == nil {
            cancelOpening() // 途中で端から離れたら、数え直す
        } else if opening == nil {
            opening = Task {
                try? await Task.sleep(for: .milliseconds(delay.rawValue))
                guard !Task.isCancelled else { return }
                opening = nil
                if NSEvent.pressedMouseButtons == 0, let screen = touched(), !isFullScreen(screen) { show(on: screen, byEdge: true) }
            }
        }
    }

    private func show(on screen: NSScreen, byEdge: Bool) {
        guard !isOpen else { return }
        openedByEdge = byEdge
        self.screen = screen
        dropsDown = position == .menuBar && !byEdge
        width = dropsDown ? placeDrop(on: screen) : fittedWidth(on: screen)
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.setFrame(frame(on: screen), display: true)
        panel.orderFrontRegardless()
        withAnimation(Self.slide) { isOpen = true }
    }

    /// 設定で出す場所を変えた時は、一度引っ込めて、新しい場所から出し直す
    private func moveToPosition() {
        guard isOpen, !openedByEdge || position == .menuBar, dropsDown != (position == .menuBar), let screen else { return }
        withAnimation(.smooth(duration: 0.28)) { isOpen = false } completion: { [weak self] in
            guard let self, !isOpen else { return }
            show(on: screen, byEdge: false)
            panel?.makeKey()
        }
    }

    /// 右の縁の場所を決めて、幅を返す
    private func placeDrop(on screen: NSScreen) -> CGFloat {
        dropRight = nil
        let icon = iconFrame().flatMap { screen.frame.contains(CGPoint(x: $0.midX, y: screen.frame.midY)) ? $0.midX : nil }
        dropRight = EdgeGeometry.dropRight(icon: icon, width: fittedWidth(on: screen), visible: screen.visibleFrame)
        return fittedWidth(on: screen)
    }

    /// パネルを置ける範囲。メニューバーから出している間は、右の縁から左だけ
    private func area(on screen: NSScreen) -> (visible: CGRect, screen: CGRect) {
        guard dropsDown, let dropRight else { return (screen.visibleFrame, screen.frame) }
        return EdgeGeometry.dropArea(right: dropRight, visible: screen.visibleFrame, screen: screen.frame)
    }

    private func frame(on screen: NSScreen, width: CGFloat? = nil) -> CGRect {
        let area = area(on: screen)
        return EdgeGeometry.panelFrame(visible: area.visible, screen: area.screen, side: openSide, width: width ?? self.width)
    }

    private func fittedWidth(on screen: NSScreen, content: CGFloat? = nil) -> CGFloat {
        let content = content ?? chosenWidth ?? (model.look != .tree ? 0 : rowWidths.widest(model.rows, day: model.dayID))
        return EdgeGeometry.fittedWidth(content: content, visible: area(on: screen).visible)
    }

    /// 縁をドラッグしている間の幅。土台のウィンドウを先にいちばん広くしておき、見えている部分だけを動かす
    /// moved は、つかんでから動いた分。動き始めに気付くまでの間のずれを除くのに使う
    func dragWidth(moved: CGFloat) {
        guard isOpen, let screen, let panel else { return }
        let mouse = NSEvent.mouseLocation.x
        if grab == nil {
            let edge = openSide == .left ? screen.frame.minX + EdgeGeometry.margin + width : area(on: screen).screen.maxX - EdgeGeometry.margin - width
            grab = mouse - moved - edge
            panel.setFrame(frame(on: screen, width: fittedWidth(on: screen, content: EdgeGeometry.maxWidth)), display: true)
        }
        let area = area(on: screen)
        width = EdgeGeometry.draggedWidth(mouse: mouse, grab: grab ?? 0, screen: area.screen, visible: area.visible, side: openSide)
    }

    func endDragWidth() {
        guard grab != nil else { return }
        grab = nil
        setChosenWidth(width)
    }

    /// キー操作や読み上げで、少しずつ変える
    func stepWidth(by step: CGFloat) {
        guard let screen else { return }
        setChosenWidth(fittedWidth(on: screen, content: width + step))
    }

    /// nil は、中身に合わせて自動で変える最初の形に戻す時
    func setChosenWidth(_ value: CGFloat?) {
        chosenWidth = value
        UserDefaults.standard.set(Double(value ?? 0), forKey: Self.widthKey)
        guard isOpen, let screen, let panel else { return }
        let next = fittedWidth(on: screen)
        if next > panel.frame.width - EdgeGeometry.margin * 2 { panel.setFrame(frame(on: screen, width: next), display: true) }
        withAnimation(HistoryModel.spring) { width = next } completion: { [weak self] in
            // 縮んだ分の透明な所が、下のアプリのクリックを受け止めないよう、土台も合わせる
            guard let self, isOpen, grab == nil, self.screen == screen else { return }
            panel.setFrame(frame(on: screen), display: true)
        }
    }

    /// 枝を開いて中身が横に長くなったら、その分だけ広げる。
    /// 縮めるのは次に開く時だけ（見ている間に縮むと、マウスが外に出て引っ込んでしまうため）。
    func widenIfNeeded() {
        guard isOpen, grab == nil, let screen, let panel else { return }
        let needed = fittedWidth(on: screen)
        guard needed > width else { return }
        // 透明な土台を先に広げておき、見えている部分だけを滑らかに動かす
        panel.setFrame(frame(on: screen, width: needed), display: true)
        withAnimation(HistoryModel.spring) { width = needed }
    }

    func hide() {
        closing?.cancel()
        closing = nil
        guard isOpen else { return }
        withAnimation(.smooth(duration: 0.34)) { isOpen = false } completion: { [weak self] in
            guard let self, !isOpen else { return } // 引っ込む途中でまた出した時は、そのまま残す
            panel?.orderOut(nil)
            page = nil
            model.review.clearMessage()
        }
    }

    private func makePanel() -> NSPanel {
        let p = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.canHide = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.isExcludedFromWindowsMenu = true
        p.title = "History Recorder パネル"
        p.appearance = theme.appearance
        p.contentView = FirstClickHostingView(rootView: EdgePanelView(controller: self, model: model))
        return p
    }
}

extension AppTheme {
    /// nil は、Mac の設定に合わせる
    @MainActor var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark, .contrast: NSAppearance(named: .darkAqua)
        }
    }
}

/// 枠のないパネルは、そのままではキーを受け取れず Esc で閉じられない。
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// ほかのアプリを使っている時でも、最初のクリックからボタンが反応するようにする。
private final class FirstClickHostingView: NSHostingView<EdgePanelView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct EdgePanelView: View {
    let controller: EdgePanelController
    @Bindable var model: HistoryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            switch controller.page {
            case .settings:
                SettingsView(model: model, controller: controller)
                    .transition(reduceMotion ? .opacity : .offset(x: 30).combined(with: .opacity))
            case .review:
                ReviewView(desk: model.review) { go(nil) }
                    .transition(reduceMotion ? .opacity : .offset(x: 30).combined(with: .opacity))
            case nil:
                history.transition(reduceMotion ? .opacity : .offset(x: -30).combined(with: .opacity))
            }
            if let message = model.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .padding(12)
                    .transition(.opacity)
            }
        }
        .themed()
        .background(Contrast.shared.isOn ? AnyShapeStyle(Contrast.panel) : AnyShapeStyle(.regularMaterial))
        .clipShape(.rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Contrast.shared.isOn ? Contrast.edge : .white.opacity(0.14)) }
        .overlay(alignment: controller.openSide == .left ? .trailing : .leading) { WidthHandle(controller: controller) }
        .shadow(color: .black.opacity(0.22), radius: 7, y: 2)
        .padding(EdgeGeometry.margin)
        .frame(width: controller.width + EdgeGeometry.margin * 2)
        .frame(maxWidth: .infinity, alignment: controller.openSide == .left ? .leading : .trailing)
        .offset(controller.isOpen || reduceMotion ? .zero : hiddenOffset)
        .opacity(controller.isOpen || !reduceMotion ? 1 : 0)
        .onChange(of: model.rows) { controller.widenIfNeeded() }
        .onChange(of: model.look) { controller.widenIfNeeded() }
    }

    private func go(_ page: EdgePanelController.Page?) {
        if page == .review { model.review.clearMessage() }
        withAnimation(HistoryModel.spring) { controller.page = page }
    }

    private var history: some View {
        VStack(spacing: 0) {
            header
            LookPicker(look: $model.look.animation(HistoryModel.spring))
            .padding(.horizontal, 16).padding(.top, 8)
            FilterBar(filter: $model.filter, apps: model.appNames, history: model)
                .padding(.horizontal, 16).padding(.vertical, 8)
            UpdateNotice(updater: model.updater)
            ReviewNotice(desk: model.review) { go(.review) }
            Divider().opacity(0.5)
            if model.look == .tree, model.focus != nil { focusBar.transition(.opacity) }
            ZStack {
                if model.look == .timeline {
                    HistoryTimelineView(model: model).transition(.opacity)
                } else if model.look == .cards {
                    HistoryCardsView(model: model).transition(.opacity)
                } else if model.look == .calendar {
                    HistoryCalendarView(model: model).transition(.opacity)
                } else if !model.rows.isEmpty {
                    HistoryTreeView(model: model).id("\(model.dayID)/\(model.focus ?? -1)").transition(.opacity)
                } else if model.isLoaded {
                    NoRecords(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// タイムラインの詳細から来た時に、10分間だけの表示だと分かるようにする帯
    private var focusBar: some View {
        HStack(spacing: 8) {
            Text("\(model.focusLabel) の\(model.focusCount)件を表示中").monospacedDigit()
            Spacer(minLength: 0)
            Button("すべて表示") { model.showAll() }.help("この日のすべての記録を表示")
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 7)
        .background(.tint.opacity(0.14))
    }

    private var hiddenOffset: CGSize {
        if controller.dropsDown { return CGSize(width: 0, height: -EdgeGeometry.dropHeight - EdgeGeometry.margin) }
        let distance = controller.width + EdgeGeometry.margin * 3
        return CGSize(width: controller.openSide == .left ? -distance : distance, height: 0)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button("前の日", systemImage: "chevron.left") { model.moveDay(by: -1) }.bandIcon()
            Text(model.dayText).font(.headline).title().monospacedDigit().contentTransition(.numericText())
            Button("次の日", systemImage: "chevron.right") { model.moveDay(by: 1) }.bandIcon()
                .disabled(!model.canGoForward)
            Spacer()
            if !model.permissions.requiredGranted {
                Button("許可が不足しています", systemImage: "exclamationmark.shield") { model.showsGuide = true }
                    .help("不足している許可を確認")
            }
            Button { model.setRecording(!model.isRecording) } label: {
                Label(model.isRecording ? "記録中" : "停止中",
                      systemImage: model.isRecording ? "record.circle.fill" : "pause.circle")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(model.isRecording ? Contrast.danger : .secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .help(model.isRecording ? "記録を停止" : "記録を開始")
            Button("ピン留め", systemImage: controller.isPinned ? "pin.fill" : "pin") { controller.isPinned.toggle() }
                .foregroundStyle(controller.isPinned || Contrast.shared.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .help(controller.isPinned ? "ピン留めを外す" : "ピン留め")
                .accessibilityValue(controller.isPinned ? "ピン留め中" : "")
            if model.review.isAvailable {
                Button("レビュー", systemImage: "star.bubble") { go(.review) }.labelStyle(.titleOnly).bandIcon().help("レビューを送信")
            }
            Button("設定", systemImage: "gearshape") { go(.settings) }
                .bandIcon().help("設定")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, Contrast.shared.isOn ? 11 : 2)
        .band()
    }
}

/// 出す記録がない時の案内
struct NoRecords: View {
    let model: HistoryModel

    var body: some View {
        if model.filter.isActive || model.appliedTimes.isActive, !model.dayApps.isEmpty {
            ContentUnavailableView("該当する記録はありません", systemImage: "line.3.horizontal.decrease.circle")
        } else {
            ContentUnavailableView("この日の記録はありません", systemImage: "clock.arrow.circlepath")
        }
    }
}

/// パネルの内側の縁。ドラッグで幅を変え、ダブルクリックで自動の幅に戻す
private struct WidthHandle: View {
    let controller: EdgePanelController
    @State private var isActive = false

    private var isLeft: Bool { controller.openSide == .left }

    var body: some View {
        Color.clear
            .frame(width: 12)
            .overlay {
                Capsule().fill(.tint).frame(width: 4, height: 56).opacity(isActive ? 0.9 : 0)
            }
            .contentShape(.rect)
            .padding(.vertical, 20)
            .offset(x: isLeft ? 4 : -4) // 中身の文字やスクロールバーに重ならないよう、半分は外に出す
            .onHover { inside in withAnimation(.smooth(duration: 0.18)) { isActive = inside } }
            .pointerStyle(.frameResize(position: isLeft ? .trailing : .leading))
            .gesture(TapGesture(count: 2).onEnded { controller.setChosenWidth(nil) })
            .simultaneousGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { controller.dragWidth(moved: $0.translation.width) }
                .onEnded { _ in controller.endDragWidth() })
            .help("ドラッグで幅を変更、ダブルクリックで自動の幅に戻す")
            .accessibilityElement()
            .accessibilityLabel("パネルの幅")
            .accessibilityValue(controller.chosenWidth == nil ? "自動" : "\(Int(controller.width))")
            .accessibilityAdjustableAction { controller.stepWidth(by: $0 == .increment ? 40 : -40) }
    }
}
