import SwiftUI

@main
struct HistoryRecorderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow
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
                openWindow(id: "main")
                NSApp.activate()
            }
            Divider()
            Button(model.isRecording ? "記録を止める" : "記録を始める") { model.setRecording(!model.isRecording) }
            Divider()
            Button("History Recorder を終了") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: model.isRecording ? "clock.arrow.circlepath" : "pause.circle")
                .accessibilityLabel(model.isRecording ? "History Recorder 記録中" : "History Recorder 停止中")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Windows 版と同じく、ウィンドウを閉じたら記録も終わる（見えないまま記録し続けない）
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
