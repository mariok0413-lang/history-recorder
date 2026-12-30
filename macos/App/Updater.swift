import AppKit
import Observation
import SwiftUI

/// アプリの中からの更新。新しい版があるかを見るだけで、押されるまで入れない。
@MainActor @Observable
final class Updater {
    enum Phase: Equatable { case idle, checking, latest, installing, failed(String) }

    private(set) var phase = Phase.idle
    private(set) var available: AppUpdate?
    /// パネルの上のお知らせ。「あとで」を押すと、次に確かめる時まで隠れる
    var showsNotice = false
    var automatic: Bool { didSet { UserDefaults.standard.set(automatic, forKey: "checksForUpdates") } }

    let current = AppVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    var isBusy: Bool { phase == .checking || phase == .installing }

    @ObservationIgnored private var nextCheck = Date.distantPast
    /// 覚えた物や Cookie を使わない、その場限りの通信
    @ObservationIgnored private let session = URLSession(configuration: .ephemeral)

    init() {
        automatic = UserDefaults.standard.object(forKey: "checksForUpdates") as? Bool ?? true
    }

    /// 始まった時と、1日に1回。つながらなかった時は、1時間後にもう一度見る。
    func checkIfDue() {
        guard automatic, !isBusy, Date.now >= nextCheck else { return }
        nextCheck = .now.addingTimeInterval(24 * 60 * 60)
        Task {
            await check()
            if case .failed = phase {
                phase = .idle // 自動の時は、つながらないだけで騒がない
                nextCheck = .now.addingTimeInterval(60 * 60)
            }
        }
    }

    func check() async {
        guard !isBusy, let current else { return }
        phase = .checking
        do {
            let (list, response) = try await session.data(from: AppUpdate.feed)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.failed("status") }
            let found = try AppUpdate.newest(in: list, after: current)
            withAnimation(HistoryModel.spring) {
                available = found
                showsNotice = found != nil
                phase = found == nil ? .latest : .idle
            }
        } catch {
            phase = .failed("アップデートを確認できませんでした。あとでやり直してください")
        }
    }

    func install() async {
        guard !isBusy, let available else { return }
        withAnimation(HistoryModel.spring) { phase = .installing }
        do {
            let app = Bundle.main.bundleURL
            guard UpdateInstaller.canReplace(app) else { throw UpdateError.notWritable }
            let (dmg, response) = try await session.download(from: available.url)
            defer { try? FileManager.default.removeItem(at: dmg) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError.failed("status") }
            try await Self.replace(app, with: dmg, available)
            try UpdateInstaller.reopenAfterExit(app)
            NSApp.terminate(nil)
        } catch {
            let reason = if case UpdateError.notWritable = error { "「アプリケーション」に入れてからお試しください" } else { "現在のバージョンのまま使えます" }
            withAnimation(HistoryModel.spring) { phase = .failed("アップデートできませんでした。\(reason)") }
        }
    }

    @concurrent private static func replace(_ app: URL, with dmg: URL, _ update: AppUpdate) async throws {
        try UpdateInstaller.install(dmg: dmg, update: update, over: app)
    }

    #if DEBUG
    /// 見た目を確かめるための、作り物の状態
    func preview(_ update: AppUpdate?, _ phase: Phase) { (available, showsNotice, self.phase) = (update, update != nil, phase) }
    #endif
}

/// パネルの上に出す「新しい版があります」
struct UpdateNotice: View {
    let updater: Updater

    var body: some View {
        if updater.showsNotice, let update = updater.available {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Label("アップデートが入手可能：\(update.version.description)", systemImage: "arrow.down.circle.fill")
                    Spacer()
                    if updater.phase == .installing {
                        ProgressView().controlSize(.small)
                        Text("アップデート中…").foregroundStyle(.secondary)
                    } else {
                        Button("あとで") { withAnimation(HistoryModel.spring) { updater.showsNotice = false } }
                        Button("今すぐアップデート") { Task { await updater.install() } }.prominent()
                    }
                }
                if case .failed(let message) = updater.phase {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Contrast.warning)
                }
            }
            .font(.callout)
            .padding(10)
            .surface(.tint.opacity(0.12), radius: 10, edge: Contrast.yellow)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .transition(.opacity)
        }
    }
}

/// 設定の一番下の「アップデート」
struct UpdateSettings: View {
    @Bindable var updater: Updater

    var body: some View {
        Section("アップデート") {
            LabeledContent("現在のバージョン", value: updater.current?.description ?? "―")
            Toggle("アップデートを自動で確認", isOn: $updater.automatic)
            LabeledContent {
                switch updater.phase {
                case .checking, .installing: ProgressView().controlSize(.small)
                default:
                    if updater.available != nil {
                        Button("今すぐアップデート") { Task { await updater.install() } }
                    } else {
                        Button("アップデートを確認") { Task { await updater.check() } }
                    }
                }
            } label: {
                switch updater.phase {
                case .checking: Text("アップデートを確認中…")
                case .installing: Text("アップデート中…（完了後に自動で再起動します）")
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Contrast.warning)
                case .idle, .latest:
                    if let update = updater.available {
                        Text("アップデートが入手可能：\(update.version.description)")
                    } else {
                        Text(updater.phase == .latest ? "最新です" : "利用可能なアップデート")
                    }
                }
            }
        }
    }
}
