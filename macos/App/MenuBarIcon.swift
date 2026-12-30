import AppKit
import Observation
import SwiftUI

/// メニューバーのアイコン。クリックでパネルを出し入れし、右クリックでメニューを出す（Windows版のトレイと同じ）。
@MainActor
final class MenuBarIcon: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let model: HistoryModel
    private let edge: EdgePanelController

    init(model: HistoryModel, edge: EdgePanelController) {
        self.model = model
        self.edge = edge
        super.init()
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        edge.iconFrame = { [weak self] in self?.item.button?.window?.frame }
        update()
    }

    private func update() {
        let isRecording = withObservationTracking { model.isRecording } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }
        let text = isRecording ? "History Recorder 記録中" : "History Recorder 停止中"
        item.button?.image = NSImage(systemSymbolName: isRecording ? "clock.arrow.circlepath" : "pause.circle", accessibilityDescription: text)
        item.button?.toolTip = text
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            edge.clickedIcon()
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        add(edge.isOpen ? "パネルを閉じる" : "パネルを開く", #selector(togglePanel))
        add("設定", #selector(openSettings))
        add(model.isRecording ? "記録を停止" : "記録を開始", #selector(toggleRecording))
        menu.addItem(.separator())
        add("終了", #selector(quit))
        // メニューを付けたままだと左クリックでも出てしまうので、出す時だけ付ける
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func togglePanel() { edge.toggle() }
    @objc private func openSettings() { edge.openSettings() }
    @objc private func toggleRecording() { model.setRecording(!model.isRecording) }
    @objc private func quit() { NSApp.terminate(nil) }
}

/// Mac の許可の案内を出すウィンドウ。ふだんはパネルだけを使うので、案内の時だけ開く。
@MainActor
final class GuideWindow: NSObject, NSWindowDelegate {
    private let model: HistoryModel
    private let edge: EdgePanelController
    private var window: NSWindow?

    init(model: HistoryModel, edge: EdgePanelController) {
        self.model = model
        self.edge = edge
        super.init()
        update()
    }

    private func update() {
        let shows = withObservationTracking { model.showsGuide } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }
        if shows, window == nil {
            edge.hide()
            let next = NSWindow(contentViewController: NSHostingController(rootView: PermissionGuide(permissions: model.permissions) { [model] in model.finishGuide() }))
            next.title = "History Recorder の初期設定"
            next.styleMask = [.titled, .closable]
            next.isReleasedWhenClosed = false
            next.isRestorable = false
            next.delegate = self
            next.center()
            window = next
            NSApp.activate()
            next.makeKeyAndOrderFront(nil)
        } else if !shows, let old = window {
            window = nil
            old.close()
            edge.open()
        }
    }

    /// 閉じただけの時は、記録を始めない
    func windowWillClose(_ notification: Notification) { model.showsGuide = false }
}
