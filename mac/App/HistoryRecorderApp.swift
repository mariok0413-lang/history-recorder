import SwiftUI

@main
struct HistoryRecorderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: HistoryModel
    @State private var edge: EdgePanelController

    init() {
        let model = HistoryModel()
        _model = State(initialValue: model)
        _edge = State(initialValue: EdgePanelController(model: model))
    }

    var body: some Scene {
        Window("History Recorder", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 560, minHeight: 420)
                .onAppear {
                    edge.start()
                    #if DEBUG
                    if EdgePanelController.staysOpen, let screen = NSScreen.main {
                        edge.show(on: screen)
                    }
                    #endif
                }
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
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Windows 版と同じく、ウィンドウを閉じたら記録も終わる（見えないまま記録し続けない）
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
