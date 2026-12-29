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
        if case .detail = row.content { return AnyTransition(Unroll()) }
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
        case .member: "\(row.id)/m"
        case .switched: "\(row.id)/s"
        default: row.id
        }
    }

    private static func measure(_ row: TreeRow) -> CGFloat {
        // 左右の余白・字下げ・矢印。最後の6は、測り方のわずかな違いで切れないためのゆとり
        let base = 28 + CGFloat(row.depth) * Metrics.indent + Metrics.chevron + 6 + 6
        switch row.content {
        case .minute(let text): return base + size(text, heading)
        case .app(let name, let title): return base + size(name, bold) + (title.isEmpty ? 0 : 8 + min(size(title, body), Self.title))
        case .active: return base + 28 + size(EventKind.appSwitch.label, bold)
        case .switched(_, let name, let title):
            return base + size("00:00:00", body) + 8 + size(name, body) + (title.isEmpty ? 0 : 8 + min(size(title, body), Self.title))
        case .event(let event): // 時刻、絵、種類、要約
            return base + size("00:00:00", body) + 8 + 28 + size(event.kind.label, body) + 8 + size(event.rowText, body)
        case .run(let kind, _, let count):
            return base + size("00:00:00", body) + 8 + 28 + size(kind.label, body) + 8 + size("\(count)件", body)
        case .member(let event): return base + size("00:00:00", body) + 8 + size(event.memberText, body)
        case .step(let text): return base + size(text, bold)
        case .item(let name, let place): return base + size(name, body) + 8 + min(size(place, body), Self.title)
        case .detail(let event): return base + (event.imageFile == nil ? min(size(event.detail, body), detail) : detail)
        }
    }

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
        case .app(let name, let title):
            HStack(spacing: 8) {
                Text(name).fontWeight(.semibold).layoutPriority(1)
                if !title.isEmpty {
                    Text(title).foregroundStyle(.secondary)
                        .frame(maxWidth: RowWidths.title, alignment: .leading)
                        .help(title) // 省いた時も、マウスを置けば全部読める
                }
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
            }
        case .run(let kind, let time, let count):
            HStack(spacing: 8) {
                Text(Timestamp.format(time, "HH:mm:ss")).monospacedDigit().foregroundStyle(.secondary)
                Label(kind.label, systemImage: kind.symbol)
                    .foregroundStyle(kind.color)
                    .fixedSize()
                Text("\(count)件").monospacedDigit()
            }
        case .member(let event):
            HStack(spacing: 8) {
                Text(Timestamp.format(event.time, "HH:mm:ss")).monospacedDigit().foregroundStyle(.secondary)
                Text(event.memberText)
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
        case .detail:
            EmptyView()
        }
    }
}

/// 階層をつなぐ線。親の矢印の真下から降りて、角を丸めて子へ曲がる。
private struct GuideLines: Shape {
    let row: TreeRow

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let isDetail = if case .detail = row.content { true } else { false }
        let middle = isDetail ? 16 : rect.height / 2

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

private struct DetailView: View {
    let event: HistoryEvent
    let imageURL: URL?
    @State private var image: CGImage?
    @State private var isMissing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if imageURL != nil {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5))
                    if let image {
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                            .transition(.opacity)
                    } else if isMissing {
                        Label("画像が見つかりません", systemImage: "photo").foregroundStyle(.secondary)
                    }
                }
                // 読み込む前から場所を取っておき、開く動きの途中で高さが変わらないようにする
                .aspectRatio(560 / 360, contentMode: .fit)
                .frame(maxWidth: 560)
                .clipShape(.rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
            }
            if !event.detail.isEmpty {
                Text(event.detail)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: 640, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: imageURL) {
            guard let imageURL else { return }
            let loaded = await Self.load(imageURL)
            withAnimation(.smooth(duration: 0.3)) {
                image = loaded
                isMissing = loaded == nil
            }
        }
    }

    @concurrent private static func load(_ url: URL) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 1120,
        ] as CFDictionary)
    }
}

private extension HistoryEvent {
    /// 種類の名前はすぐ左に出ているので、要約の頭で同じ言葉を繰り返さない（保存データはそのまま）。
    var rowText: String {
        let text = summary.firstLine
        if text == kind.label { return "" }
        let prefix = kind.label + "："
        return text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text
    }

    /// まとめた枝の中では種類の名前を省く。中身の分からない操作だけは、空の行にならないように名前を出す。
    var memberText: String { rowText.isEmpty ? kind.label : rowText }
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
