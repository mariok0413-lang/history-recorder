import SwiftUI

@main
struct HistoryRecorderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        let model = delegate.model
        let edge = delegate.edge

        // ふだんはパネルだけを使う。ウィンドウは、Mac の許可の案内を見せる時だけ開く
        Window("History Recorder の準備", id: AppDelegate.guideID) {
            PermissionGuide(permissions: model.permissions) { model.finishGuide() }
                .onDisappear { model.showsGuide = false } // 閉じただけの時は、記録を始めない
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .defaultPosition(.center)

        MenuBarExtra {
            Button(edge.isOpen ? "パネルを閉じる" : "パネルを開く") { edge.toggle() }
            Button("設定") { edge.openSettings() }
            Button(model.isRecording ? "記録を止める" : "記録を始める") { model.setRecording(!model.isRecording) }
            Divider()
            Button("終了") { NSApp.terminate(nil) }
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

    var body: some View {
        Image(systemName: model.isRecording ? "clock.arrow.circlepath" : "pause.circle")
            .accessibilityLabel(model.isRecording ? "History Recorder 記録中" : "History Recorder 停止中")
            .onChange(of: model.showsGuide, initial: true) { before, shows in
                if shows {
                    edge.hide()
                    openWindow(id: AppDelegate.guideID)
                    NSApp.activate()
                } else if before {
                    dismissWindow(id: AppDelegate.guideID)
                    edge.open()
                }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let guideID = "guide"

    let model = HistoryModel()
    private(set) lazy var edge = EdgePanelController(model: model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        if handOverToRunningCopy() { return }
        edge.start()
        Task { await model.start() }
        // Mac を付けて自動で始まった時は、パネルを出さずに記録だけ始める
        if !model.needsFirstGuide, !openedAtLogin { edge.open() }
    }

    private var openedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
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
        if model.showsGuide { return true }
        edge.open()
        return false
    }

    // ウィンドウを閉じても終わらない。記録中かどうかは、メニューバーのアイコンでいつも見える
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
