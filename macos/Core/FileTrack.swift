import Foundation

/// 運ばれたファイルが、動かされた後にどこへ行ったかを追う。
/// ファイルごとの番号（ディスクの中で変わらない）を覚えておき、その番号の今の場所を聞く。中身は開かない。
/// 別のディスクへ写した時や、元を残して複製した時は、新しい方の番号が分からないので追えない。
struct FileTrack: Sendable {
    private struct Mark: Sendable { var disk: fsid_t, number: UInt64, path: String }
    private let marks: [Mark]

    /// 動かされる前に作る。もう元の場所に無いファイルは追わない。
    init(paths: [String]) {
        marks = paths.compactMap { path in
            var file = stat(), disk = statfs()
            guard lstat(path, &file) == 0, statfs(path, &disk) == 0,
                  let now = Self.path(disk.f_fsid, UInt64(file.st_ino)) else { return nil }
            return Mark(disk: disk.f_fsid, number: UInt64(file.st_ino), path: now)
        }
    }

    /// 場所が変わったファイルの、新しい場所。全部が動き終わるか、時間が来るまで待つ。
    func moved(within limit: Duration) async -> [String] {
        guard !marks.isEmpty else { return [] }
        let end = ContinuousClock.now + limit
        while true {
            let moved = marks.compactMap { mark in Self.path(mark.disk, mark.number).flatMap { $0 == mark.path ? nil : $0 } }
            if moved.count == marks.count || ContinuousClock.now >= end || Task.isCancelled { return moved }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private static func path(_ disk: fsid_t, _ number: UInt64) -> String? {
        var disk = disk
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard fsgetpath(&buffer, buffer.count, &disk, number) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}
