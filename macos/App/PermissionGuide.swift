import SwiftUI

/// 初回に出す案内。何を記録するかと、許可の取り方を説明する。
struct PermissionGuide: View {
    let permissions: Permissions
    let finish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("記録を始める準備").font(.title.bold())
                Text("コピー・クリック・アプリの切り替えなどを記録して、あとから振り返れます。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 7) {
                promise("lock.fill", "記録はこの Mac の中だけに保存。外部には送りません")
                promise("hand.raised.fill", "ほかのアプリを操作できる強い許可は求めません")
                promise("key.fill", "打った文字と、パスワード管理アプリでの操作は記録しません")
            }
            VStack(spacing: 10) {
                ForEach(Permissions.Item.allCases) { item in
                    PermissionCard(item: item, granted: permissions.granted.contains(item)) { permissions.request(item) }
                }
            }
            if permissions.askedForScreen, !permissions.granted.contains(.screen) {
                HStack {
                    Text("画面収録をオンにしたら、起動し直すと有効になります。")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("起動し直す") { permissions.relaunch() }
                }
                .transition(.opacity)
            }
            HStack {
                if !permissions.requiredGranted {
                    Text("足りない許可があっても、使える機能だけで始められます。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(permissions.requiredGranted ? "記録を始める" : "このまま始める", action: finish)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 540)
        .animation(HistoryModel.spring, value: permissions.granted)
        .animation(HistoryModel.spring, value: permissions.askedForScreen)
    }
}

private func promise(_ symbol: String, _ text: String) -> some View {
    Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(.green).frame(width: 18) }
        .font(.callout)
}

private struct PermissionCard: View {
    let item: Permissions.Item
    let granted: Bool
    let request: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title2).foregroundStyle(.tint)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(.headline)
                    if item.isOptional {
                        Text("なくてもOK").font(.caption).foregroundStyle(.secondary)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.quaternary, in: .capsule)
                    }
                }
                Text(reason).font(.callout).foregroundStyle(.secondary)
                if !granted {
                    Text(steps).font(.caption).foregroundStyle(.tertiary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if granted {
                Label("許可済み", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
            } else {
                Button("許可する", action: request).transition(.opacity)
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
    }

    private var title: String {
        switch item {
        case .screen: "画面収録"
        case .clipboard: "ほかのアプリからのペースト"
        case .paste: "入力監視"
        }
    }

    private var symbol: String {
        switch item {
        case .screen: "rectangle.dashed.badge.record"
        case .clipboard: "doc.on.clipboard"
        case .paste: "keyboard"
        }
    }

    private var reason: String {
        switch item {
        case .screen: "クリックした場所の画像と、ウィンドウの名前を残すため。録画はしません。"
        case .clipboard: "コピーした内容を記録するため"
        case .paste: "貼り付け（⌘V）と切り取り（⌘X）も記録したい時だけ。打った文字は残しません。"
        }
    }

    private var steps: String {
        switch item {
        case .screen, .paste: "開いた設定の一覧で、History Recorder をオンにします。"
        case .clipboard: "確認が出たら許可し、設定で History Recorder を「常に許可」にします。"
        }
    }
}
