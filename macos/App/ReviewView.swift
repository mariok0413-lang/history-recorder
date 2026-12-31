import Observation
import SwiftUI

/// レビューの下書きと、使い始めて2週間後に一度だけ出す案内。
@MainActor @Observable
final class ReviewDesk {
    enum Phase: Equatable { case idle, sending, unrated, failed, sent, dismissed }

    /// レビューを受け取る場所（Google の表に1行足すだけの受け取り口）。Windows 版と同じ
    static let endpoint: URL? = {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["HISTORY_RECORDER_REVIEW_URL"] { return URL(string: test) }
        #endif
        return URL(string: "https://script.google.com/macros/s/AKfycbxxl5CUVODM65e2LZ6TKWd0Hg0KOlqve-z6Emlxt-QGobzWw3TdB3dC2tHnJgns4XeH/exec")
    }()

    var draft = Review() { didSet { if phase == .unrated, draft.canSend { phase = .idle } } }
    private(set) var phase = Phase.idle
    private(set) var showsNotice = false
    var isAvailable: Bool { Self.endpoint != nil || isPreview }

    private var isPreview = false
    @ObservationIgnored private var firstDay: Date?
    @ObservationIgnored private let session = URLSession(configuration: .ephemeral)
    private static let firstKey = "firstUseDate", doneKey = "didAnswerReviewNotice"

    /// 起動した時と、日付が変わった時に見る。使い始めた日は、最初に一度だけ決めて覚える
    func refresh(store: Store) {
        let defaults = UserDefaults.standard
        let first = Review.firstDay(saved: firstDay ?? defaults.object(forKey: Self.firstKey) as? Date, oldestLog: store.oldestDay(), now: .now)
        if firstDay == nil { defaults.set(first, forKey: Self.firstKey) }
        firstDay = first
        guard isAvailable, !defaults.bool(forKey: Self.doneKey), Review.isNoticeDue(from: first, to: .now) else { return }
        withAnimation(HistoryModel.spring) { showsNotice = true }
    }

    private var months: Int { firstDay.map { Review.months(from: $0, to: .now) } ?? 0 }

    func dismissNotice() {
        withAnimation(HistoryModel.spring) {
            finishNotice()
            phase = .dismissed
        }
    }

    private func finishNotice() {
        guard showsNotice else { return }
        showsNotice = false
        if !isPreview { UserDefaults.standard.set(true, forKey: Self.doneKey) }
    }

    /// お礼や「今回限り」の文は、画面を変えるか閉じるまで出す
    func clearMessage() { if phase != .sending { phase = .idle } }

    /// 送れたら true
    func send() async -> Bool {
        guard phase != .sending, !draft.isTooLong else { return false }
        guard draft.canSend else { phase = .unrated; return false }
        phase = .sending
        draft.months = months
        let sent = draft
        let ok = await Self.post(sent, with: session)
        withAnimation(HistoryModel.spring) {
            phase = ok ? .sent : .failed
            if ok {
                draft = Review()
                finishNotice()
            }
        }
        return ok
    }

    private static func post(_ review: Review, with session: URLSession) async -> Bool {
        guard let endpoint, let body = try? JSONEncoder().encode(review) else { return false }
        var request = URLRequest(url: endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let (data, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200 && Review.accepted(data)
    }

    #if DEBUG
    /// 見た目を確かめるための、作り物の状態。送信はしない
    func preview(_ review: Review = Review(), _ phase: Phase = .idle, notice: Bool = false) {
        (isPreview, draft, self.phase, showsNotice) = (true, review, phase, notice)
    }
    #endif
}

/// 使い始めて2週間の案内と、その答え
struct ReviewNotice: View {
    let desk: ReviewDesk
    let open: () -> Void

    var body: some View {
        Group {
            if desk.showsNotice {
                VStack(alignment: .leading, spacing: 6) {
                    Label("インストールから半月が経過しました", systemImage: "star.bubble.fill").fontWeight(.semibold)
                    HStack(spacing: 8) {
                        Text("半月使った感想をお聞かせください。")
                        Spacer(minLength: 0)
                        Button("閉じる") { desk.dismissNotice() }
                        Button("レビュー", action: open).prominent()
                    }
                }
                .padding(10)
                .surface(.tint.opacity(0.12), radius: 10, edge: Contrast.yellow)
            } else if let message {
                Text(message).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .surface(.tint.opacity(0.12), radius: 10)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14).padding(.vertical, desk.showsNotice || message != nil ? 6 : 0)
        .transition(.opacity)
    }

    private var message: String? {
        switch desk.phase {
        case .sent: "ご協力ありがとうございました。レビューを送信しました。"
        case .dismissed: "本案内は今回限りとなりますが、上部の「レビュー」からいつでも送信可能です。"
        default: nil
        }
    }
}

/// パネルの中で開くレビュー。文言と並びは Windows 版と同じ。
struct ReviewView: View {
    @Bindable var desk: ReviewDesk
    let close: () -> Void
    @FocusState private var isWriting: Bool
    /// 日本語などの変換中で、まだ確定していない文字がある
    @State private var isComposing = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("戻る", systemImage: "chevron.left", action: close)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).bandIcon().help("戻る")
                Text("レビュー").font(.headline).title()
                Spacer()
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .band()
            Divider().opacity(0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    field("評価", note: "必須") { stars }
                    field("コメントの種類（任意）") { kinds }
                    field("コメント（任意）") { message }
                    HStack(spacing: 8) {
                        Button("送信") { Task { if await desk.send() { close() } } }.prominent().disabled(desk.draft.isTooLong)
                        Button("戻る", action: close)
                        if desk.phase == .sending { ProgressView().controlSize(.small) }
                    }
                    .disabled(desk.phase == .sending)
                    if let warning {
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(Contrast.warning)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var warning: String? {
        switch desk.phase {
        case _ where desk.draft.isTooLong: "コメントは\(Review.maxLength)文字以内で入力してください。"
        case .unrated: "評価を選択してください。"
        case .failed: "送信できませんでした。あとでやり直してください"
        default: nil
        }
    }

    private func field(_ title: String, note: String? = nil, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title).fontWeight(.semibold).title()
                if let note { Text(note).font(.caption).foregroundStyle(Contrast.warning) }
            }
            content()
        }
    }

    private var stars: some View {
        HStack(spacing: 6) {
            ForEach(1...5, id: \.self) { n in
                Button { withAnimation(.smooth(duration: 0.18)) { desk.draft.stars = n } } label: {
                    Image(systemName: n <= desk.draft.stars ? "star.fill" : "star")
                        .font(.system(size: 26))
                        .foregroundStyle(n <= desk.draft.stars ? AnyShapeStyle(Contrast.star) : AnyShapeStyle(.secondary))
                        .frame(width: 40, height: 38)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("星\(n)つ")
                .accessibilityAddTraits(n == desk.draft.stars ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("評価")
    }

    private var kinds: some View {
        HStack(spacing: 8) {
            ForEach(Review.Kind.allCases, id: \.self) { kind in
                let isOn = desk.draft.kind == kind
                Button { desk.draft.kind = isOn ? nil : kind } label: {
                    Text(kind.rawValue)
                        .padding(.horizontal, 14).padding(.vertical, 5)
                        .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .surface(isOn ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.quaternary.opacity(0.6)), radius: 13, edge: isOn ? Contrast.yellow : Contrast.thin)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private var message: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $desk.draft.message)
                .font(.body).scrollContentBackground(.hidden).focused($isWriting)
                .padding(.horizontal, 5).padding(.vertical, 8)
                .frame(height: 120)
                .overlay(alignment: .topLeading) {
                    if desk.draft.message.isEmpty, !isComposing {
                        Text("今後追加してほしい機能や、改善してほしい点、感想など")
                            .foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 8).allowsHitTesting(false)
                    }
                }
                .surface(.quaternary.opacity(0.5), radius: 8, edge: isWriting ? Contrast.yellow : Contrast.thin)
                .accessibilityLabel("コメント（任意）")
                // 変換中の文字は確定するまで message に入らないので、入力欄の中身を直接見る
                .onReceive(NotificationCenter.default.publisher(for: NSTextStorage.didProcessEditingNotification)) { note in
                    guard isWriting, let text = note.object as? NSTextStorage,
                          (NSApp.keyWindow?.firstResponder as? NSTextView)?.textStorage === text else { return }
                    isComposing = desk.draft.message.isEmpty && text.length > 0
                }
                .onChange(of: desk.draft.message) { isComposing = false }
                .onChange(of: isWriting) { isComposing = false }
            Text("\(desk.draft.message.utf16.count)／\(Review.maxLength)文字").monospacedDigit()
                .foregroundStyle(desk.draft.isTooLong ? AnyShapeStyle(Contrast.warning) : AnyShapeStyle(.secondary))
                .frame(maxWidth: .infinity, alignment: .trailing)
            Text("評価とコメント、アプリの名前、OSの種類、使用期間だけが送信されます。記録した履歴は送信されません。個人情報は書かないでください。コメントは、紹介ページに掲載することがあります。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}
