import AppKit

/// 記録の本体。クリック・貼り付けの監視と、クリップボード・前面アプリの見回りをまとめる。
/// キーボードは「貼り付け（⌘V）」か「切り取り（⌘X）」かどうかだけを見て、それ以外の入力は一切残さない。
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
    /// コピーしたのがファイルの時の、元のパス。貼り付けた先を探すのに使う
    private var lastCopiedFiles: [String] = []
    private var reading: Task<Void, Never>?
    private var lastAppKey: [String] = []
    private var lastFront: AppInfo?
    private var lastShot = Date.distantPast

    private let options: RecordingOptions
    private lazy var shortcuts = ShortcutWatcher { [weak self] shortcut in
        switch shortcut {
        case .paste: self?.pasted()
        case .cut: self?.cutPressed()
        }
    }
    /// ⌘X を押した時刻とアプリ。直後にクリップボードが変わったら、コピーではなく切り取り
    private var cutting: (time: Date, pid: pid_t)?
    /// メニューの項目を押した時刻と、それが貼り付け・切り取りだったか（名前の読み取りが終わると決まる）
    private var menuPress: (time: Date, command: Task<Privacy.Shortcut?, Never>)?
    /// マウスを押した時の様子。離すまでにドラッグ用の置き場所が変わっていたら、何かを運んだと分かる
    private var press: (count: Int, point: CGPoint, place: Task<Place?, Never>)?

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
        // 止めている間にコピーし直していたら、前にコピーした内容を次の貼り付けに付けない
        if lastChangeCount != NSPasteboard.general.changeCount { copied(nil) }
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
        cutting = nil
        menuPress = nil
        press = nil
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
            MainActor.assumeIsolated {
                self?.pressed(at: point)
                self?.clicked(at: point)
            }
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] event in
            guard let point = event.cgEvent?.location else { return }
            MainActor.assumeIsolated { self?.released(at: point) }
        }) { monitors.append(m) }
        shortcuts.start()
    }

    private func removeMonitors() {
        shortcuts.stop()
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
        // Dock に出ない、裏で動く部品（パスワードや指紋の確認画面など）へ移っただけの時は残さない
        guard let app = frontApp(), app.isRegular, !skips(app), !app.name.isEmpty else { return }
        let title = await Self.title(app)
        let key = [app.name, title]
        guard key != lastAppKey, frontApp()?.pid == app.pid else { return }
        lastAppKey = key
        emit(HistoryEvent(time: .now, kind: .appSwitch, appName: app.name, windowTitle: title, summary: title))
    }

    // MARK: - コピー・切り取り

    private func cutPressed() {
        guard let app = frontApp() else { return }
        checkClipboard(from: app) // 先に済ませていたコピーを、切り取りと取り違えない
        cutting = (.now, app.pid)
    }

    private func checkClipboard(from app: AppInfo?) {
        let count = NSPasteboard.general.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count

        let types = NSPasteboard.general.types?.map(\.rawValue) ?? []
        let cutByKey = cutting.map { $0.pid == app?.pid && Date.now.timeIntervalSince($0.time) < 1 } ?? false
        cutting = nil
        let menu = menuPress.flatMap { Date.now.timeIntervalSince($0.time) < 1.5 ? $0.command : nil }
        guard options.cuts || options.copies, let app, !skips(app), !Privacy.isConcealed(types: types) else {
            copied(nil)
            return
        }
        let time = Date.now
        reading = Task {
            async let content = Self.readClipboard(expecting: count)
            var isCut = cutByKey
            if !isCut, let menu { isCut = await menu.value == .cut }
            let found = await content
            let keeps = isCut ? options.cuts : options.copies
            // 読んでいる間に次のコピーがあった時は、そちらの内容を上書きしない
            if count == lastChangeCount { copied(keeps ? found : nil) }
            guard keeps, let found else { return }
            let title = await Self.title(app)
            emit(HistoryEvent(time: time, kind: isCut ? .cut : .copy, appName: app.name, windowTitle: title,
                              summary: found.summary, detail: found.detail))
        }
    }

    /// 次の貼り付けに付ける内容。分からない時は、ひとつ前のコピーの内容を付けてしまわないよう消しておく
    private func copied(_ content: BoardContent?) {
        lastCopiedSummary = content?.short ?? ""
        lastCopiedFiles = content?.files ?? []
    }

    @concurrent private static func readClipboard(expecting count: Int) async -> BoardContent? {
        BoardContent.read(.general, expecting: count)
    }

    // MARK: - 貼り付け

    private func pasted(at time: Date = .now, since start: FileArrival.EventID = FileArrival.now) {
        checkClipboard(from: frontApp())
        guard options.pastes, let app = frontApp(), !skips(app) else { return }
        let reading = reading
        Task {
            await reading?.value // コピー直後の貼り付けでも、今コピーした内容と結び付ける
            let copied = lastCopiedSummary, files = lastCopiedFiles
            let title = await Self.title(app)
            // Finder に貼り付けたファイルは、できた場所を残す。分からなければ名前だけ
            let arrived = app.pid == Self.running("com.apple.finder")?.pid
                ? await FileArrival.find(files, since: start, within: .seconds(3)) : []
            emit(HistoryEvent(time: time, kind: .paste, appName: app.name, windowTitle: title,
                              summary: copied.isEmpty ? "貼り付け" : "貼り付け：\(copied)",
                              detail: arrived.isEmpty ? copied : arrived.joined(separator: "\n")))
        }
    }

    // MARK: - ドラッグ&ドロップ

    private func pressed(at point: CGPoint) {
        guard options.drags else { return press = nil }
        press = (NSPasteboard(name: .drag).changeCount, point, Task { await Self.place(at: point) })
    }

    private func released(at point: CGPoint) {
        guard let press else { return }
        self.press = nil
        let board = NSPasteboard(name: .drag)
        let count = board.changeCount
        // 範囲選択やウィンドウの移動では、ドラッグ用の置き場所は変わらない
        guard options.drags, count != press.count, hypot(point.x - press.point.x, point.y - press.point.y) > 4,
              !Privacy.isConcealed(types: board.types?.map(\.rawValue) ?? []) else { return }
        let time = Date.now
        Task {
            async let target = Self.place(at: point)
            // 運んだ元か先のどちらかが記録しない相手なら、中身も読まない
            guard let source = await press.place.value, let target = await target, !skips(source.app), !skips(target.app),
                  let moved = await Self.readDrag(expecting: count) else { return }
            // Finder の中で動かした時は、動かした先の場所も残す
            let arrived = target.isFolder ? await Self.follow(moved.files) : []
            let moving = moved.moving(from: source.route, to: target.route, arrived: arrived)
            emit(HistoryEvent(time: time, kind: .drag, appName: target.app.name, windowTitle: target.title,
                              summary: moving.summary, detail: moving.detail))
        }
    }

    /// 物をつかんだ・離した場所の持ち主。デスクトップは窓の一覧に出ないので、Finder として扱う。
    private static func place(at point: CGPoint) async -> Place? {
        if isInDock(point) { return running("com.apple.dock").map { Place(app: $0, title: "", isFolder: false) } }
        let finder = running("com.apple.finder")
        guard let app = await owner(at: point) else {
            return finder.map { Place(app: $0, title: "デスクトップ", isFolder: true) }
        }
        return Place(app: app, title: await title(app, at: point), isFolder: app.pid == finder?.pid)
    }

    private struct Place: Sendable {
        var app: AppInfo
        var title: String
        /// Finder の中なら、題名はフォルダの名前
        var isFolder: Bool

        var route: BoardContent.Place { .init(app: app.name, title: title, isFolder: isFolder) }
    }

    private static func running(_ bundleID: String) -> AppInfo? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first.map(AppInfo.init)
    }

    @concurrent private static func readDrag(expecting count: Int) async -> BoardContent? {
        BoardContent.read(NSPasteboard(name: .drag), expecting: count)
    }

    @concurrent private static func follow(_ files: [String]) async -> [String] {
        await FileTrack(paths: files).moved(within: .seconds(2))
    }

    // MARK: - クリック

    private func clicked(at point: CGPoint) {
        guard options.clicks || options.pastes || options.cuts, let front = frontApp(), !front.isExcluded else { return }
        let time = Date.now, start = FileArrival.now
        let mayShoot = time.timeIntervalSince(lastShot) > 0.35
        if mayShoot { lastShot = time }
        let imgDir = store.imgDir, hidden = Set(options.excludedApps)

        // 文字を入力する場所では、打った文字を「名前」として残してしまわないよう読み取らない
        let isText = Self.cursorIs(.iBeam)
        let isLink = Self.cursorIs(.pointingHand)
        let isDock = Self.isInDock(point)
        let keepsAll = options.allClicks
        let keepsClick = options.clicks
        let (names, name) = AsyncStream.makeStream(of: String?.self)
        let command = Task { () -> Privacy.Shortcut? in
            guard await Self.isMenu(at: point) else { return nil }
            for await name in names { return name.flatMap(Privacy.menuCommand) }
            return nil
        }
        menuPress = (time, command)
        Task {
            // 前面のアプリが変わっていたら、どこに貼り付けたか分からないので残さない
            if await command.value == .paste, frontApp()?.pid == front.pid { pasted(at: time, since: start) }
        }

        Task {
            defer { name.finish() }
            // クリックを記録しない設定の時は、メニューの上でなければ画面を写さない
            if !keepsClick, await !Self.isMenu(at: point) { return }
            async let shooting = mayShoot ? ClickCapture.shoot(click: point, hiding: hidden) : nil
            // 後ろにあるウィンドウを押した時は、押された側のアプリの操作として扱う
            let app = await Self.owner(at: point) ?? front
            let shot = await shooting
            guard !skips(app), isRecording else { return }
            let title = await Self.title(app)
            var image: String?
            var label: String?
            if let shot {
                let local = CGPoint(x: point.x - shot.crop.minX, y: point.y - shot.crop.minY)
                let found = await ButtonFinder.find(in: shot.image, size: shot.crop.size, click: local, readsName: !isText)
                name.yield(found.name)
                guard keepsClick else { return }
                // 何でもない所のクリックは、画像も残さずに捨てる
                guard keepsAll || isLink || isDock || (found.isButton && !isText) else { return }
                label = found.name
                let bounds = found.frame?.offsetBy(dx: shot.crop.minX, dy: shot.crop.minY)
                image = await ClickCapture.save(shot, click: point, bounds: bounds, time: time, to: imgDir)
            } else if !keepsClick || !keepsAll && CGPreflightScreenCaptureAccess() {
                return // ダブルクリックの2回目など。1回目が記録されているので重ねない
            }
            emit(HistoryEvent(
                time: time, kind: .click, appName: isDock ? "Dock" : app.name, windowTitle: isDock ? "" : title,
                summary: HistoryEvent.clickSummary(label),
                detail: label ?? "", imageFile: image, elementName: label))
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
    @concurrent private static func title(_ app: AppInfo) async -> String {
        app.hidesTitle ? "" : SystemProbe.windowTitle(pid: app.pid)
    }
    @concurrent private static func title(_ app: AppInfo, at point: CGPoint) async -> String {
        app.hidesTitle ? "" : SystemProbe.windowTitle(pid: app.pid, at: point)
    }
    @concurrent private static func isMenu(at point: CGPoint) async -> Bool { SystemProbe.isMenu(at: point) }
    @concurrent private static func owner(at point: CGPoint) async -> AppInfo? { SystemProbe.owner(at: point) }
}
