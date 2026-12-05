import SwiftUI

// Controls of the model viewer, the editor and the export sheet (sheets 13, 14, 15; S16, S17, S20).

extension View {
    /// A floating panel over a 3D scene (viewer and editor bars, the info chip): Liquid Glass in the
    /// capture theme, solid capture `bg.elevated` under Reduce Transparency; `bg.elevated` elsewhere.
    public func glassPanel<S: Shape>(in shape: S) -> some View {
        modifier(GlassPanel(shape: shape))
    }
}

private struct GlassPanel<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.tokenTheme) private var theme

    func body(content: Content) -> some View {
        if theme == .capture {
            content.captureGlass(in: shape)
        } else {
            content.background(.token(.bgElevated), in: shape).elevation(Elevation.raised)
        }
    }
}

/// One button of an `ActionBar`: an icon over a short label.
public struct ActionBarItem: Identifiable {
    public let id: String
    public let title: Text
    public let systemImage: String
    /// The screen's main action (sheet 13 «Експорт»): drawn as a filled capsule.
    public let isProminent: Bool
    /// The active tool (sheet 14 «Обрізати»).
    public let isSelected: Bool
    public let isEnabled: Bool
    public let action: () -> Void

    public init(
        id: String, title: Text, systemImage: String, isProminent: Bool = false, isSelected: Bool = false,
        isEnabled: Bool = true, action: @escaping () -> Void
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.isProminent = isProminent
        self.isSelected = isSelected
        self.isEnabled = isEnabled
        self.action = action
    }
}

/// The glass bar at the bottom of the viewer and the editor (sheets 13, 14): equal-width buttons,
/// icon over label; a prominent or selected one sits in an `accent` capsule. At accessibility text
/// sizes the labels go and the icons stay (each button keeps its label for VoiceOver and the
/// Large Content Viewer).
public struct ActionBar: View {
    let items: [ActionBarItem]

    @Environment(\.dynamicTypeSize) private var typeSize

    public init(_ items: [ActionBarItem]) {
        self.items = items
    }

    public var body: some View {
        HStack(spacing: Spacing.x1) {
            ForEach(items) { item in
                Button(action: item.action) {
                    ActionBarLabel(item: item, showsTitle: !typeSize.isAccessibilitySize)
                }
                .buttonStyle(.plain)
                .disabled(!item.isEnabled)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(item.isSelected ? .isSelected : [])
                .accessibilityShowsLargeContentViewer {
                    Label { item.title } icon: { Image(systemName: item.systemImage) }
                }
            }
        }
        .padding(Spacing.x1)
        .glassPanel(in: .rect(cornerRadius: Radius.panel, style: .continuous))
    }
}

private struct ActionBarLabel: View {
    let item: ActionBarItem
    let showsTitle: Bool

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let isFilled = item.isProminent || item.isSelected
        VStack(spacing: Spacing.x1) {
            Image(systemName: item.systemImage)
                .font(Typography.headline)
            if showsTitle {
                item.title
                    .font(Typography.captionEmphasized)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .foregroundStyle(.token(!isEnabled ? .fgTertiary : isFilled ? .fgOnAccent : .fgPrimary))
        .frame(maxWidth: .infinity, minHeight: ControlMetrics.captureTouchTarget)
        .padding(.vertical, Spacing.x1)
        .background {
            if isFilled {
                RoundedRectangle(cornerRadius: Radius.panel - Spacing.x1, style: .continuous)
                    .fill(.token(.accent))
            }
        }
        .contentShape(.rect)
    }
}

/// The axes of a model, with their token colours. A colour always comes with its letter.
public enum ModelAxis: Int, CaseIterable, Identifiable, Sendable {
    case x, y, z

    public var id: Self { self }

    public var letter: String {
        switch self {
        case .x: "X"
        case .y: "Y"
        case .z: "Z"
        }
    }

    public var token: ColorToken {
        switch self {
        case .x: .axisX
        case .y: .axisY
        case .z: .axisZ
        }
    }
}

/// An axis letter in its colour (sheet 14): «X» red, «Y» green, «Z» blue. `filled` draws the
/// letter on a coloured disc, as on the editor's handles (meant for the capture theme, where
/// `fg.primary` is white).
public struct AxisBadge: View {
    let axis: ModelAxis
    let filled: Bool

    public init(_ axis: ModelAxis, filled: Bool = false) {
        self.axis = axis
        self.filled = filled
    }

    public var body: some View {
        if filled {
            Text(verbatim: axis.letter)
                .font(Typography.captionEmphasized)
                // Sheet 14: the letter is dark on the light green Y (white on it is 2:1), white on X and Z.
                .foregroundStyle(.token(axis == .y ? .fgOnAccent : .fgPrimary))
                .frame(minWidth: Spacing.x6, minHeight: Spacing.x6)
                .background(.token(axis.token), in: .circle)
                .accessibilityLabel(Text(verbatim: axis.letter))
        } else {
            Text(verbatim: axis.letter)
                .font(Typography.footnoteEmphasized)
                .foregroundStyle(.token(axis.token))
                .accessibilityLabel(Text(verbatim: axis.letter))
        }
    }
}

/// One choice of `ChoiceChips`.
public struct ChoiceChip<Value: Hashable>: Identifiable {
    public let value: Value
    public let title: Text
    public let isEnabled: Bool

    public var id: Value { value }

    public init(_ value: Value, title: Text, isEnabled: Bool = true) {
        self.value = value
        self.title = title
        self.isEnabled = isEnabled
    }
}

/// A single choice among a few short options as separate capsules (sheet 15: «USDZ GLB OBJ STL 3MF
/// PLY», «1K 2K 4K Ориг.», «Y Z»). Selected is `accent`; an unavailable option stays visible,
/// dimmed. Wraps onto more lines when the text is large.
public struct ChoiceChips<Value: Hashable>: View {
    @Binding var selection: Value
    let chips: [ChoiceChip<Value>]
    let monospaced: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(selection: Binding<Value>, chips: [ChoiceChip<Value>], monospaced: Bool = false) {
        _selection = selection
        self.chips = chips
        self.monospaced = monospaced
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.x2) { buttons }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: Spacing.x2)], alignment: .leading, spacing: Spacing.x2) {
                buttons
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var buttons: some View {
        ForEach(chips) { chip in
            let isSelected = chip.value == selection
            Button {
                withAnimation(reduceMotion ? nil : Motion.snappy) { selection = chip.value }
            } label: {
                chip.title
                    .font(monospaced ? Typography.monoFootnote.weight(.semibold) : Typography.subheadlineEmphasized)
                    .lineLimit(1)
                    .foregroundStyle(.token(!chip.isEnabled ? .fgTertiary : isSelected ? .fgOnAccent : .fgPrimary))
                    .padding(.horizontal, Spacing.x3)
                    .frame(minWidth: ControlMetrics.touchTarget, minHeight: ControlMetrics.compactHeight)
                    .background(.token(isSelected ? .accent : .bgSecondary), in: .capsule)
                    .padding(.vertical, (ControlMetrics.touchTarget - ControlMetrics.compactHeight) / 2)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!chip.isEnabled)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }
}

/// A preset card of the export sheet (sheet 15). `.tile`: icon above the title, the formats in
/// mono (the 2 × 2 grid). `.row`: icon beside the title, a plain subtitle (the full-width «Сирі
/// дані»). The selected card has an `accent` outline; a disabled one says why in its subtitle.
public struct PresetCard: View {
    public enum Style: Sendable {
        case tile
        case row
    }

    let title: Text
    let detail: Text
    let systemImage: String
    let isSelected: Bool
    let style: Style
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    public init(
        title: Text, detail: Text, systemImage: String, isSelected: Bool, style: Style = .tile,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.detail = detail
        self.systemImage = systemImage
        self.isSelected = isSelected
        self.style = style
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            content
            .padding(Spacing.x4)
            .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card, style: .continuous))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .strokeBorder(.token(.accent), lineWidth: 2)
                }
            }
            .contentShape(.rect(cornerRadius: Radius.card))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var content: some View {
        switch style {
        case .tile:
            VStack(alignment: .leading, spacing: Spacing.x2) {
                icon
                Spacer(minLength: 0)
                titleText
                detail
                    .font(Typography.monoFootnote)
                    .foregroundStyle(.token(.fgSecondary))
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        case .row:
            HStack(spacing: Spacing.x3) {
                icon
                VStack(alignment: .leading, spacing: Spacing.x1) {
                    titleText
                    detail
                        .font(Typography.footnote)
                        .foregroundStyle(.token(.fgSecondary))
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var icon: some View {
        Image(systemName: systemImage)
            .font(Typography.title3)
            .foregroundStyle(.token(isEnabled ? .fgPrimary : .fgTertiary))
            .accessibilityHidden(true)
    }

    private var titleText: some View {
        title
            .font(Typography.headline)
            .foregroundStyle(.token(isEnabled ? .fgPrimary : .fgTertiary))
            .multilineTextAlignment(.leading)
    }
}

/// A thin progress bar for screens (import, export): `accent` on `separator`.
public struct ProgressBar: View {
    let value: Double

    public init(value: Double) {
        self.value = value
    }

    public var body: some View {
        LinearProgressBar(value: value)
    }
}

#Preview("Viewer controls") {
    @Previewable @State var format = "usdz"
    @Previewable @State var axis = "y"
    VStack(spacing: Spacing.x4) {
        ActionBar([
            ActionBarItem(id: "edit", title: Text(verbatim: "Редагувати"), systemImage: "crop") {},
            ActionBarItem(id: "ar", title: Text(verbatim: "AR"), systemImage: "arkit") {},
            ActionBarItem(id: "export", title: Text(verbatim: "Експорт"), systemImage: "square.and.arrow.up", isProminent: true) {},
        ])
        .captureTheme()
        HStack { ForEach(ModelAxis.allCases) { AxisBadge($0, filled: true) } }
        ChoiceChips(selection: $format, chips: ["usdz", "glb", "obj", "stl", "3mf", "ply"].map {
            ChoiceChip($0, title: Text(verbatim: $0.uppercased()), isEnabled: $0 != "stl")
        }, monospaced: true)
        ChoiceChips(selection: $axis, chips: [ChoiceChip("y", title: Text(verbatim: "Y")), ChoiceChip("z", title: Text(verbatim: "Z"))])
        PresetCard(title: Text(verbatim: "AR і сайти"), detail: Text(verbatim: "USDZ + GLB"), systemImage: "arkit", isSelected: true) {}
        ProgressBar(value: 0.68)
    }
    .padding(Spacing.x4)
    .background(.token(.bgCapture))
}
