import SwiftUI

@main
struct HistoryRecorderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        @Bindable var model = delegate.model
        @Bindable var edge = delegate.edge

        Window("History Recorder", id: AppDelegate.windowID) {
            ContentView(model: model)
                .frame(minWidth: 560, minHeight: 420)
        }
        // 起動した時はパネルだけを出す。ウィンドウは、案内を見せる時とメニューから選んだ時に開く
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .defaultSize(width: 860, height: 640)
        .defaultPosition(.center)
        .commands {
            CommandMenu("記録") {
                Button(model.isRecording ? "記録を止める" : "記録を始める") { model.setRecording(!model.isRecording) }
                    .keyboardShortcut("r")
                Toggle("ボタン以外のクリックも記録", isOn: $model.recordsAllClicks)
                Divider()
                Button("前の日") { model.moveDay(by: -1) }.keyboardShortcut("[")
                Button("次の日") { model.moveDay(by: 1) }.keyboardShortcut("]").disabled(!model.canGoForward)
                Divider()
                Button(edge.isOpen ? "パネルを閉じる" : "パネルを開く") { edge.toggle() }
                Picker("パネルのショートカットキー", selection: $edge.hotKey) {
                    ForEach(HotKeyChoice.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if edge.hotKeyFailed { Text("このキーは、ほかのアプリが使っています") }
                Picker("画面の端から出す", selection: $edge.side) {
                    ForEach(EdgeSide.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("出るまでの時間", selection: $edge.delay) {
                    ForEach(EdgeDelay.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .disabled(edge.side == .off)
                Divider()
                Button("保存先を開く") { model.openFolder() }.keyboardShortcut("o")
                Button("許可の設定…") { model.showsGuide = true }
            }
        }

        MenuBarExtra {
            Button(edge.isOpen ? "パネルを閉じる" : "パネルを開く") { edge.toggle() }
            Button("ウィンドウを表示") {
                openWindow(id: AppDelegate.windowID)
                NSApp.activate()
            }
            Divider()
            Button(model.isRecording ? "記録を止める" : "記録を始める") { model.setRecording(!model.isRecording) }
            Divider()
            Button("History Recorder を終了") { NSApp.terminate(nil) }
        } label: {
            MenuBarLabel(model: model, edge: edge)
        }
    }
}

/// メニューバーのアイコン。いつも表示されているので、案内のウィンドウの出し入れもここで受け持つ。
private struct MenuBarLabel: View {
    let model: HistoryModel
    let edge: EdgePanelController
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var openedForGuide = false

    var body: some View {
        Image(systemName: model.isRecording ? "clock.arrow.circlepath" : "pause.circle")
            .accessibilityLabel(model.isRecording ? "History Recorder 記録中" : "History Recorder 停止中")
            .onChange(of: model.showsGuide, initial: true) { _, shows in
                if shows {
                    openedForGuide = AppDelegate.mainWindow?.isVisible != true
                    edge.hide()
                    openWindow(id: AppDelegate.windowID)
                    NSApp.activate()
                } else if openedForGuide {
                    openedForGuide = false
                    Task {
                        try? await Task.sleep(for: .milliseconds(350)) // 案内が引っ込むのを待つ
                        dismissWindow(id: AppDelegate.windowID)
                        edge.open()
                    }
                }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let windowID = "main"
    static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(windowID) == true }
    }

    let model = HistoryModel()
    private(set) lazy var edge = EdgePanelController(model: model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        if handOverToRunningCopy() { return }
        edge.start()
        Task { await model.start() }
        if !model.needsFirstGuide { edge.open() }
    }

    /// 別の場所にある History Recorder がもう動いていたら、そちらを開いて、こちらは終わる（記録が二重にならないように）。
    private func handOverToRunningCopy() -> Bool {
        let me = NSRunningApplication.current
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              let id = Bundle.main.bundleIdentifier,
              let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: {
                  $0 != me && !$0.isTerminated && ($0.launchDate ?? .distantPast) < (me.launchDate ?? .now)
              }),
              let url = other.bundleURL else { return false }
        Task {
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            NSApp.terminate(nil)
        }
        return true
    }

    /// 起動中にもう一度アプリを開いた時も、パネルを出す。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if let window = Self.mainWindow, window.isVisible || window.isMiniaturized { return true }
        edge.open()
        return false
    }

    // ウィンドウを閉じても終わらない。記録中かどうかは、メニューバーのアイコンでいつも見える
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
