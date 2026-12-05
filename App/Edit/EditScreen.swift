import LidarkaUI
import MeshCore
import ScanCore
import SwiftUI

/// S17 · basic editing (sheet 14): «Обрізати» (a box with X / Y / Z handles), «Підлога» (cut away
/// what is below a height, found automatically) and «Масштаб» (set one dimension). Undo / redo;
/// «Готово» saves a new model version, the original stays. «Зріз площиною» and «Вирівняти» come
/// in v1.0.
struct EditScreen: View {
    let item: LibraryScan
    let viewer: ViewerModel
    /// `true` when a new version was saved.
    let onClose: (Bool) -> Void

    @Environment(LibraryModel.self) private var library
    @AppStorage(AppSettings.Key.units) private var unitsSetting = AppSettings.Default.units
    @State private var model: EditModel?
    @State private var confirmsDiscard = false
    @State private var saveFailed = false

    private var units: UnitsSetting { UnitsSetting(stored: unitsSetting) }

    var body: some View {
        ZStack {
            Rectangle().fill(.token(.bgCapture)).ignoresSafeArea()
            if let model {
                switch model.phase {
                case .loading:
                    ProgressView()
                        .tint(Color(.fgPrimary, theme: .capture))
                        .accessibilityLabel(Text(ViewerL10n.openingModel))
                case .failed:
                    InterruptState(
                        systemImage: "xmark.circle", tint: .stateDanger, title: Text(ViewerL10n.editUnavailableTitle),
                        message: Text(ViewerL10n.editUnavailableMessage), actionTitle: Text(ViewerL10n.close)
                    ) {
                        onClose(false)
                    }
                case .ready, .saving:
                    editor(model)
                }
            }
        }
        .captureTheme()
        .task {
            guard model == nil else { return }
            let model = EditModel(item: item, library: library.library)
            self.model = model
            await model.load(from: viewer)
        }
        .confirmationDialog(Text(ViewerL10n.discardTitle), isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button(role: .destructive) {
                onClose(false)
            } label: {
                Text(ViewerL10n.discard)
            }
        }
        .alert(Text(ViewerL10n.saveFailedTitle), isPresented: $saveFailed) {
            Button(role: .cancel) {} label: { Text(ViewerL10n.ok) }
        } message: {
            Text(ViewerL10n.saveFailedMessage)
        }
    }

    private func editor(_ model: EditModel) -> some View {
        ZStack {
            ModelViewport(
                scene: model.scene, camera: model.camera, accessibilitySummary: Text(ViewerL10n.editViewportSummary))
                .ignoresSafeArea()
            EditOverlay(model: model, units: units)
                .ignoresSafeArea()

            VStack(spacing: Spacing.x3) {
                topBar(model)
                Spacer(minLength: 0)
                // iPad: the panel and the bar stay a centred column, as in the viewer.
                toolPanel(model)
                    .frame(maxWidth: LayoutMetrics.readableWidth)
                toolBar(model)
                    .frame(maxWidth: LayoutMetrics.readableWidth)
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.x2)
        }
        .alert(
            Text(ViewerL10n.nothingLeftTitle),
            isPresented: Binding(get: { model.refusal != nil }, set: { if !$0 { model.refusal = nil } })
        ) {
            Button(role: .cancel) {} label: { Text(ViewerL10n.ok) }
        } message: {
            Text(ViewerL10n.nothingLeftMessage)
        }
    }

    // MARK: Top bar

    private func topBar(_ model: EditModel) -> some View {
        HStack(spacing: Spacing.x3) {
            Button {
                if model.hasChanges { confirmsDiscard = true } else { onClose(false) }
            } label: {
                Text(ViewerL10n.cancel)
            }
            .buttonStyle(GlassCapsuleButtonStyle())

            Spacer(minLength: 0)

            HStack(spacing: 0) {
                Button {
                    Task { await model.undo() }
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .frame(width: ControlMetrics.touchTarget, height: ControlMetrics.touchTarget)
                }
                .disabled(!model.canUndo)
                .accessibilityLabel(Text(ViewerL10n.undo))
                Button {
                    Task { await model.redo() }
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .frame(width: ControlMetrics.touchTarget, height: ControlMetrics.touchTarget)
                }
                .disabled(!model.canRedo)
                .accessibilityLabel(Text(ViewerL10n.redo))
            }
            .buttonStyle(UndoButtonStyle())
            .padding(.horizontal, Spacing.x1)
            .glassPanel(in: .capsule)
            .overlay(alignment: .bottom) {
                if model.isWorking {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color(.fgPrimary, theme: .capture))
                        .offset(y: ControlMetrics.touchTarget * 0.75)
                        .accessibilityLabel(Text(ViewerL10n.working))
                }
            }

            Spacer(minLength: 0)

            Button {
                Task { await done(model) }
            } label: {
                if model.phase == .saving {
                    ProgressView().tint(Color(.fgOnAccent, theme: .capture))
                } else {
                    Text(ViewerL10n.done)
                }
            }
            .buttonStyle(GlassCapsuleButtonStyle(isProminent: true))
            .disabled(model.phase == .saving || model.isWorking)
        }
        .padding(.top, Spacing.x2)
    }

    private func done(_ model: EditModel) async {
        do {
            let saved = try await model.save()
            if saved { Announcer.post(String(localized: ViewerL10n.savedAsNewVersion)) }
            onClose(saved)
        } catch {
            saveFailed = true
        }
    }

    // MARK: Tools

    @ViewBuilder
    private func toolPanel(_ model: EditModel) -> some View {
        Group {
            switch model.tool {
            case .crop: CropPanel(model: model, units: units)
            case .floor: FloorPanel(model: model, units: units)
            case .scale: ScalePanel(model: model, units: units)
            }
        }
        .padding(Spacing.x4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(in: .rect(cornerRadius: Radius.card, style: .continuous))
    }

    private func toolBar(_ model: EditModel) -> some View {
        ActionBar(EditModel.Tool.allCases.map { tool in
            ActionBarItem(
                id: tool.rawValue, title: Text(ViewerL10n.title(of: tool)), systemImage: Self.symbol(of: tool),
                isSelected: model.tool == tool
            ) {
                model.resetCrop()
                model.tool = tool
            }
        })
    }

    static func symbol(of tool: EditModel.Tool) -> String {
        switch tool {
        case .crop: "crop"
        case .floor: "mountain.2"
        case .scale: "arrow.up.left.and.arrow.down.right"
        }
    }
}

// MARK: - Panels

/// «X 144 мм · Y 231 мм · Z 144 мм»: the crop box's size (sheet 14).
private struct CropPanel: View {
    let model: EditModel
    let units: UnitsSetting

    var body: some View {
        let size = model.box.size
        HStack(alignment: .top, spacing: Spacing.x4) {
            ForEach(ModelAxis.allCases) { axis in
                VStack(alignment: .leading, spacing: Spacing.x1) {
                    AxisBadge(axis)
                    Text(verbatim: ViewerFormat.length(millimetres: Double(size[axis.rawValue]) * 1_000, units: units))
                        .font(Typography.headline.monospacedDigit())
                        .foregroundStyle(.token(.fgPrimary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(ViewerL10n.cropBoxSize))
    }
}

/// «Підлога»: the height found, a slider to adjust it, «Прибрати підлогу».
private struct FloorPanel: View {
    let model: EditModel
    let units: UnitsSetting

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            Text(model.detectedFloor != nil ? ViewerL10n.floorFound : ViewerL10n.floorNotFound)
                .font(Typography.subheadlineEmphasized)
                .foregroundStyle(.token(.fgPrimary))
            let above = Double(model.floorHeight - model.bounds.min.y) * 1_000
            Slider(
                value: Binding(get: { model.floorHeight }, set: { model.floorHeight = $0 }),
                in: model.floorRange
            ) {
                Text(ViewerL10n.cutHeight)
            }
            .tint(Color(.accent, theme: .capture))
            .accessibilityValue(Text(ViewerL10n.aboveBottom(ViewerFormat.length(millimetres: above, units: units, extraDigits: 1))))
            HStack {
                Text(ViewerL10n.aboveBottom(ViewerFormat.length(millimetres: above, units: units, extraDigits: 1)))
                    .font(Typography.footnote.monospacedDigit())
                    .foregroundStyle(.token(.fgSecondary))
                    .accessibilityHidden(true)
                Spacer(minLength: Spacing.x2)
                Button {
                    Task { await model.removeFloor() }
                } label: {
                    Text(ViewerL10n.removeFloor)
                }
                .buttonStyle(.primary(size: .compact))
                .disabled(model.isWorking)
            }
        }
    }
}

/// «Масштаб»: one dimension set to a known value; the others follow.
private struct ScalePanel: View {
    let model: EditModel
    let units: UnitsSetting

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            ChoiceChips(
                selection: Binding(get: { model.scaleAxis }, set: { model.scaleAxis = $0 }),
                chips: ModelAxis.allCases.map { ChoiceChip($0, title: Text(verbatim: $0.letter)) }
            )
            .accessibilityLabel(Text(ViewerL10n.scaleAxis))
            HStack(spacing: Spacing.x2) {
                TextField(text: $text) { Text(ViewerL10n.newSize) }
                    .keyboardType(.decimalPad)
                    .focused($isFocused)
                    .font(Typography.headline.monospacedDigit())
                    .foregroundStyle(.token(.fgPrimary))
                    .padding(.horizontal, Spacing.x3)
                    .frame(minHeight: ControlMetrics.touchTarget)
                    .background(.token(.bgSecondary), in: .rect(cornerRadius: Radius.thumbnail))
                    .accessibilityLabel(Text(ViewerL10n.newSize))
                Text(verbatim: units.symbol)
                    .font(Typography.body)
                    .foregroundStyle(.token(.fgSecondary))
                Spacer(minLength: Spacing.x2)
                Button {
                    isFocused = false
                    guard let value = Self.number(text) else { return }
                    Task {
                        await model.scale(toMillimetres: value * units.millimetres)
                        fill()
                    }
                } label: {
                    Text(ViewerL10n.apply)
                }
                .buttonStyle(.primary(size: .compact))
                .disabled(Self.number(text) == nil || model.isWorking)
            }
            Text(ViewerL10n.scaleHint)
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgSecondary))
        }
        .onAppear(perform: fill)
        .onChange(of: model.scaleAxis) { fill() }
    }

    /// The current size along the axis, in the chosen units.
    private func fill() {
        let millimetres = Double(model.bounds.size[model.scaleAxis.rawValue]) * 1_000
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...units.fractionDigits + 1)).grouping(.never)
        text = (millimetres / units.millimetres).formatted(style)
    }

    /// A positive number typed with either decimal separator.
    static func number(_ text: String) -> Double? {
        let normalized = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized), value > 0, value.isFinite else { return nil }
        return value
    }
}

// MARK: - Buttons

/// «Скасувати» and «Готово» (sheet 14): glass capsules; the prominent one is `accent`.
struct GlassCapsuleButtonStyle: ButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        GlassCapsuleLabel(label: configuration.label, isProminent: isProminent, isPressed: configuration.isPressed)
    }
}

private struct GlassCapsuleLabel: View {
    let label: ButtonStyleConfiguration.Label
    let isProminent: Bool
    let isPressed: Bool

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let content = label
            .font(Typography.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.token(isProminent ? .fgOnAccent : .fgPrimary))
            .padding(.horizontal, Spacing.x5)
            .frame(minHeight: ControlMetrics.touchTarget + Spacing.x1)
            .opacity(isPressed || !isEnabled ? 0.6 : 1)
            .contentShape(.capsule)
        if isProminent {
            content.background(.token(.accent), in: .capsule)
        } else {
            content.glassPanel(in: .capsule)
        }
    }
}

private struct UndoButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        UndoLabel(label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct UndoLabel: View {
    let label: ButtonStyleConfiguration.Label
    let isPressed: Bool

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label
            .font(Typography.headline)
            .foregroundStyle(.token(isEnabled ? .fgPrimary : .fgTertiary))
            .opacity(isPressed ? 0.6 : 1)
            .contentShape(.rect)
    }
}
