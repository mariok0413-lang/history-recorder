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

    private let options: RecordingOptions
    private lazy var pasteWatcher = PasteWatcher { [weak self] in self?.pasted() }

    init(store: Store, options: RecordingOptions) {
        self.store = store
        self.options = options
    }

    /// 記録しない相手か。パスワード管理アプリと自分自身は、設定に関係なくいつも除く。
    private func skips(_ app: AppInfo) -> Bool { app.isExcluded || options.excludedApps.contains(app.name) }

    func start() {
        guard !isRecording else { return }
        isRecording = true
        Task.detached(priority: .utility) { await ButtonFinder.warmUp() }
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

    /// 許可が後から出た時に、監視を付け直す。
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
        pasteWatcher.start()
    }

    private func removeMonitors() {
        pasteWatcher.stop()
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
        guard let app = frontApp(), !skips(app), !app.name.isEmpty else { return }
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
        guard options.copies, let app, !skips(app), !Privacy.isConcealed(types: types) else {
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
        guard options.pastes, let app = frontApp(), !skips(app) else { return }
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
        guard options.clicks, let front = frontApp(), !front.isExcluded else { return }
        let time = Date.now
        let mayShoot = time.timeIntervalSince(lastShot) > 0.35
        if mayShoot { lastShot = time }
        let imgDir = store.imgDir

        // 文字を入力する場所では、打った文字を「名前」として残してしまわないよう読み取らない
        let isText = Self.cursorIs(.iBeam)
        let isLink = Self.cursorIs(.pointingHand)
        let isDock = Self.isInDock(point)
        let keepsAll = options.allClicks

        Task {
            async let shooting = mayShoot ? ClickCapture.shoot(click: point) : nil
            // 後ろにあるウィンドウを押した時は、押された側のアプリの操作として扱う
            let app = await Self.owner(at: point) ?? front
            let shot = await shooting
            guard !skips(app), isRecording else { return }
            let title = await Self.title(app)
            var image: String?
            var name: String?
            if let shot {
                let local = CGPoint(x: point.x - shot.crop.minX, y: point.y - shot.crop.minY)
                let found = await ButtonFinder.find(in: shot.image, size: shot.crop.size, click: local, readsName: !isText)
                // 何でもない所のクリックは、画像も残さずに捨てる
                guard keepsAll || isLink || isDock || (found.isButton && !isText) else { return }
                name = found.name
                let bounds = found.frame?.offsetBy(dx: shot.crop.minX, dy: shot.crop.minY)
                image = await ClickCapture.save(shot, click: point, bounds: bounds, time: time, to: imgDir)
            } else if !keepsAll, CGPreflightScreenCaptureAccess() {
                return // ダブルクリックの2回目など。1回目が記録されているので重ねない
            }
            emit(HistoryEvent(
                time: time, kind: .click, appName: isDock ? "Dock" : app.name, windowTitle: isDock ? "" : title,
                summary: name.map { "「\($0.truncated(to: 60, suffix: "…"))」をクリック" } ?? "クリック",
                detail: name ?? "", imageFile: image, elementName: name))
        }
    }

    /// いま画面に出ているカーソルの種類。文字の上か、リンクの上かを見分ける。
    private static func cursorIs(_ kind: NSCursor) -> Bool {
        guard let cursor = NSCursor.currentSystem else { return false }
        return cursor.image.size == kind.image.size && cursor.hotSpot == kind.hotSpot
    }

    /// Dock の上か。point は左上が原点の画面座標。
    private static func isInDock(_ point: CGPoint) -> Bool {
        guard let top = NSScreen.screens.first?.frame.maxY else { return false }
        let spot = CGPoint(x: point.x, y: top - point.y)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(spot) }) else { return false }
        let free = screen.visibleFrame
        // 上側（メニューバー）は含めず、下と左右だけを見る
        return spot.y < free.minY || spot.x < free.minX || spot.x > free.maxX
    }

    // ほかのアプリの返事を待つ処理は、画面の動きを止めないよう裏で行う
    @concurrent private static func title(_ app: AppInfo) async -> String { SystemProbe.windowTitle(pid: app.pid) }
    @concurrent private static func owner(at point: CGPoint) async -> AppInfo? { SystemProbe.owner(at: point) }
}
