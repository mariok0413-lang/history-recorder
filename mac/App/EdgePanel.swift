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
            hide()
        }
    }
    private(set) var isOpen = false

    static let slide = Animation.spring(duration: 0.5, bounce: 0.16)
    private static let key = "edgePanelSide"

    #if DEBUG
    static let staysOpen = ProcessInfo.processInfo.environment["HISTORY_RECORDER_SHOW_EDGE"] != nil
    #endif

    @ObservationIgnored private let model: HistoryModel
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var closing: Task<Void, Never>?

    init(model: HistoryModel) {
        self.model = model
        side = UserDefaults.standard.string(forKey: Self.key).flatMap(EdgeSide.init) ?? .right
    }

    func start() {
        guard monitors.isEmpty else { return }
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseUp]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseMoved() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.mouseMoved() }
            return event
        }) { monitors.append(m) }
    }

    private func touched() -> NSScreen? {
        let screens = NSScreen.screens
        return EdgeGeometry.touchedScreen(mouse: NSEvent.mouseLocation, screens: screens.map(\.frame), side: side)
            .map { screens[$0] }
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
            } else if closing == nil {
                closing = Task {
                    try? await Task.sleep(for: .milliseconds(280))
                    guard !Task.isCancelled else { return }
                    hide()
                }
            }
        } else if opening == nil, touched() != nil {
            opening = Task {
                // 通り過ぎただけでは出さず、少し留まった時に出す
                try? await Task.sleep(for: .milliseconds(130))
                opening = nil
                if NSEvent.pressedMouseButtons == 0, let screen = touched() { show(on: screen) }
            }
        }
    }

    func show(on screen: NSScreen) {
        guard side != .off, !isOpen else { return }
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.setFrame(EdgeGeometry.panelFrame(visible: screen.visibleFrame, screen: screen.frame, side: side), display: true)
        panel.orderFrontRegardless()
        withAnimation(Self.slide) { isOpen = true }
    }

    func hide() {
        closing?.cancel()
        closing = nil
        guard isOpen else { return }
        withAnimation(.smooth(duration: 0.34)) { isOpen = false } completion: { [weak self] in
            guard let self, !isOpen else { return } // 引っ込む途中でまた出した時は、そのまま残す
            panel?.orderOut(nil)
        }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.canHide = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.isReleasedWhenClosed = false
        p.isExcludedFromWindowsMenu = true
        p.title = "History Recorder パネル"
        p.contentView = FirstClickHostingView(rootView: EdgePanelView(controller: self, model: model))
        return p
    }
}

/// ほかのアプリを使っている時でも、最初のクリックからボタンが反応するようにする。
private final class FirstClickHostingView: NSHostingView<EdgePanelView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct EdgePanelView: View {
    let controller: EdgePanelController
    let model: HistoryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)
            ZStack {
                if model.rows.isEmpty {
                    if model.isLoaded {
                        ContentUnavailableView("この日の記録はありません", systemImage: "clock.arrow.circlepath")
                    }
                } else {
                    HistoryTreeView(model: model).id(model.dayID).transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.regularMaterial)
        .clipShape(.rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.14)) }
        .shadow(color: .black.opacity(0.22), radius: 7, y: 2)
        .padding(EdgeGeometry.margin)
        .offset(x: controller.isOpen || reduceMotion ? 0 : hiddenOffset)
        .opacity(controller.isOpen || !reduceMotion ? 1 : 0)
    }

    private var hiddenOffset: CGFloat {
        let distance = EdgeGeometry.width + EdgeGeometry.margin * 3
        return controller.side == .left ? -distance : distance
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button("前の日", systemImage: "chevron.left") { model.moveDay(by: -1) }
            Text(model.dayText).font(.headline).monospacedDigit().contentTransition(.numericText())
            Button("次の日", systemImage: "chevron.right") { model.moveDay(by: 1) }
                .disabled(!model.canGoForward)
            Spacer()
            Button { model.setRecording(!model.isRecording) } label: {
                Label(model.isRecording ? "記録中" : "停止中",
                      systemImage: model.isRecording ? "record.circle.fill" : "pause.circle")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(model.isRecording ? .red : .secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .help(model.isRecording ? "記録を止める" : "記録を始める")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
