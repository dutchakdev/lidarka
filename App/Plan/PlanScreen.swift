import LidarkaUI
import MeshCore
import ScanCore
import SwiftUI

/// «План» (sheet 19, S14) of any mesh: a scan, a model from photos, an import. «План | 3D» on top, the
/// side it is seen from («Зверху · Спереду · Збоку») where S14 has the rooms, the drawing with its
/// dimensions, the cut, the calibration card (it opens the editor's «Масштаб»), the formats and
/// «Експортувати план». S14's own screen, with rooms and doors from RoomPlan, is another tool.
struct PlanScreen: View {
    let viewer: ViewerModel

    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @AppStorage(AppSettings.Key.units) private var unitsSetting = AppSettings.Default.units
    @State private var model: PlanModel?
    @State private var isCalibrating = false
    @State private var isExporting = false
    @State private var exportTask: Task<Void, Never>?
    @State private var failed = false

    private var units: UnitsSetting { UnitsSetting(stored: unitsSetting) }

    var body: some View {
        ZStack {
            Rectangle().fill(.token(.bgPrimary)).ignoresSafeArea()
            if let model {
                switch model.phase {
                case .loading: loading
                case .failed:
                    InterruptState(
                        systemImage: "xmark.circle", tint: .stateDanger, title: Text(PlanL10n.unavailableTitle),
                        message: Text(PlanL10n.unavailableMessage), actionTitle: Text(PlanL10n.back)
                    ) {
                        dismiss()
                    }
                case .ready: content(model)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PillPicker(
                    selection: Binding(get: { false }, set: { if $0 { dismiss() } }),
                    options: [.init(false, title: Text(PlanL10n.plan)), .init(true, title: Text(verbatim: "3D"))])
                    .fixedSize()
            }
        }
        .task {
            guard model == nil else { return }
            let model = PlanModel(viewer: viewer)
            self.model = model
            await model.load()
        }
        .onDisappear {
            // A file still being written goes too, and no share sheet opens over the viewer.
            let export = exportTask
            export?.cancel()
            Task {
                await export?.value
                model?.cleanUp()
            }
        }
        .fullScreenCover(isPresented: $isCalibrating) {
            if let item = viewer.item {
                EditScreen(item: item, viewer: viewer, tool: .scale) { saved in
                    isCalibrating = false
                    guard saved else { return }
                    Task {
                        await viewer.load()
                        await model?.load()
                        await library.refresh()
                    }
                }
            }
        }
        .alert(Text(ViewerL10n.exportFailedTitle), isPresented: $failed) {
            Button(role: .cancel) {} label: { Text(ViewerL10n.ok) }
        } message: {
            Text(ViewerL10n.exportFailedMessage)
        }
    }

    private var loading: some View {
        VStack(spacing: Spacing.x4) {
            ProgressView()
            Text(PlanL10n.drawing)
                .font(Typography.subheadline)
                .foregroundStyle(.token(.fgSecondary))
        }
        .accessibilityElement(children: .combine)
    }

    private func content(_ model: PlanModel) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.x4) {
                ChoiceChips(
                    selection: Binding(get: { model.side }, set: { model.side = $0 }),
                    chips: PlanSide.allCases.map { ChoiceChip($0, title: Text(PlanL10n.title(of: $0))) }
                )
                .accessibilityLabel(Text(PlanL10n.viewpoint))
                paper(model)
                options(model)
                calibration(model)
            }
            .frame(maxWidth: LayoutMetrics.listMaxWidth)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.vertical, Spacing.x3)
        }
        .safeAreaInset(edge: .bottom) { footer(model) }
    }

    // MARK: The drawing

    private func paper(_ model: PlanModel) -> some View {
        ZStack {
            if let plan = model.plan {
                let image = PlanRenderer.image(model.drawing(plan, units: units), longest: 360, scale: displayScale)
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel(Text(summary(plan, model: model)))
            } else if model.isDrawing {
                ProgressView()
            } else {
                Text(PlanL10n.nothingLeft)
                    .font(Typography.body)
                    .foregroundStyle(.token(.fgSecondary))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(Spacing.x2)
        .frame(maxWidth: .infinity, minHeight: 300, maxHeight: 460)
        .background(model.plan == nil ? Color.token(.bgElevated) : .white, in: .rect(cornerRadius: Radius.card, style: .continuous))
    }

    private func summary(_ plan: ModelPlan, model: PlanModel) -> LocalizedStringResource {
        let size = model.hasRealSize
            ? "\(PlanFormat.length(meters: plan.width, units: units)) × \(PlanFormat.length(meters: plan.height, units: units))"
            : String(localized: ViewerL10n.sizeNotSet)
        return PlanL10n.summary(String(localized: PlanL10n.view(of: plan.side)), size)
    }

    // MARK: Options

    private func options(_ model: PlanModel) -> some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            Toggle(isOn: Binding(get: { model.cut != nil }, set: { model.setCut($0) })) {
                Text(PlanL10n.cut)
            }
            if let cut = model.cut {
                Slider(
                    value: Binding(get: { cut }, set: { model.cut = $0 }), in: model.depth * 0.01...model.depth * 0.99
                ) {
                    Text(PlanL10n.cut)
                }
                .accessibilityValue(Text(verbatim: model.cutText(cut, units: units)))
                Text(verbatim: model.cutText(cut, units: units))
                    .font(Typography.footnote.monospacedDigit())
                    .foregroundStyle(.token(.fgSecondary))
                    .accessibilityHidden(true)
            }
            Rectangle()
                .fill(.token(.separator))
                .frame(height: 1)
            Toggle(isOn: Binding(get: { model.showsPicture }, set: { model.showsPicture = $0 })) {
                Text(PlanL10n.picture)
            }
        }
        .font(Typography.body)
        .foregroundStyle(.token(.fgPrimary))
        .tint(Color.token(.accent))
        .padding(Spacing.x4)
        .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card, style: .continuous))
    }

    /// S14's «Калібрування». Without a real size it is what the plan needs first.
    private func calibration(_ model: PlanModel) -> some View {
        HStack(spacing: Spacing.x3) {
            Image(systemName: "ruler")
                .font(Typography.title3)
                .foregroundStyle(.token(model.hasRealSize ? .fgPrimary : .stateWarning))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.x1) {
                Text(model.hasRealSize ? PlanL10n.calibration : ViewerL10n.sizeNotSet)
                    .font(Typography.headline)
                    .foregroundStyle(.token(.fgPrimary))
                Text(model.hasRealSize ? PlanL10n.calibrationMessage : PlanL10n.noSizeMessage)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { isCalibrating = true } label: { Text(PlanL10n.start) }
                .buttonStyle(.secondary(size: .compact))
                .disabled(!viewer.canEdit)
        }
        .padding(Spacing.x4)
        .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    // MARK: Export

    private func footer(_ model: PlanModel) -> some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            HStack(spacing: Spacing.x3) {
                ChoiceChips(
                    selection: Binding(get: { model.format }, set: { model.format = $0 }),
                    chips: PlanModel.Format.allCases.map { ChoiceChip($0, title: Text(verbatim: $0.rawValue.uppercased())) },
                    monospaced: true
                )
                .accessibilityLabel(Text(ViewerL10n.format))
                Text(PlanL10n.detail(of: model.format, hasRealSize: model.hasRealSize))
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: Spacing.x3) {
                Button {
                    exportTask = Task { await export(model) { FileHandoff.shared.share($0, completion: $1) } }
                } label: {
                    Text(PlanL10n.export)
                }
                .buttonStyle(.primary(isLoading: isExporting))
                Button {
                    exportTask = Task { await export(model) { FileHandoff.shared.saveToFiles($0, completion: $1) } }
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.circleIcon)
                .accessibilityLabel(Text(ViewerL10n.saveToFiles))
            }
            .disabled(model.plan == nil || isExporting)
        }
        .frame(maxWidth: LayoutMetrics.listMaxWidth)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.top, Spacing.x3)
        .padding(.bottom, Spacing.x2)
        .background(.token(.bgPrimary))
    }

    private func export(
        _ model: PlanModel, to handOff: ([URL], @escaping @MainActor (FileHandoff.Outcome) -> Void) -> Void
    ) async {
        isExporting = true
        defer { isExporting = false }
        do {
            let url = try await model.export(units: units)
            guard !Task.isCancelled else { return }
            Log.export.info("plan_written", "", [
                "format": .string(model.format.rawValue), "side": .string(model.side.rawValue), "cut": .bool(model.cut != nil),
                "real_size": .bool(model.hasRealSize),
            ])
            handOff([url]) { outcome in
                if outcome == .saved { Announcer.post(String(localized: ViewerL10n.savedToFiles)) }
            }
        } catch is CancellationError {
        } catch {
            Log.export.error("plan_failed", error: error, ["format": .string(model.format.rawValue)])
            failed = true
        }
    }
}
