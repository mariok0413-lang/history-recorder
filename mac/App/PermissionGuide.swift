import SwiftUI

/// 初回に出す案内。何を記録するかと、許可の取り方を説明する。
struct PermissionGuide: View {
    let permissions: Permissions
    let finish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("記録を始める準備").font(.title.bold())
                Text("コピー・貼り付け・クリック・アプリの切り替えを、この Mac の中だけに記録します。打った文字そのものと、パスワード管理アプリでの操作は記録しません。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
                if !permissions.allGranted {
                    Text("足りない許可があっても、使える機能だけで始められます。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(permissions.allGranted ? "記録を始める" : "このまま始める", action: finish)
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
                Text(title).font(.headline)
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
        case .accessibility: "アクセシビリティ"
        case .screen: "画面収録"
        case .clipboard: "ほかのアプリからのペースト"
        }
    }

    private var symbol: String {
        switch item {
        case .accessibility: "accessibility"
        case .screen: "rectangle.dashed.badge.record"
        case .clipboard: "doc.on.clipboard"
        }
    }

    private var reason: String {
        switch item {
        case .accessibility: "貼り付けの検知と、ボタンやウィンドウの名前を調べるため"
        case .screen: "クリックした場所の画像を残すため"
        case .clipboard: "コピーした内容を記録するため"
        }
    }

    private var steps: String {
        switch item {
        case .accessibility: "「アプリを選択」ではなく、すべてのアプリを許可するほうを選びます。"
        case .screen: "開いた設定の一覧で、History Recorder をオンにします。一覧に無い時は「＋」から追加します。"
        case .clipboard: "確認が出たら許可し、設定で History Recorder を「常に許可」にします。"
        }
    }
}
