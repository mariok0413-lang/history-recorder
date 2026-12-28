import SwiftUI

struct ContentView: View {
    @Bindable var model: HistoryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack {
            if model.rows.isEmpty {
                if model.isLoaded { empty.transition(.opacity) }
            } else {
                HistoryTreeView(model: model)
                    .id(model.dayID)
                    .transition(dayTransition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let message = model.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.regularMaterial, in: .capsule)
                    .padding(12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .opacity(appeared ? 1 : 0)
        .scaleEffect(appeared || reduceMotion ? 1 : 0.985)
        .onAppear { withAnimation(.smooth(duration: 0.5)) { appeared = true } }
        .toolbar { toolbar }
        .sheet(isPresented: $model.showsGuide) {
            PermissionGuide(permissions: model.permissions) { model.finishGuide() }
        }
        .task { await model.start() }
    }

    private var dayTransition: AnyTransition {
        if reduceMotion { return .opacity }
        let distance: CGFloat = model.movingForward ? 36 : -36
        return .asymmetric(
            insertion: .offset(x: distance).combined(with: .opacity),
            removal: .opacity)
    }

    private var empty: some View {
        ContentUnavailableView(
            "この日の記録はありません", systemImage: "clock.arrow.circlepath",
            description: Text(model.isRecording && !model.canGoForward
                ? "ほかのアプリを使うと、ここに記録が並びます。" : ""))
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("前の日", systemImage: "chevron.left") { model.moveDay(by: -1) }
                .help("前の日")
            Text(model.dayText)
                .font(.headline).monospacedDigit()
                .contentTransition(.numericText())
                .padding(.horizontal, 6)
            Button("次の日", systemImage: "chevron.right") { model.moveDay(by: 1) }
                .disabled(!model.canGoForward)
                .help("次の日")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if !model.permissions.requiredGranted {
                Button("許可が足りません", systemImage: "exclamationmark.shield") { model.showsGuide = true }
                    .help("足りない許可を確認する")
            }
            Button("保存先を開く", systemImage: "folder") { model.openFolder() }
                .help("保存先を開く")
            Button { model.setRecording(!model.isRecording) } label: {
                Label(model.isRecording ? "記録を止める" : "記録を始める",
                      systemImage: model.isRecording ? "pause.fill" : "record.circle")
                    .labelStyle(.titleAndIcon)
                    .contentTransition(.symbolEffect(.replace))
            }
            .help(model.isRecording ? "記録を止める（⌘R）" : "記録を始める（⌘R）")
        }
    }
}
