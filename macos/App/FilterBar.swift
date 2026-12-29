import SwiftUI

/// ツリーに出す物を、アプリと操作で絞り込む行。
struct FilterBar: View {
    @Bindable var model: HistoryModel
    @State private var open: Group?

    private enum Group { case apps, kinds }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                button(.apps, "アプリ", chosen: model.filter.apps.sorted())
                button(.kinds, "操作", chosen: TreeFilter.kinds.filter(model.filter.kinds.contains).map(\.label))
                if model.filter.isActive {
                    Button("解除") {
                        withAnimation(HistoryModel.spring) { open = nil }
                        model.filter = TreeFilter()
                    }
                    .buttonStyle(.borderless)
                    .transition(.opacity)
                }
                Spacer(minLength: 0)
            }
            if let open {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 6) {
                        switch open {
                        case .apps:
                            ForEach(model.appNames, id: \.self) { name in
                                Toggle(name, isOn: contains(name, in: \.apps)).lineLimit(1).help(name)
                            }
                        case .kinds:
                            ForEach(TreeFilter.kinds, id: \.self) { kind in
                                Toggle(kind.label, isOn: contains(kind, in: \.kinds))
                            }
                        }
                    }
                    .toggleStyle(.checkbox)
                    .padding(10)
                }
                .frame(maxHeight: 170)
                .fixedSize(horizontal: false, vertical: true)
                .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
                .transition(.offset(y: -8).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .animation(HistoryModel.spring, value: model.filter.isActive)
    }

    private func button(_ group: Group, _ title: String, chosen: [String]) -> some View {
        Button {
            withAnimation(HistoryModel.spring) { open = open == group ? nil : group }
        } label: {
            HStack(spacing: 4) {
                Text("\(title)：\(chosen.isEmpty ? "すべて" : chosen.joined(separator: "・"))").lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(open == group ? 180 : 0))
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(chosen.isEmpty ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
            .background(chosen.isEmpty ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.tint.opacity(0.18)), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityValue(open == group ? "開いています" : "閉じています")
    }

    private func contains<T: Hashable>(_ item: T, in set: WritableKeyPath<TreeFilter, Set<T>>) -> Binding<Bool> {
        Binding {
            model.filter[keyPath: set].contains(item)
        } set: { on in
            if on { model.filter[keyPath: set].insert(item) } else { model.filter[keyPath: set].remove(item) }
        }
    }
}
