import SwiftUI

@main
struct HistoryRecorderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // ウィンドウは使わない。設定もパネルの中で開く
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("設定") { delegate.edge.openSettings() }.keyboardShortcut(",")
                }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = HistoryModel()
    private(set) lazy var edge = EdgePanelController(model: model)
    private var icon: MenuBarIcon?
    private var guide: GuideWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if handOverToRunningCopy() { return }
        icon = MenuBarIcon(model: model, edge: edge)
        guide = GuideWindow(model: model, edge: edge)
        edge.start()
        Task { await model.start() }
        // Mac を付けて自動で始まった時と、静かに始めるよう頼まれた時（入れ替えの作業など）は、パネルを出さずに記録だけ始める
        if !model.needsFirstGuide, !openedAtLogin, !CommandLine.arguments.contains("--quiet") { edge.open() }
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
