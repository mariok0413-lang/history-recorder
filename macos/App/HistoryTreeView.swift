import ImageIO
import SwiftUI

struct HistoryTreeView: View {
    let model: HistoryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.rows) { row in
                    TreeRowView(row: row, imageURL: model.imageURL) { model.toggle(row) }
                        .transition(transition(for: row))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func transition(for row: TreeRow) -> AnyTransition {
        if reduceMotion { return .opacity }
        // 詳細は背が高いので、下の行が動くのに合わせて上から広げ、重なって見えないようにする
        switch row.content {
        case .detail, .member: return AnyTransition(Unroll())
        default: break
        }
        return .asymmetric(
            insertion: .offset(y: -10).combined(with: .opacity),
            removal: .offset(y: -6).combined(with: .opacity).animation(.smooth(duration: 0.2)))
    }
}

private struct Unroll: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .mask(alignment: .top) {
                Rectangle().scaleEffect(y: phase.isIdentity ? 1 : 0, anchor: .top)
            }
            .opacity(phase.isIdentity ? 1 : 0.3)
    }
}

/// ツリーの寸法。ガイド線と中身の位置を合わせるため、1か所で決める。
private enum Metrics {
    static let indent: CGFloat = 24
    static let chevron: CGFloat = 20
    static let line: CGFloat = 28
    static func x(_ depth: Int) -> CGFloat { CGFloat(depth) * indent + chevron / 2 }
}

/// 行を途中で切らずに見せるのに必要な幅を測る。一度測った行は覚えておく。
@MainActor
struct RowWidths {
    private var known: [String: CGFloat] = [:]
    private var day = ""

    private static let body = NSFont.preferredFont(forTextStyle: .body)
    private static let bold = NSFont.systemFont(ofSize: body.pointSize, weight: .semibold)
    private static let heading = NSFont.boldSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .title3).pointSize)
    /// 開いた画像を見やすく出せる幅（Windows 版と同じ）
    private static let detail: CGFloat = 480
    /// ウィンドウの題名はこの長さまで。長い題名1つのために、パネルが広がりすぎないようにする
    static let title: CGFloat = 320

    mutating func widest(_ rows: [TreeRow], day: String) -> CGFloat {
        if day != self.day { (self.day, known) = (day, [:]) }
        var most: CGFloat = 0
        for row in rows {
            let key = Self.key(row)
            let width = known[key] ?? Self.measure(row)
            known[key] = width
            most = max(most, width)
        }
        return most
    }

    /// 同じ記録でも、まとまると見せ方が変わるので、別に覚える
    private static func key(_ row: TreeRow) -> String {
        switch row.content {
        case .minute(let text): text
        case .run(_, _, let count): "\(row.id)/\(count)"
        case .member: "\(row.id)/m/\(row.window)"
        case .event: "\(row.id)/\(row.window)"
        case .app(_, let title, let count): "\(row.id)/\(title)/\(count)"
        case .switched: "\(row.id)/s"
        default: row.id
        }
    }

    private static func measure(_ row: TreeRow) -> CGFloat {
        // 左右の余白・字下げ・矢印。最後の6は、測り方のわずかな違いで切れないためのゆとり
        let base = 28 + CGFloat(row.depth) * Metrics.indent + Metrics.chevron + 6 + 6
        switch row.content {
        case .minute(let text): return base + size(text, heading)
        case .app(let name, let title, let count):
            return base + size(name, bold) + (title.isEmpty ? 0 : 8 + min(size(title, body), Self.title)) + (count > 1 ? 8 + size("\(count)件", body) : 0)
        case .active: return base + 28 + size(EventKind.appSwitch.label, bold)
        case .switched(_, let name, let title):
            return base + size("00:00:00", body) + 8 + size(name, body) + (title.isEmpty ? 0 : 8 + min(size(title, body), Self.title))
        case .event(let event): // 時刻、絵、種類、要約
            return base + size("00:00:00", body) + 8 + 28 + size(event.kind.label, body) + 8 + size(event.rowText, body)
                + (row.window.isEmpty ? 0 : 8 + min(size(row.window, body), Self.title))
        case .run(let kind, _, let count):
            return base + size("00:00:00", body) + 8 + 28 + size(kind.label, body) + 8 + size("\(count)件", body)
        case .member(let event):
            let text = event.listed
            let widest = [text.title, window(event, row.window), event.place.map { $0.label + $0.text } ?? "", text.note].flatMap { $0.split(separator: "\n").prefix(8) }.map { size(String($0), body) }.max() ?? 0
            return base + size("00:00:00", body) + 8 + (event.imageFile == nil ? 0 : MemberView.small.width + 8) + min(widest, title)
        case .step(let text): return base + size(text, bold)
        case .item(let name, let place): return base + size(name, body) + 8 + min(size(place, body), Self.title)
        case .detail(let event):
            guard event.imageFile == nil else { return base + detail }
            return base + min(max(event.isFilePath ? 0 : size(event.detail, body), size(event.place.map { $0.label + $0.text } ?? "", body)), detail)
        }
    }

    /// 1行で書いた時の長さ
    static func length(_ text: String) -> CGFloat { size(text, body) + 1 }

    private static func window(_ event: HistoryEvent, _ title: String) -> String { MemberView.window(event, title).map { "ウインドウ：\($0)" } ?? "" }

    private static func size(_ text: String, _ font: NSFont) -> CGFloat {
        // 上限の幅を超える長さは測っても変わらないので、頭の方だけ見る
        (String(text.prefix(300)) as NSString).size(withAttributes: [.font: font]).width
    }
}

private struct TreeRowView: View {
    let row: TreeRow
    let imageURL: (String) -> URL?
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Group {
            if case .detail(let event) = row.content {
                DetailView(event: event, imageURL: event.imageFile.flatMap(imageURL))
                    .padding(.leading, Metrics.x(row.depth) + 8)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if case .member(let event) = row.content {
                MemberView(event: event, window: row.window, imageURL: event.imageFile.flatMap(imageURL))
                    .padding(.leading, CGFloat(row.depth) * Metrics.indent + Metrics.chevron + 6)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if row.isExpandable {
                Button(action: toggle) { line }
                    .buttonStyle(.plain)
                    .accessibilityValue(row.isExpanded ? "開いています" : "閉じています")
            } else {
                line
            }
        }
        .background(alignment: .topLeading) {
            GuideLines(row: row)
                .stroke(.tertiary, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                .accessibilityHidden(true)
        }
    }

    private var line: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                .opacity(row.isExpandable ? 1 : 0)
                .frame(width: Metrics.chevron)
            label.lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .frame(height: row.depth == 0 ? Metrics.line + 6 : Metrics.line)
        .background {
            RoundedRectangle(cornerRadius: 7)
                .fill(.primary.opacity(hovering && row.isExpandable ? 0.06 : 0))
        }
        .padding(.leading, CGFloat(row.depth) * Metrics.indent)
        .contentShape(.rect)
        .onHover { inside in withAnimation(.smooth(duration: 0.18)) { hovering = inside } }
    }

    @ViewBuilder private var label: some View {
        switch row.content {
        case .minute(let text):
            Text(text).font(.title3.bold()).monospacedDigit()
        case .app(let name, let title, let count):
            HStack(spacing: 8) {
                Text(name).fontWeight(.semibold).layoutPriority(1)
                if !title.isEmpty {
                    Text(title).foregroundStyle(.secondary)
                        .frame(maxWidth: min(RowWidths.title, RowWidths.length(title)), alignment: .leading)
                        .help(title) // 省いた時も、マウスを置けば全部読める
                }
                if count > 1 { Text("\(count)件").monospacedDigit().layoutPriority(1) }
            }
        case .active:
            Label(EventKind.appSwitch.label, systemImage: EventKind.appSwitch.symbol)
                .fontWeight(.semibold)
                .foregroundStyle(EventKind.appSwitch.color)
        case .switched(let time, let name, let title):
            HStack(spacing: 8) {
                Text(Timestamp.format(time, "HH:mm:ss")).monospacedDigit().foregroundStyle(.secondary)
                Text(name).layoutPriority(1)
                if !title.isEmpty {
                    Text(title).foregroundStyle(.secondary)
                        .frame(maxWidth: RowWidths.title, alignment: .leading)
                        .help(title)
                }
            }
        case .event(let event):
            HStack(spacing: 8) {
                Text(Timestamp.format(event.time, "HH:mm:ss")).monospacedDigit().foregroundStyle(.secondary)
                Label(event.kind.label, systemImage: event.kind.symbol)
                    .foregroundStyle(event.kind.color)
                    .fixedSize()
                Text(event.rowText)
                if !row.window.isEmpty {
                    Text(row.window).foregroundStyle(.secondary)
                        .frame(maxWidth: min(RowWidths.title, RowWidths.length(row.window)), alignment: .leading)
                        .help(row.window)
                }
            }
        case .run(let kind, let time, let count):
            HStack(spacing: 8) {
                Text(Timestamp.format(time, "HH:mm:ss")).monospacedDigit().foregroundStyle(.secondary)
                Label(kind.label, systemImage: kind.symbol)
                    .foregroundStyle(kind.color)
                    .fixedSize()
                Text("\(count)件").monospacedDigit()
            }
        case .step(let text):
            Text(text).fontWeight(.semibold).foregroundStyle(EventKind.drag.color)
        case .item(let name, let place):
            HStack(spacing: 8) {
                Text(name).layoutPriority(1)
                Text(place).foregroundStyle(.secondary)
                    .frame(maxWidth: RowWidths.title, alignment: .leading)
                    .help(place)
            }
        case .detail, .member:
            EmptyView()
        }
    }
}

/// 階層をつなぐ線。親の矢印の真下から降りて、角を丸めて子へ曲がる。
private struct GuideLines: Shape {
    let row: TreeRow

    func path(in rect: CGRect) -> Path {
        var path = Path()
        // 背の高い行では、線を1行目の高さに合わせる
        let middle: CGFloat = switch row.content {
        case .detail: 16
        case .member: 14
        default: rect.height / 2
        }

        for (i, passes) in row.passThrough.enumerated() where passes {
            let x = Metrics.x(i)
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: rect.height))
        }
        if row.depth > 0 {
            let x = Metrics.x(row.depth - 1)
            let radius: CGFloat = 7
            let end = Metrics.x(row.depth) - (row.isExpandable ? 7 : 2)
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: middle - radius))
            path.addQuadCurve(to: CGPoint(x: x + radius, y: middle), control: CGPoint(x: x, y: middle))
            path.addLine(to: CGPoint(x: end, y: middle))
            if !row.isLast {
                path.move(to: CGPoint(x: x, y: middle - radius))
                path.addLine(to: CGPoint(x: x, y: rect.height))
            }
        }
        if row.isExpanded {
            let x = Metrics.x(row.depth)
            path.move(to: CGPoint(x: x, y: middle + 8))
            path.addLine(to: CGPoint(x: x, y: rect.height))
        }
        return path
    }
}

/// まとめた枝の中の1件。小さな画像と文を最初から並べ、画像は押すと大きくなる。
private struct MemberView: View {
    nonisolated static let small = CGSize(width: 72, height: 46)

    let event: HistoryEvent
    let window: String
    let imageURL: URL?
    @State private var showsLarge = false
    @State private var showsAll = false

    /// 「アプリ：」の行に題名が出る時は、同じ事を2回書かない
    static func window(_ event: HistoryEvent, _ title: String) -> String? {
        title.isEmpty || event.place?.label == "アプリ：" ? nil : title
    }

    var body: some View {
        let text = event.listed
        HStack(alignment: .top, spacing: 8) {
            Text(Timestamp.format(event.time, "HH:mm:ss")).monospacedDigit().foregroundStyle(.secondary)
            PictureLayout(progress: showsLarge ? 1 : 0, hasPicture: imageURL != nil) {
                if let imageURL {
                    Button { withAnimation(HistoryModel.spring) { showsLarge.toggle() } } label: {
                        ClickImage(url: imageURL, isSmall: !showsLarge)
                    }
                    .buttonStyle(.plain)
                    .help(showsLarge ? "画像を縮小" : "画像を拡大")
                    .accessibilityLabel(showsLarge ? "画像を縮小" : "画像を拡大")
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(text.title).lineLimit(showsAll ? nil : 8)
                    if !text.note.isEmpty { Text(text.note).foregroundStyle(.secondary).lineLimit(showsAll ? nil : 8) }
                    if isLong(text.title) || isLong(text.note) || isLong(event.isFilePath ? event.detail : "") {
                        Button(showsAll ? "一部を表示" : "すべて表示") { withAnimation(HistoryModel.spring) { showsAll.toggle() } }
                            .buttonStyle(.link)
                    }
                    if let window = Self.window(event, window) { PlaceLine(label: "ウインドウ：", text: window, limit: 2) }
                    if let place = event.place { PlaceLine(label: place.label, text: place.text, limit: showsAll ? nil : 8) }
                }
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .modifier(Blink(progress: showsLarge ? 1 : 0))
            }
        }
    }

    private func isLong(_ text: String) -> Bool { text.count > 300 || text.count(where: \.isNewline) >= 8 }
}

/// 小さな画像と文を横に並べ、画像を大きくした時は文を下へ移す。
/// 途中の大きさも毎回ここで決めるので、枠・中の絵・下の行・つなぐ線がずれない。
private struct PictureLayout: Layout {
    /// 0 は小さい時、1 は大きい時
    var progress: CGFloat
    let hasPicture: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = Self.width(proposal)
        return CGSize(width: width, height: frames(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(bounds.width, subviews).items) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private static func width(_ proposal: ProposedViewSize) -> CGFloat {
        proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? ClickImage.large.width
    }

    private func frames(_ width: CGFloat, _ views: Subviews) -> (items: [CGRect], height: CGFloat) {
        guard let text = views.last else { return ([], 0) }
        guard hasPicture, views.count == 2 else {
            let height = text.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            return ([CGRect(x: 0, y: 0, width: width, height: height)], height)
        }
        let small = MemberView.small, gap: CGFloat = 8
        let wide = min(width, ClickImage.large.width)
        let large = CGSize(width: wide, height: wide * ClickImage.large.height / ClickImage.large.width)
        let picture = CGSize(width: mix(small.width, large.width), height: mix(small.height, large.height))
        let beside = text.sizeThatFits(ProposedViewSize(width: max(0, width - small.width - gap), height: nil)).height
        let below = text.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        // 文は、消えている間に横から下へ移る
        let words = progress < 0.5
            ? CGRect(x: small.width + gap, y: 0, width: max(0, width - small.width - gap), height: beside)
            : CGRect(x: 0, y: picture.height + gap, width: width, height: below)
        // 文の分の高さは画像より先に空けて、下の行と重ならないようにする
        let early = 1 - pow(1 - progress, 3), extra = max(0, beside - small.height)
        return ([CGRect(origin: .zero, size: picture), words], picture.height + extra + (gap + below - extra) * early)
    }

    private func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
}

/// 動きの真ん中で消えて、また出る。広がる画像と文が重ならないようにするため。
private struct Blink: ViewModifier, @MainActor Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(progress < 0.5 ? 1 - progress / 0.12 : (progress - 0.5) / 0.4)
    }
}

/// クリックの画像。読み込む前から場所を取っておき、開く動きの途中で高さが変わらないようにする。
private struct ClickImage: View {
    nonisolated static let large = CGSize(width: 560, height: 360)

    let url: URL
    var isSmall = false
    @State private var image: CGImage?
    @State private var isMissing = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius).fill(.quaternary.opacity(0.5))
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .transition(.opacity)
            } else if isMissing {
                if isSmall {
                    Image(systemName: "photo").foregroundStyle(.secondary).help("画像が見つかりません")
                } else {
                    Label("画像が見つかりません", systemImage: "photo").foregroundStyle(.secondary)
                }
            }
        }
        .aspectRatio(Self.large.width / Self.large.height, contentMode: .fit)
        .frame(maxWidth: Self.large.width)
        .clipShape(.rect(cornerRadius: radius))
        .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(.separator) }
        .task(id: isSmall ? "\(url.path)/s" : url.path) {
            if isSmall, image != nil { return } // 縮める時は、大きい画像をそのまま使う
            let loaded = await Self.load(url, size: isSmall ? 200 : 1120)
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.3)) {
                image = loaded
                isMissing = loaded == nil
            }
        }
    }

    private var radius: CGFloat { isSmall ? 6 : 10 }

    @concurrent private static func load(_ url: URL, size: Int) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
        ] as CFDictionary)
    }
}

private struct DetailView: View {
    let event: HistoryEvent
    let imageURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let imageURL { ClickImage(url: imageURL) }
            if !event.detail.isEmpty, !event.isFilePath {
                Text(event.detail)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: 640, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let place = event.place { PlaceLine(label: place.label, text: place.text).frame(maxWidth: 640, alignment: .leading) }
        }
    }
}

/// 「場所：/Users/…/見積書.pdf」や「アプリ：Safari　ニュース」の行
private struct PlaceLine: View {
    let label: String
    let text: String
    var limit: Int?

    var body: some View {
        Text("\(Text(label).foregroundStyle(.secondary))\(text)")
            .lineLimit(limit)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension EventKind {
    var symbol: String {
        switch self {
        case .appSwitch: "macwindow"
        case .copy: "doc.on.doc"
        case .paste: "doc.on.clipboard"
        case .click: "cursorarrow.click"
        case .fileCreated: "doc.badge.plus"
        case .fileSaved: "square.and.arrow.down"
        case .cut: "scissors"
        case .drag: "hand.draw"
        default: "questionmark.circle"
        }
    }

    var color: Color {
        switch self {
        case .appSwitch: .indigo
        case .copy: .blue
        case .paste: .teal
        case .click: .orange
        case .cut: .pink
        case .drag: .purple
        default: .secondary
        }
    }
}
