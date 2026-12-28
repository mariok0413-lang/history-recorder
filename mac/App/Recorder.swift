import AppKit

/// 記録の本体。クリック・貼り付けの監視と、クリップボード・前面アプリの見回りをまとめる。
/// キーボードは「貼り付け（⌘V）」かどうかだけを見て、それ以外の入力は一切残さない。
@MainActor
final class Recorder {
    private(set) var isRecording = false
    var onEvent: ((HistoryEvent) -> Void)?

    private let store: Store
    private var monitors: [Any] = []
    private var loops: [Task<Void, Never>] = []
    private var activation: (any NSObjectProtocol)?
    private var activity: (any NSObjectProtocol)?

    private var lastChangeCount = 0
    private var lastCopiedSummary = ""
    private var reading: Task<Void, Never>?
    private var lastAppKey: [String] = []
    private var lastFront: AppInfo?
    private var lastShot = Date.distantPast

    init(store: Store) { self.store = store }

    func start() {
        guard !isRecording else { return }
        isRecording = true
        lastChangeCount = NSPasteboard.general.changeCount
        lastFront = frontApp()
        // 画面を隠している間も、見回りの間隔が延びないようにする（Mac のスリープは妨げない）
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "操作の記録")
        installMonitors()

        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.appActivated() }
        }
        loops = [
            Task { [weak self] in
                while !Task.isCancelled {
                    self?.checkClipboard(from: self?.frontApp())
                    try? await Task.sleep(for: .milliseconds(400))
                }
            },
            Task { [weak self] in
                while !Task.isCancelled {
                    await self?.checkFrontApp()
                    try? await Task.sleep(for: .milliseconds(800))
                }
            },
        ]
    }

    func stop() {
        guard isRecording else { return }
        isRecording = false
        loops.forEach { $0.cancel() }
        loops = []
        removeMonitors()
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activation = nil
        activity = nil
    }

    /// アクセシビリティの許可が後から出た時に、監視を付け直す。
    func permissionsChanged() {
        guard isRecording else { return }
        removeMonitors()
        installMonitors()
    }

    // MARK: - 監視（ほかのアプリの操作だけが届き、自分自身の操作は届かない）

    private func installMonitors() {
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] event in
            guard let point = event.cgEvent?.location else { return }
            MainActor.assumeIsolated { self?.clicked(at: point) }
        }) { monitors.append(m) }

        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard Privacy.isPaste(
                command: event.modifierFlags.contains(.command), control: event.modifierFlags.contains(.control),
                characters: event.charactersIgnoringModifiers, keyCode: event.keyCode) else { return }
            MainActor.assumeIsolated { self?.pasted() }
        }) { monitors.append(m) }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    private func frontApp() -> AppInfo? {
        NSWorkspace.shared.frontmostApplication.map(AppInfo.init)
    }

    private func emit(_ event: HistoryEvent) {
        guard isRecording else { return }
        onEvent?(event)
    }

    // MARK: - アプリの切り替え

    private func appActivated() {
        // 切り替え直前のコピーを、切り替え先のアプリの操作と取り違えない。
        // （パスワード管理アプリでコピーしてすぐ離れた場合も、ここで除外できる）
        checkClipboard(from: lastFront)
        lastFront = frontApp()
    }

    private func checkFrontApp() async {
        guard let app = frontApp(), !app.isExcluded, !app.name.isEmpty else { return }
        let title = await Self.title(app)
        let key = [app.name, title]
        guard key != lastAppKey, frontApp()?.pid == app.pid else { return }
        lastAppKey = key
        emit(HistoryEvent(time: .now, kind: .appSwitch, appName: app.name, windowTitle: title, summary: title))
    }

    // MARK: - コピー

    private func checkClipboard(from app: AppInfo?) {
        let count = NSPasteboard.general.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count

        let types = NSPasteboard.general.types?.map(\.rawValue) ?? []
        guard let app, !app.isExcluded, !Privacy.isConcealed(types: types) else {
            // 直後の貼り付けに、ひとつ前のコピーの内容を付けてしまわないよう消しておく
            lastCopiedSummary = ""
            return
        }
        let time = Date.now
        reading = Task {
            guard let copied = await Self.readClipboard(expecting: count) else {
                lastCopiedSummary = ""
                return
            }
            lastCopiedSummary = copied.short
            let title = await Self.title(app)
            emit(HistoryEvent(time: time, kind: .copy, appName: app.name, windowTitle: title,
                              summary: copied.summary, detail: copied.detail))
        }
    }

    private struct Copied: Sendable {
        var short: String
        var summary: String
        var detail: String
    }

    @concurrent
    private static func readClipboard(expecting count: Int) async -> Copied? {
        let board = NSPasteboard.general
        // Finder でのコピーはファイル名も文字として入るため、ファイルを先に見る
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = board.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        let text = urls.isEmpty ? board.string(forType: .string) : nil
        // 読んでいる間に中身が入れ替わっていたら使わない（新しい方は次の見回りで判定する）
        guard board.changeCount == count else { return nil }

        if !urls.isEmpty {
            let names = urls.map(\.lastPathComponent)
            return Copied(
                short: names.joined(separator: ", "),
                summary: urls.count == 1 ? "ファイル：\(names[0])" : "ファイル \(urls.count) 件",
                detail: urls.map { $0.path(percentEncoded: false) }.joined(separator: "\n"))
        }
        guard let text, !text.isEmpty else { return nil }
        let summary = text.firstLine.truncated(to: 60, suffix: "…")
        return Copied(short: summary, summary: summary, detail: text.truncated(to: 4000, suffix: "\n…（以下省略）"))
    }

    // MARK: - 貼り付け

    private func pasted() {
        checkClipboard(from: frontApp())
        guard let app = frontApp(), !app.isExcluded else { return }
        let time = Date.now
        let reading = reading
        Task {
            await reading?.value // コピー直後の貼り付けでも、今コピーした内容と結び付ける
            let copied = lastCopiedSummary
            let title = await Self.title(app)
            emit(HistoryEvent(time: time, kind: .paste, appName: app.name, windowTitle: title,
                              summary: copied.isEmpty ? "貼り付け" : "貼り付け：\(copied)", detail: copied))
        }
    }

    // MARK: - クリック

    private func clicked(at point: CGPoint) {
        guard let front = frontApp(), !front.isExcluded else { return }
        let time = Date.now
        let mayShoot = time.timeIntervalSince(lastShot) > 0.35
        if mayShoot { lastShot = time }
        let imgDir = store.imgDir

        Task {
            async let shooting = mayShoot ? ClickCapture.shoot(click: point) : nil
            let element = await Self.element(at: point)
            let shot = await shooting
            // 後ろにあるウィンドウを押した時は、押された側のアプリの操作として扱う
            var app = front
            if let pid = element?.pid, pid != front.pid, let running = NSRunningApplication(processIdentifier: pid) {
                let owner = AppInfo(running)
                if owner.isExcluded { return }
                if owner.isRegular { app = owner }
            }
            let title = await Self.title(app)
            var image: String?
            if let shot, isRecording {
                image = await ClickCapture.save(shot, click: point, bounds: element?.bounds, time: time, to: imgDir)
            }
            let name = element?.name
            emit(HistoryEvent(
                time: time, kind: .click, appName: app.name, windowTitle: title,
                summary: name.map { "「\($0.firstLine.truncated(to: 60, suffix: "…"))」をクリック" } ?? "クリック",
                detail: name ?? "", imageFile: image, elementName: name))
        }
    }

    // ほかのアプリの返事を待つ処理は、画面の動きを止めないよう裏で行う
    @concurrent private static func title(_ app: AppInfo) async -> String { SystemProbe.windowTitle(pid: app.pid) }
    @concurrent private static func element(at point: CGPoint) async -> ElementInfo? { SystemProbe.element(at: point) }
}
