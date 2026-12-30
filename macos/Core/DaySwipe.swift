/// 2本指の左右スワイプを、日付の切り替えとして読む。1回のスワイプで進むのは1日だけ。
struct DaySwipe {
    /// 切り替わるまでの距離（ポイント）
    static let distance = 50.0

    private var x = 0.0, y = 0.0, isDone = false
    /// 動き始めの向きで決める。縦に送っている途中で少し横にずれても、日付は変えない
    private(set) var isSideways: Bool?

    /// 指を置き直した時
    mutating func begin() { self = DaySwipe() }

    /// 進むタブの数。1 は右隣（前の日）、-1 は左隣（新しい日）
    mutating func move(x dx: Double, y dy: Double) -> Int? {
        x += dx
        y += dy
        if isSideways == nil, abs(x) + abs(y) >= 6 { isSideways = abs(x) > abs(y) }
        guard isSideways == true, !isDone, abs(x) >= Self.distance else { return nil }
        isDone = true
        return x < 0 ? 1 : -1
    }
}
