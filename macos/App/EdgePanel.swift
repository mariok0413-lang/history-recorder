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
    /// 固定中は、外を押しても、マウスが離れても引っ込めない
    var isPinned = false
    var showsSettings = false
    /// パネルの幅。中身が横にはみ出さないよう、開いている枝に合わせて広げる
    private(set) var width = EdgeGeometry.minWidth

    static let slide = Animation.spring(duration: 0.5, bounce: 0.16)
    private static let key = "edgePanelSide"
    private static let delayKey = "edgePanelDelay"
    private static let hotKeyKey = "panelHotKey"

    #if DEBUG
    static let staysOpen = ProcessInfo.processInfo.environment["HISTORY_RECORDER_SHOW_EDGE"] != nil
    #endif

    @ObservationIgnored private let model: HistoryModel
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var screen: NSScreen?
    @ObservationIgnored private var rowWidths = RowWidths()
    /// 端から出した時だけ、マウスが離れたら引っ込める
    @ObservationIgnored private var openedByEdge = false
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var closing: Task<Void, Never>?

    init(model: HistoryModel) {
        self.model = model
        side = UserDefaults.standard.string(forKey: Self.key).flatMap(EdgeSide.init) ?? .right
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
                guard isEscape, let self, self.isOpen, self.panel?.isKeyWindow == true else { return false }
                if self.model.pinnedSlot != nil, !self.showsSettings { self.model.pinnedSlot = nil; return true }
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
        width = fittedWidth(on: now)
        panel.setFrame(frame(on: now), display: true)
    }

    /// 端に当てる方法を切っていても、キーやメニューからは右端に出す
    var openSide: EdgeSide { side == .off ? .right : side }

    private func registerHotKey() {
        hotKeyFailed = !HotKey.shared.register(hotKey) { [weak self] in self?.toggle() }
    }

    /// ショートカットキーやメニューから、マウスのある画面に出し入れする。
    func toggle() {
        isOpen ? hide() : open()
    }

    func openSettings() {
        showsSettings = true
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
            } else if closing == nil, openedByEdge, !isPinned, !showsSettings {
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
        width = fittedWidth(on: screen)
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.setFrame(frame(on: screen), display: true)
        panel.orderFrontRegardless()
        withAnimation(Self.slide) { isOpen = true }
    }

    private func frame(on screen: NSScreen) -> CGRect {
        EdgeGeometry.panelFrame(visible: screen.visibleFrame, screen: screen.frame, side: openSide, width: width)
    }

    private func fittedWidth(on screen: NSScreen) -> CGFloat {
        EdgeGeometry.fittedWidth(content: model.look == .timeline ? 0 : rowWidths.widest(model.rows, day: model.dayID), visible: screen.visibleFrame)
    }

    /// 枝を開いて中身が横に長くなったら、その分だけ広げる。
    /// 縮めるのは次に開く時だけ（見ている間に縮むと、マウスが外に出て引っ込んでしまうため）。
    func widenIfNeeded() {
        guard isOpen, let screen, let panel else { return }
        let needed = fittedWidth(on: screen)
        guard needed > width else { return }
        // 透明な土台を先に広げておき、見えている部分だけを滑らかに動かす
        panel.setFrame(EdgeGeometry.panelFrame(visible: screen.visibleFrame, screen: screen.frame, side: openSide, width: needed), display: true)
        withAnimation(HistoryModel.spring) { width = needed }
    }

    func hide() {
        closing?.cancel()
        closing = nil
        guard isOpen else { return }
        withAnimation(.smooth(duration: 0.34)) { isOpen = false } completion: { [weak self] in
            guard let self, !isOpen else { return } // 引っ込む途中でまた出した時は、そのまま残す
            panel?.orderOut(nil)
            showsSettings = false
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
        p.contentView = FirstClickHostingView(rootView: EdgePanelView(controller: self, model: model))
        return p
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
            if controller.showsSettings {
                SettingsView(model: model, controller: controller)
                    .transition(reduceMotion ? .opacity : .offset(x: 30).combined(with: .opacity))
            } else {
                history.transition(reduceMotion ? .opacity : .offset(x: -30).combined(with: .opacity))
            }
            if let message = model.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .padding(12)
                    .transition(.opacity)
            }
        }
        .background(.regularMaterial)
        .clipShape(.rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.14)) }
        .shadow(color: .black.opacity(0.22), radius: 7, y: 2)
        .padding(EdgeGeometry.margin)
        .frame(width: controller.width + EdgeGeometry.margin * 2)
        .frame(maxWidth: .infinity, alignment: controller.openSide == .left ? .leading : .trailing)
        .offset(x: controller.isOpen || reduceMotion ? 0 : hiddenOffset)
        .opacity(controller.isOpen || !reduceMotion ? 1 : 0)
        .onChange(of: model.rows) { controller.widenIfNeeded() }
        .onChange(of: model.look) { controller.widenIfNeeded() }
    }

    private var history: some View {
        VStack(spacing: 0) {
            header
            Picker("表示", selection: $model.look.animation(HistoryModel.spring)) {
                ForEach(HistoryLook.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 16).padding(.top, 8)
            FilterBar(filter: $model.filter, apps: model.appNames, history: model)
                .padding(.horizontal, 16).padding(.vertical, 8)
            UpdateNotice(updater: model.updater)
            Divider().opacity(0.5)
            ZStack {
                if model.look == .timeline {
                    HistoryTimelineView(model: model).transition(.opacity)
                } else if !model.rows.isEmpty {
                    HistoryTreeView(model: model).id(model.dayID).transition(.opacity)
                } else if model.isLoaded {
                    if model.filter.isActive || model.appliedTimes.isActive, !model.dayApps.isEmpty {
                        ContentUnavailableView("該当する記録はありません", systemImage: "line.3.horizontal.decrease.circle")
                    } else {
                        ContentUnavailableView("この日の記録はありません", systemImage: "clock.arrow.circlepath")
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var hiddenOffset: CGFloat {
        let distance = controller.width + EdgeGeometry.margin * 3
        return controller.openSide == .left ? -distance : distance
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button("前の日", systemImage: "chevron.left") { model.moveDay(by: -1) }
            Text(model.dayText).font(.headline).monospacedDigit().contentTransition(.numericText())
            Button("次の日", systemImage: "chevron.right") { model.moveDay(by: 1) }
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
                    .foregroundStyle(model.isRecording ? .red : .secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .help(model.isRecording ? "記録を停止" : "記録を開始")
            Button("ピン留め", systemImage: controller.isPinned ? "pin.fill" : "pin") { controller.isPinned.toggle() }
                .foregroundStyle(controller.isPinned ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .help(controller.isPinned ? "ピン留めを外す" : "ピン留め")
                .accessibilityValue(controller.isPinned ? "ピン留め中" : "")
            Button("設定", systemImage: "gearshape") { withAnimation(HistoryModel.spring) { controller.showsSettings = true } }
                .help("設定")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 2)
    }
}
