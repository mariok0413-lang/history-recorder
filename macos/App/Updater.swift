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
            phase = .failed("確かめられませんでした。時間をおいて試してください")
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
            let reason = if case UpdateError.notWritable = error { "「アプリケーション」に入れてから試してください" } else { "今の版のまま使えます" }
            withAnimation(HistoryModel.spring) { phase = .failed("更新できませんでした。\(reason)") }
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
                    Label("新しい版 \(update.version.description) があります", systemImage: "arrow.down.circle.fill")
                    Spacer()
                    if updater.phase == .installing {
                        ProgressView().controlSize(.small)
                        Text("更新中…").foregroundStyle(.secondary)
                    } else {
                        Button("あとで") { withAnimation(HistoryModel.spring) { updater.showsNotice = false } }
                        Button("更新する") { Task { await updater.install() } }.buttonStyle(.borderedProminent)
                    }
                }
                if case .failed(let message) = updater.phase {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .font(.callout)
            .padding(10)
            .background(.tint.opacity(0.12), in: .rect(cornerRadius: 10))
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
            LabeledContent("今の版", value: updater.current?.description ?? "―")
            Toggle("新しい版を自動で確かめる", isOn: $updater.automatic)
            LabeledContent {
                switch updater.phase {
                case .checking, .installing: ProgressView().controlSize(.small)
                default:
                    if updater.available != nil {
                        Button("更新する") { Task { await updater.install() } }
                    } else {
                        Button("今すぐ確かめる") { Task { await updater.check() } }
                    }
                }
            } label: {
                switch updater.phase {
                case .checking: Text("確かめています…")
                case .installing: Text("更新中…（終わると開き直します）")
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                case .idle, .latest:
                    if let update = updater.available {
                        Text("新しい版 \(update.version.description) があります")
                    } else {
                        Text(updater.phase == .latest ? "今の版が一番新しいです" : "新しい版")
                    }
                }
            }
        }
    }
}
