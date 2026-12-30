import SwiftUI

/// 「ハイコントラスト」だけの色と形。黒い画面に白い枠線、見出しは黄色、選んだ所は水色にする。色は Windows 版（App.axaml）と同じ。
@MainActor @Observable
final class Contrast {
    static let shared = Contrast()
    static let yellow = Color(hex: 0xFFFF01)
    static let cyan = Color(hex: 0x1AEBFF)
    static let thin = Color(hex: 0x868686)
    static let recording = Color(hex: 0xFF5B5B)

    var isOn = UserDefaults.standard.string(forKey: EdgePanelController.themeKey) == AppTheme.contrast.rawValue

    static func radius(_ value: CGFloat) -> CGFloat { shared.isOn ? 4 : value }
    /// 吹き出しなど、上に重ねる物の面
    static var raised: Color { shared.isOn ? .black : Color(nsColor: .windowBackgroundColor) }

    /// 操作の色。同じ系統のまま、黒い画面で読みやすいように明るくする
    static func color(_ kind: EventKind) -> Color {
        switch kind {
        case .appSwitch: Color(hex: 0xAAA4FF)
        case .copy: Color(hex: 0x5CB8FF)
        case .paste: Color(hex: 0x2FE0D4)
        case .click: Color(hex: 0xFFAE42)
        case .cut: Color(hex: 0xFF7390)
        case .drag: Color(hex: 0xEA8BFF)
        default: .secondary
        }
    }
}

extension Color {
    fileprivate init(hex: Int) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

@MainActor
extension View {
    /// 一番上の段。ハイコントラストでは、下に白い線を引く
    func band() -> some View {
        overlay(alignment: .bottom) { if Contrast.shared.isOn { Rectangle().fill(.white).frame(height: 1) } }
    }

    func title() -> some View {
        foregroundStyle(Contrast.shared.isOn ? AnyShapeStyle(Contrast.yellow) : AnyShapeStyle(.primary))
    }

    /// 薄い色の面。ハイコントラストでは、黒い面と枠線にする
    func surface(_ fill: some ShapeStyle, radius: CGFloat, edge: Color = Contrast.thin) -> some View {
        let isOn = Contrast.shared.isOn, shape = RoundedRectangle(cornerRadius: Contrast.radius(radius), style: .continuous)
        return background(isOn ? AnyShapeStyle(.black) : AnyShapeStyle(fill), in: shape)
            .overlay { if isOn { shape.strokeBorder(edge).allowsHitTesting(false) } }
    }

    /// 選んだ日。ハイコントラストでは、水色の面に黒い文字にする
    @ViewBuilder func chosenDay(_ isSelected: Bool, hovering: Bool, radius: CGFloat) -> some View {
        if Contrast.shared.isOn, isSelected {
            environment(\.colorScheme, .light).tint(.black).background(Contrast.cyan, in: .rect(cornerRadius: 4))
        } else {
            background(isSelected ? AnyShapeStyle(.tint.opacity(0.2)) : AnyShapeStyle(.primary.opacity(hovering ? Contrast.shared.isOn ? 0.2 : 0.06 : 0)), in: .rect(cornerRadius: Contrast.radius(radius)))
        }
    }

    /// 一番目立たせるボタン
    @ViewBuilder func prominent() -> some View {
        if Contrast.shared.isOn { buttonStyle(ContrastButton(isFilled: true)) } else { buttonStyle(.borderedProminent) }
    }

    /// パネル全体を、選んだテーマの部品にする
    @ViewBuilder func themed() -> some View {
        if Contrast.shared.isOn {
            tint(Contrast.yellow).buttonStyle(ContrastButton()).menuStyle(.button).toggleStyle(ContrastSwitch())
                .labeledContentStyle(ContrastRow()).formStyle(ContrastForm())
        } else {
            formStyle(.grouped)
        }
    }
}

/// プルダウン。Mac の部品は枠の形を変えられないので、ハイコントラストの時だけ自前のボタンから出す
struct Choice<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    init(_ title: String, selection: Binding<Value>, options: [Value], label: @escaping (Value) -> String) {
        (self.title, _selection, self.options, self.label) = (title, selection, options, label)
    }

    var body: some View {
        if Contrast.shared.isOn {
            LabeledContent(title) {
                Menu { picker.pickerStyle(.inline).labelsHidden() } label: {
                    HStack(spacing: 6) {
                        Text(label(selection))
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                }
                .menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(title).accessibilityValue(label(selection))
            }
        } else {
            picker
        }
    }

    private var picker: some View {
        Picker(title, selection: $selection) {
            ForEach(options, id: \.self) { Text(label($0)).tag($0) }
        }
    }
}

/// ツリー／タイムライン／カードの切り替え
struct LookPicker: View {
    @Binding var look: HistoryLook
    @Namespace private var space

    var body: some View {
        if Contrast.shared.isOn {
            HStack(spacing: 0) {
                ForEach(HistoryLook.allCases, id: \.self) { item in
                    Button { look = item } label: {
                        Text(item.label).fontWeight(item == look ? .semibold : .regular)
                            .foregroundStyle(item == look ? .black : .white)
                            .frame(width: 96, height: 24)
                            .background {
                                if item == look { Rectangle().fill(Contrast.cyan).matchedGeometryEffect(id: "thumb", in: space) }
                            }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(item == look ? .isSelected : [])
                }
            }
            .clipShape(.rect(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.white).allowsHitTesting(false) }
            .accessibilityElement(children: .contain).accessibilityLabel("表示")
        } else {
            Picker("表示", selection: $look) {
                ForEach(HistoryLook.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
        }
    }
}

// MARK: - ハイコントラストの部品

struct ContrastButton: ButtonStyle {
    var isFilled = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let isLit = isFilled || configuration.isPressed
        configuration.label
            .lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(isLit ? AnyShapeStyle(.black) : AnyShapeStyle(.foreground))
            .background(isLit ? Contrast.cyan : .black, in: .rect(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(isLit ? Contrast.cyan : Contrast.thin) }
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(.rect)
    }
}

/// 白い枠のスイッチ。オンは水色の面に黒いつまみ
private struct ContrastSwitch: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn
        Button { withAnimation(.smooth(duration: 0.2)) { configuration.isOn.toggle() } } label: {
            HStack(spacing: 8) {
                configuration.label
                Spacer(minLength: 0)
                Capsule().fill(isOn ? Contrast.cyan : .black)
                    .overlay { Capsule().strokeBorder(isOn ? Contrast.cyan : .white) }
                    .overlay(alignment: isOn ? .trailing : .leading) { Circle().fill(isOn ? .black : .white).padding(4) }
                    .frame(width: 38, height: 20)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "オン" : "オフ")
    }
}

private struct ContrastRow: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Spacer(minLength: 0)
            configuration.content
        }
    }
}

/// 黄色の見出しの下に、白い枠の箱が並ぶ設定
private struct ContrastForm: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(sections: configuration.content) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        section.header.fontWeight(.semibold).title().padding(.leading, 12)
                        VStack(spacing: 0) {
                            ForEach(Array(section.content.enumerated()), id: \.element.id) { i, row in
                                if i > 0 { Rectangle().fill(.white.opacity(0.4)).frame(height: 1) }
                                row.padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                            }
                        }
                        .padding(.horizontal, 12)
                        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.white).allowsHitTesting(false) }
                        section.footer.padding(.leading, 12)
                    }
                }
            }
            .padding(20)
        }
    }
}
