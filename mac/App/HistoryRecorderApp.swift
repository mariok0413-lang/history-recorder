import SwiftUI

@main
struct HistoryRecorderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = HistoryModel()

    var body: some Scene {
        Window("History Recorder", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 560, minHeight: 420)
        }
        .defaultSize(width: 860, height: 640)
        .defaultPosition(.center)
        .commands {
            CommandMenu("記録") {
                Button(model.isRecording ? "記録を止める" : "記録を始める") { model.setRecording(!model.isRecording) }
                    .keyboardShortcut("r")
                Divider()
                Button("前の日") { model.moveDay(by: -1) }.keyboardShortcut("[")
                Button("次の日") { model.moveDay(by: 1) }.keyboardShortcut("]").disabled(!model.canGoForward)
                Divider()
                Button("保存先を開く") { model.openFolder() }.keyboardShortcut("o")
                Button("許可の設定…") { model.showsGuide = true }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Windows 版と同じく、ウィンドウを閉じたら記録も終わる（見えないまま記録し続けない）
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
