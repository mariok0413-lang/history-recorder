import CoreServices
import Foundation
import Synchronization

/// 貼り付けたファイルが、どこにできたかを調べる。
/// ディスクの変化の知らせ（場所の名前だけ）を短い間だけ受け取り、貼り付けた物と同じ名前の物を探す。中身は開かない。
enum FileArrival {
    typealias EventID = FSEventStreamEventId

    /// 貼り付けた瞬間の番号。ここから後の変化だけを見る。
    static var now: EventID { FSEventsGetCurrentEventId() }

    /// 新しくできた場所。全部見つかるか、時間が来るまで待つ。
    static func find(_ files: [String], since: EventID, within limit: Duration, under root: String = "/") async -> [String] {
        guard !files.isEmpty else { return [] }
        let watch = Watch(files: files)
        guard let stream = watch.start(since: since, root: root) else { return [] }
        defer {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        let end = ContinuousClock.now + limit
        while ContinuousClock.now < end, !Task.isCancelled, watch.found.count < files.count {
            try? await Task.sleep(for: .milliseconds(100))
        }
        // フォルダでは中の物の知らせが先に届くことがあるので、外側の知らせも待つ
        if !watch.found.isEmpty { try? await Task.sleep(for: .milliseconds(400)) }
        let found = watch.found
        return files.compactMap { found[$0] }
    }

    /// path が、file を貼り付けてできた物らしいか。同じ名前がある時に付く「a 2.txt」「aのコピー.txt」も含める。
    static func isCopy(_ path: String, of file: String) -> Bool {
        guard path != file else { return false }
        let made = split(path), original = split(file)
        guard made.end == original.end, made.stem.hasPrefix(original.stem) else { return false }
        return made.stem.dropFirst(original.stem.count).wholeMatch(of: /(\s?(のコピー|copy))?(\s?\d{1,4})?/) != nil
    }

    /// アプリが裏で使う場所か。同じ名前の物ができても、貼り付けた先ではない。
    static func isBackstage(_ path: String) -> Bool {
        if path.hasPrefix("/private/") || path.hasPrefix("/System/") { return true }
        let parts = path.split(separator: "/")
        if parts.dropLast().contains(where: { $0.hasPrefix(".") }) { return true }
        return parts.contains("Library") && !path.contains("/Library/Mobile Documents/") // iCloud Drive は、この中にある
    }

    private static func split(_ path: String) -> (stem: String, end: String) {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        let end = (name as NSString).pathExtension
        return ((name as NSString).deletingPathExtension, end)
    }

    private final class Watch: Sendable {
        private let files: [String]
        private let places = Mutex<[String: String]>([:])
        var found: [String: String] { places.withLock { $0 } }

        init(files: [String]) { self.files = files }

        func start(since: EventID, root: String) -> FSEventStreamRef? {
            var context = FSEventStreamContext(
                version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                retain: { info in info.map { UnsafeRawPointer(Unmanaged<Watch>.fromOpaque($0).retain().toOpaque()) } },
                release: { info in info.map { Unmanaged<Watch>.fromOpaque($0).release() } },
                copyDescription: nil)
            let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
            guard let stream = FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
                guard let info, let paths = Unmanaged<NSArray>.fromOpaque(paths).takeUnretainedValue() as? [String] else { return }
                Unmanaged<Watch>.fromOpaque(info).takeUnretainedValue().take((0..<count).map { (paths[$0], Int(flags[$0])) })
            }, &context, [root] as CFArray, since, 0.1, FSEventStreamCreateFlags(flags)) else { return nil }
            FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "file-arrival"))
            guard FSEventStreamStart(stream) else {
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                return nil
            }
            return stream
        }

        private func take(_ changes: [(path: String, flags: Int)]) {
            let made = kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemCloned
            for change in changes where change.flags & made != 0 && change.flags & kFSEventStreamEventFlagItemRemoved == 0 {
                guard !files.contains(where: { change.path == $0 || change.path.hasPrefix($0 + "/") }), !FileArrival.isBackstage(change.path) else { continue }
                for file in files where FileArrival.isCopy(change.path, of: file) {
                    // フォルダの中に同じ名前の物があっても、外側の方を選ぶ
                    places.withLock { if $0[file].map({ $0.count > change.path.count }) ?? true { $0[file] = change.path } }
                }
            }
        }
    }
}
