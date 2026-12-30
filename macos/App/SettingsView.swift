import ServiceManagement
import SwiftUI

/// パネルの中で開く設定。項目・並び・最初の値は Windows 版と同じ。
struct SettingsView: View {
    let model: HistoryModel
    @Bindable var controller: EdgePanelController
    @State private var login = SMAppService.mainApp.status
    @State private var loginFailed = false
    /// 「削除」を押すまで決めないでおく、選んだ日数
    @State private var asking: RecordingOptions.Retention?

    var body: some View {
        @Bindable var model = model
        @Bindable var options = model.options
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("戻る", systemImage: "chevron.left") {
                    withAnimation(HistoryModel.spring) { controller.showsSettings = false }
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless).help("戻る")
                Text("設定").font(.headline)
                Spacer()
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Divider().opacity(0.5)
            Form {
                Section("起動") {
                    Toggle("ログイン時に自動で起動", isOn: Binding(get: { login == .enabled || login == .requiresApproval }, set: { setLogin($0) }))
                    if login == .requiresApproval {
                        LabeledContent("Mac の「ログイン項目」で許可すると有効になります") {
                            Button("開く") { SMAppService.openSystemSettingsLoginItems() }
                        }
                        .font(.callout)
                    }
                    if loginFailed { warning("設定できませんでした。「アプリケーション」に入れてからお試しください") }
                }
                Section("外観") {
                    Picker("テーマ", selection: $controller.theme) {
                        ForEach(AppTheme.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }
                Section("パネル") {
                    Picker("表示位置", selection: $controller.position) {
                        ForEach(PanelPosition.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Toggle("画面の端にマウスを当てて表示", isOn: Binding(get: { controller.side != .off }, set: { controller.side = $0 ? .right : .off }))
                    Picker("表示までの時間", selection: $controller.delay) {
                        ForEach(EdgeDelay.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .disabled(controller.side == .off)
                    Picker("グループ化の間隔", selection: $model.interval) {
                        ForEach(GroupInterval.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker("ショートカットキー", selection: $controller.hotKey) {
                        ForEach(HotKeyChoice.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    if controller.hotKeyFailed { warning("このキーはほかのアプリで使用中です") }
                }
                Section {
                    Toggle("コピー", isOn: $options.copies)
                    Toggle("切り取り", isOn: $options.cuts)
                    Toggle("貼り付け", isOn: $options.pastes)
                    // 入りにしていても、許可がないと記録できない。黙って抜けるのを防ぐ
                    if options.pastes || options.cuts, !model.permissions.granted.contains(.paste) {
                        LabeledContent {
                            Button("許可") { model.permissions.request(.paste) }
                        } label: {
                            warning("貼り付けと切り取りの記録には、「入力監視」の許可が必要です")
                        }
                    }
                    Toggle("クリック", isOn: $options.clicks)
                    Toggle("すべてのクリックを記録", isOn: $options.allClicks).disabled(!options.clicks)
                    Toggle("ドラッグ&ドロップ", isOn: $options.drags)
                    LabeledContent("除外するアプリ") {
                        Menu("追加") {
                            ForEach(candidates, id: \.self) { name in
                                Button(name) { options.excludedApps.append(name) }
                            }
                        }
                        .fixedSize()
                    }
                    ForEach(options.excludedApps, id: \.self) { name in
                        HStack {
                            Text(name).padding(.leading, 14)
                            Spacer()
                            Button("削除", systemImage: "minus.circle") { options.excludedApps.removeAll { $0 == name } }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).help("\(name) を除外から外す")
                        }
                    }
                    LabeledContent("アクセス許可") { Button("確認") { model.showsGuide = true } }
                } header: {
                    Text("記録する操作")
                } footer: {
                    Label("パスワード管理アプリは常に記録しません", systemImage: "lock.fill")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section("保存") {
                    Picker("古い記録を自動で削除", selection: Binding(get: { asking ?? options.retention }, set: { choose($0) })) {
                        ForEach(RecordingOptions.Retention.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    if let asking {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(asking.span)より前の記録を削除します。この操作は元に戻せません。")
                            HStack {
                                Button("キャンセル") { self.asking = nil }
                                Button("削除", role: .destructive) {
                                    options.retention = asking
                                    self.asking = nil
                                    model.deleteOldLogs()
                                }
                                .foregroundStyle(.red)
                            }
                        }
                    }
                    EraseHistory(model: model)
                    LabeledContent("保存先") { Button("開く") { model.openFolder() } }
                }
                UpdateSettings(updater: model.updater)
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .animation(HistoryModel.spring, value: asking)
            .animation(HistoryModel.spring, value: model.options.excludedApps)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            login = SMAppService.mainApp.status // Mac の設定で変えて戻ってきた時
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
    }

    /// いま動いているアプリと、表示中の日に記録のあるアプリ
    private var candidates: [String] {
        let running = NSWorkspace.shared.runningApplications.map(AppInfo.init)
            .filter { $0.isRegular && !$0.isExcluded }.map(\.name)
        return Set(running).union(model.dayApps).subtracting(model.options.excludedApps).subtracting([""])
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// 消す範囲が広がる時だけ確かめる。短く戻す・やめる時は、すぐに決める。
    private func choose(_ next: RecordingOptions.Retention) {
        let now = model.options.retention
        if next == .forever || (now != .forever && next.rawValue >= now.rawValue) {
            asking = nil
            model.options.retention = next
        } else {
            asking = next
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister()
            loginFailed = false
        } catch {
            loginFailed = SMAppService.mainApp.status != .requiresApproval
        }
        login = SMAppService.mainApp.status
    }
}
