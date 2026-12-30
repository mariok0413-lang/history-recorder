import Foundation
import Testing

private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

private func temporaryStore() throws -> Store {
    let store = Store(root: FileManager.default.temporaryDirectory.appending(path: "hr-\(UUID().uuidString)"))
    try store.prepare()
    return store
}

struct TimestampTests {
    /// 速い読み方でも、Mac の標準の読み方と同じ日時になる
    @Test func readsTimesLikeFormatter() {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"
        for text in ["2026-12-30T04:08:09", "2024-02-29T23:59:59", "2000-02-29T00:00:00", "1970-01-01T00:00:00", "2100-03-01T12:00:00", "1999-12-31T23:59:59"] {
            for zone in ["+09:00", "-03:30", "+00:00"] {
                #expect(Timestamp.date(from: text + zone) == f.date(from: text + zone), "\(text)\(zone)")
            }
        }
        for bad in ["2026-02-29T00:00:00Z", "2026-13-01T00:00:00Z", "2026-12-30T24:00:00Z", "2026-12-30 04:08:09Z", "2026-12-3aT04:08:09Z"] {
            #expect(Timestamp.date(from: bad) == nil, "\(bad)")
        }
    }

    @Test(arguments: [
        "2026-12-27T21:09:00.5000000+09:00", "2026-12-27T21:09:00.5+09:00",
        "2026-12-27T21:09:00.5", "2026-12-27T12:09:00.5Z", "2026-12-27T07:09:00.5-05:00",
    ])
    func readsEveryDotNetForm(text: String) throws {
        let date = try #require(Timestamp.date(from: text, timeZone: tokyo))
        #expect(Timestamp.string(from: date, timeZone: tokyo) == "2026-12-27T21:09:00.500+09:00")
    }

    @Test func rejectsGarbage() {
        #expect(Timestamp.date(from: "きのう") == nil)
        #expect(Timestamp.date(from: "2026-12-27T21:09:00+xx") == nil)
    }
}

struct StoreTests {
    /// Windows 版（System.Text.Json）が実際に書く形：BOM・\u エスケープ・7桁の小数・null
    @Test func readsWindowsLog() throws {
        let store = try temporaryStore()
        let day = try #require(Timestamp.date(from: "2026-12-27T12:00:00"))
        let offset = String(Timestamp.string(from: day).suffix(6))
        let log = """
        \u{FEFF}{"Time":"2026-12-27T21:09:00.1234567\(offset)","Kind":1,"AppName":"notepad","WindowTitle":"\\u7121\\u984C","Summary":"\\u3042","Detail":"\\u3042\\r\\n\\u3044","ImageFile":null,"ElementName":null}
        broken line

        {"Time":"2026-12-27T21:10:00\(offset)","Kind":3,"AppName":"chrome","WindowTitle":"","Summary":"x","Detail":"","ImageFile":"click-20261227-211000-000.png","ElementName":null}

        """
        try Data(log.utf8).write(to: store.logURL(for: day))
        let events = store.load(day: day)
        #expect(events.count == 2)
        #expect(events[0].kind == .copy)
        #expect(events[0].windowTitle == "無題")
        #expect(events[0].detail == "あ\r\nい")
        #expect(Timestamp.format(events[0].time, "HH:mm:ss") == "21:09:00")
        #expect(events[1].imageFile == "click-20261227-211000-000.png")
    }

    @Test func writesWindowsFieldNames() throws {
        let store = try temporaryStore()
        let now = Date.now
        try store.append(HistoryEvent(time: now, kind: .paste, appName: "メモ", summary: "a/b\n「c」"))
        try store.append(HistoryEvent(time: now, kind: .click, elementName: "保存"))
        let lines = try String(contentsOf: store.logURL(for: now), encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 2)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
        #expect(Set(json.keys) == ["Time", "Kind", "AppName", "WindowTitle", "Summary", "Detail", "ImageFile", "ElementName"])
        #expect(json["Kind"] as? Int == 2)
        #expect(json["ImageFile"] is NSNull)
        #expect(store.load(day: now).map(\.summary) == ["a/b\n「c」", ""])
    }

    /// 消すのは、期限より前の記録と、そこに書いてある画像だけ
    @Test func deletesOnlyOldLogsAndTheirImages() throws {
        let store = try temporaryStore()
        func add(_ day: String, _ image: String) throws {
            let time = try #require(Timestamp.date(from: "\(day)T12:00:00"))
            try store.append(HistoryEvent(time: time, kind: .click, imageFile: image))
            try Data().write(to: store.imgDir.appending(path: image))
        }
        try add("2026-11-01", "old.png")
        try add("2026-11-02", "kept.png")
        let others = [store.logDir.appending(path: "memo.jsonl"), store.logDir.appending(path: "2026-11-01.txt"), store.imgDir.appending(path: "unknown.png")]
        for url in others { try Data().write(to: url) }

        store.deleteLogs(before: try #require(Timestamp.date(from: "2026-11-02T18:00:00")))

        let fm = FileManager.default
        #expect(try fm.contentsOfDirectory(atPath: store.logDir.path).sorted() == ["2026-11-01.txt", "2026-11-02.jsonl", "memo.jsonl"])
        #expect(try fm.contentsOfDirectory(atPath: store.imgDir.path).sorted() == ["kept.png", "unknown.png"])
    }

    @Test func imageNameCannotEscapeFolder() {
        let store = Store(root: URL(filePath: "/tmp/hr"))
        #expect(store.imageURL("../../secret.png")?.path == "/tmp/hr/img/secret.png")
        #expect(store.imageURL("..") == nil)
    }
}

struct TreeTests {
    private func event(_ text: String, _ app: String, detail: String = "") -> HistoryEvent {
        HistoryEvent(time: Timestamp.date(from: "2026-12-27T\(text)")!, kind: .click, appName: app, detail: detail)
    }

    @Test func groupsNewestFirst() {
        let roots = TreeBuilder.build([event("10:00:01", "A"), event("10:00:02", "B"), event("10:00:03", "B"), event("10:01:00", "B")])
        #expect(roots.map(\.id) == ["m2026/12/27 10:01", "m2026/12/27 10:00"])
        #expect(roots[1].children.map(\.children.count) == [1, 1]) // B の2件は1つにまとまる
    }

    @Test func idsSurviveNewEvents() {
        let before = [event("10:00:01", "A"), event("10:00:02", "A")]
        let old = TreeBuilder.build(before)
        let new = TreeBuilder.build(before + [event("10:00:03", "A"), event("10:00:04", "B")])
        #expect(new[0].id == old[0].id)
        #expect(new[0].children.last?.id == old[0].children[0].id)
    }

    /// 切り替えただけのアプリは「アクティブ」の中に入り、操作が増えたら外へ出る
    @Test func appSwitchIsTheBranchItself() {
        let start = HistoryEvent(time: Timestamp.date(from: "2026-12-27T10:00:01")!, kind: .appSwitch, appName: "A")
        let old = TreeBuilder.build([start])
        #expect(old[0].children.map(\.content) == [.active])
        #expect(old[0].children[0].children.map(\.content) == [.switched(time: start.time, name: "A", title: "")])
        #expect(TreeBuilder.rows(old, expanded: ["m2026/12/27 10:00", "s2026/12/27 10:00"]).map(\.isExpandable) == [true, true, false])
        let new = TreeBuilder.build([start, event("10:00:02", "A")])
        #expect(new[0].children.map(\.id) == ["a1"])
        #expect(new[0].children.map(\.children.count) == [1])
    }

    /// 裏で動く部品へ移っただけの記録は出さない。そこでした操作は出す
    @Test func hidesBackgroundTools() {
        func at(_ second: Int, _ kind: EventKind, _ app: String) -> HistoryEvent {
            HistoryEvent(time: Timestamp.date(from: "2026-12-27T10:00:0\(second)")!, kind: kind, appName: app)
        }
        let events = [at(1, .appSwitch, "A"), at(2, .appSwitch, "coreautha"), at(3, .appSwitch, "UserNotificationCenter"), at(4, .click, "UserNotificationCenter")]
        let apps = TreeBuilder.build(events)[0].children
        #expect(apps.map(\.id) == ["a3", "s2026/12/27 10:00"])
        #expect(TreeBuilder.build([events[1]]).isEmpty)
        #expect(TreeBuilder.build(events, filter: TreeFilter(kinds: [.appSwitch]))[0].children[0].children.map(\.id) == ["a0"])
    }

    /// 切り替えただけのアプリは、見出しの中で1つの「アクティブ」に集める。操作のあるアプリは入れない
    @Test func gathersSwitches() {
        func active(_ text: String, _ app: String) -> HistoryEvent {
            HistoryEvent(time: Timestamp.date(from: "2026-12-27T\(text)")!, kind: .appSwitch, appName: app)
        }
        let events = [active("10:00:01", "A"), active("10:00:02", "B"), active("10:00:03", "C"), event("10:00:04", "C"), active("10:00:05", "D"), active("10:00:06", "A")]
        let apps = TreeBuilder.build(events)[0].children
        #expect(apps.map(\.id) == ["s2026/12/27 10:00", "a3"])
        #expect(apps.map(\.children).map { $0.map(\.id) } == [["a5", "a4", "a1", "a0"], ["e3"]])
    }

    /// 同じアプリも同じ操作も、続いた時だけ1つにまとめる。間に別の物が入ったら分ける
    @Test func gathersOnlyWhatContinues() {
        func made(_ second: Int, _ kind: EventKind, _ app: String, _ title: String) -> HistoryEvent {
            HistoryEvent(time: Timestamp.date(from: "2026-12-27T10:00:0\(second)")!, kind: kind, appName: app, windowTitle: title)
        }
        let events = [made(1, .click, "Safari", "天気"), made(2, .click, "Finder", "書類"), made(3, .copy, "Safari", "ニュース"),
                      made(4, .click, "Safari", "ニュース"), made(5, .click, "Safari", "天気"), made(6, .copy, "Safari", "天気")]
        let apps = TreeBuilder.build(events)[0].children
        #expect(apps.map(\.id) == ["a2", "a1", "a0"])
        #expect(apps.map(\.content) == [.app(name: "Safari", title: "", count: 4), .app(name: "Finder", title: "書類", count: 1), .app(name: "Safari", title: "天気", count: 1)])
        let safari = apps[0].children
        #expect(safari.map(\.id) == ["e5", "r3", "e2"]) // コピーは、間にクリックが入ったので別々
        #expect(safari[1].content == .run(.click, time: events[4].time, count: 2))
        #expect(safari[1].children.map(\.id) == ["e4", "e3"])
        #expect(safari[1].children.map(\.window) == ["天気", "ニュース"])
        #expect(apps[1].children.map(\.window) == [""]) // 題名が同じなら、枝に出るので行には出さない
        #expect((safari + apps[1].children).filter { !$0.children.isEmpty }.map(\.id) == ["r3"]) // 1件だけの操作は、開く物が無い
        #expect(TreeBuilder.build(events + [made(7, .copy, "Safari", "天気")])[0].children[0].children[0].id == "r5") // 続いたら、まとまる
    }

    /// 間に切り替えだけのアプリが入っても、操作が続いていれば分けない
    @Test func switchingDoesNotSplit() {
        let pass = HistoryEvent(time: Timestamp.date(from: "2026-12-27T10:00:02")!, kind: .appSwitch, appName: "B")
        let apps = TreeBuilder.build([event("10:00:01", "A"), pass, event("10:00:03", "A")])[0].children
        #expect(apps.map(\.id) == ["a0", "s2026/12/27 10:00"])
        #expect(apps[0].children.map(\.id) == ["r0"])
    }

    /// 時刻の見出しを開くと、アプリの中まで見える。まとめた枝は、押した枝だけ開く
    @Test func openingHeadingShowsOperations() {
        let roots = TreeBuilder.build([event("10:00:01", "A"), event("10:00:02", "B"), event("10:00:03", "B")])
        #expect(TreeBuilder.opening(roots[0].id, in: roots) == [roots[0].id, "a0", "a1"])
        #expect(TreeBuilder.opening("r1", in: roots) == ["r1"])
    }

    /// 開かなくても詳細まで読める文になる
    @Test func listedTextHasEverything() {
        func listed(_ kind: EventKind, _ summary: String, _ detail: String) -> [String] {
            let text = HistoryEvent(time: .now, kind: kind, appName: "A", summary: summary, detail: detail).listed
            return [text.title, text.note]
        }
        #expect(listed(.click, "「次へ」をクリック", "次へ") == ["次へ", ""])
        #expect(listed(.click, "クリック", "") == ["クリック", ""])
        #expect(listed(.copy, "コピー：一行目", "一行目\n二行目") == ["一行目\n二行目", ""])
        #expect(listed(.copy, "ファイル：a.txt", "/tmp/a.txt") == ["ファイル：a.txt", ""]) // パスは「場所：」の行に出る
        #expect(listed(.drag, "ファイル：a.txt（元 → 先）", "/元/a.txt\n\nどこから：元\nどこへ：先\n移した先：/先/a.txt")
            == ["a.txt", "元 → 先\nドラッグ：/元/a.txt\nドロップ：/先/a.txt"])
    }

    /// ファイルなら「場所：パス」、文字なら「アプリ：名前　題名」。題名を残さないアプリは名前だけ
    @Test func showsWhereItHappened() {
        func place(_ kind: EventKind, _ summary: String = "", _ detail: String = "", title: String = "書類") -> String? {
            HistoryEvent(time: .now, kind: kind, appName: "Finder", windowTitle: title, summary: summary, detail: detail).place.map { $0.label + $0.text }
        }
        #expect(place(.copy, "ファイル：a.txt", "/元/a.txt") == "場所：/元/a.txt")
        #expect(place(.cut, "ファイル 2 件", "/元/a\n/元/b") == "場所：/元/a\n/元/b")
        #expect(place(.paste, "貼り付け：a.txt", "/先/a 2.txt") == "場所：/先/a 2.txt")
        #expect(place(.paste, "貼り付け：a.txt", "a.txt") == "アプリ：Finder　書類") // 場所が分からなかった時と、前の記録
        #expect(place(.copy, "/usr/bin", "/usr/bin") == "アプリ：Finder　書類") // パスの形をした、ただの文字
        #expect(place(.paste, "貼り付け：/usr/bin", "/usr/bin") == "アプリ：Finder　書類")
        #expect(place(.cut, "文", "文", title: "") == "アプリ：Finder")
        for kind in [EventKind.click, .drag, .appSwitch] { #expect(place(kind) == nil) }
    }

    /// 10分ごとなら 02:20 から 02:29 までが1つの見出しに入る
    @Test func groupsByInterval() {
        let events = ["10:09:59", "10:10:00", "10:19:59", "10:20:00"].map { event($0, "A") }
        func headings(_ interval: GroupInterval) -> [String] {
            TreeBuilder.build(events, every: interval).map { if case .minute(let text) = $0.content { String(text.dropFirst(11)) } else { "" } }
        }
        #expect(headings(.one) == ["10:20", "10:19", "10:10", "10:09"])
        #expect(headings(.five) == ["10:20 〜 10:24", "10:15 〜 10:19", "10:10 〜 10:14", "10:05 〜 10:09"])
        #expect(headings(.ten) == ["10:20 〜 10:29", "10:10 〜 10:19", "10:00 〜 10:09"])
        #expect(headings(.thirty) == ["10:00 〜 10:29"])
        #expect(TreeBuilder.build(events, every: .ten)[1].id == "m2026/12/27 10:10")
    }

    /// 時間帯は、始まりから終わりの1分までを丸ごと含む
    @Test func showsOnlyChosenTimes() {
        let events = ["08:59:59", "09:00:00", "12:00:59", "12:01:00"].map { event($0, "A") }
        func shown(_ times: DayTimes) -> [String] {
            TreeBuilder.build(events, in: times.span(on: events[0].time)).flatMap(\.children).flatMap(\.children).map(\.id)
        }
        #expect(shown(DayTimes(from: 9 * 60, until: 12 * 60)) == ["e2", "e1"])
        #expect(shown(DayTimes()).count == 4)
        #expect(DayTimes.minutes(DayTimes.date(9 * 60 + 5, on: .now)) == 9 * 60 + 5)
        #expect(DayTimes(from: 10, until: 9).isReversed && !DayTimes(from: 9, until: 9).isReversed)
    }

    @Test func filterHidesOnlyWhatDoesNotMatch() {
        let at = { (t: String) in Timestamp.date(from: "2026-12-27T\(t)")! }
        let events = [
            HistoryEvent(time: at("10:00:01"), kind: .appSwitch, appName: "A"),
            HistoryEvent(time: at("10:01:01"), kind: .copy, appName: "B"),
            HistoryEvent(time: at("10:01:02"), kind: .click, appName: "B"),
        ]
        func shape(_ filter: TreeFilter) -> [[Int]] { TreeBuilder.build(events, filter: filter).map { $0.children.map(\.children.count) } }
        #expect(shape(TreeFilter()) == [[2], [1]])
        #expect(shape(TreeFilter(apps: ["A"])) == [[1]]) // 切り替わっただけの枝も残る
        #expect(shape(TreeFilter(kinds: [.copy])) == [[1]])
        #expect(shape(TreeFilter(apps: ["A"], kinds: [.copy])) == [])
        // 「アクティブ」で絞ると、操作をしたアプリの切り替えも1つの枝に並ぶ
        let start = HistoryEvent(time: at("10:01:00"), kind: .appSwitch, appName: "B")
        let active = TreeBuilder.build(events + [start], filter: TreeFilter(kinds: [.appSwitch]))
        #expect(active.map { $0.children.map(\.content) } == [[.active], [.active]])
        #expect(active[0].children[0].children.map(\.id) == ["a3"])
        // 絞り込んでも同じ操作は同じ id
        #expect(TreeBuilder.build(events, filter: TreeFilter(kinds: [.copy]))[0].children[0].children[0].id == "e1")
    }

    @Test func rowsCarryGuideLines() {
        let roots = TreeBuilder.build([event("10:00:01", "A", detail: "x"), event("10:00:02", "B")])
        let all = TreeBuilder.rows(roots, expanded: ["m2026/12/27 10:00", "a0", "a1"])
        #expect(all.map(\.depth) == [0, 1, 2, 1, 2])
        #expect(all[2].passThrough == [true])  // B の下を、A へ続く線が通る
        #expect(all[4].passThrough == [false])
        #expect(TreeBuilder.rows(roots, expanded: []).count == 1)
    }
}

struct PrivacyTests {
    @Test func passwordManagers() {
        #expect(Privacy.isPasswordManager(names: ["1Password"], bundleID: nil))
        #expect(Privacy.isPasswordManager(names: ["KeePassXC"], bundleID: nil))
        #expect(Privacy.isPasswordManager(names: ["パスワード"], bundleID: "com.apple.Passwords"))
        #expect(!Privacy.isPasswordManager(names: ["Safari", nil], bundleID: "com.apple.Safari"))
        #expect(Privacy.isConcealed(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]))
    }

    @Test func onlyCommandVIsPaste() {
        #expect(Privacy.shortcut(control: false, characters: "v", keyCode: 9) == .paste)
        #expect(Privacy.shortcut(control: false, characters: "V", keyCode: 9) == .paste)
        #expect(Privacy.shortcut(control: false, characters: "ひ", keyCode: 9) == .paste)
        #expect(Privacy.shortcut(control: false, characters: "k", keyCode: 9) == nil)
        #expect(Privacy.shortcut(control: false, characters: "c", keyCode: 8) == nil)
        #expect(Privacy.shortcut(control: false, characters: "x", keyCode: 7) == .cut)
        #expect(Privacy.shortcut(control: false, characters: "さ", keyCode: 7) == .cut)
        #expect(Privacy.shortcut(control: true, characters: "x", keyCode: 7) == nil)
    }

    @Test func truncationKeepsEmojiWhole() {
        #expect("あいう".truncated(to: 3, suffix: "…") == "あいう")
        #expect("あ👨‍👩‍👧い".truncated(to: 3, suffix: "…") == "あ…")
        #expect("a\r\nb".firstLine == "a")
    }
}
