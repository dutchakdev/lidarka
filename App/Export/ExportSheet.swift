import LidarkaUI
import MeshCore
import ScanCore
import SwiftUI

/// S20 · export (sheet 15). Left page: «Експорт» with five preset cards (the 2 × 2 grid and the
/// full-width «Сирі дані»), the «Розширено» row, the sizes («USDZ 18,4 МБ · GLB 16,9 МБ», «1:1, мм»),
/// «Поділитися» and the folder button («Зберегти у Files»). Right page: «Розширено» with every
/// option and «Поділитися · 11,2 МБ». No locks, no «Pro», no limits.
struct ExportSheet: View {
    let item: LibraryScan
    let viewer: ViewerModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(AppSettings.Key.exportPreset) private var storedPreset = ExportPresetSetting.default.rawValue
    @State private var model: ExportModel?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                if let model {
                    switch model.phase {
                    case .loading:
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .failed:
                        Text(ViewerL10n.exportUnavailable)
                            .font(Typography.body)
                            .foregroundStyle(.token(.fgSecondary))
                            .multilineTextAlignment(.center)
                            .padding(Spacing.screenMarginWide)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .ready, .exporting:
                        content(model)
                    }
                } else {
                    Color.clear
                }
            }
        }
        .background(.token(.bgPrimary))
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task {
            guard model == nil else { return }
            let model = ExportModel(item: item, preset: storedPreset)
            self.model = model
            await model.load(from: viewer)
        }
        .onDisappear {
            model?.cleanUp()
        }
        .alert(Text(ViewerL10n.exportFailedTitle), isPresented: $failed) {
            Button(role: .cancel) {} label: { Text(ViewerL10n.ok) }
        } message: {
            Text(ViewerL10n.exportFailedMessage)
        }
    }

    /// False for a model from photos until its scale is set: no «1:1, мм».
    private var hasRealSize: Bool { viewer.facts.hasRealSize }

    private var showsAdvanced: Bool { model?.showsAdvanced == true }

    /// «Експорт» with the close button, or «Розширено» with the button that folds it back.
    private var header: some View {
        HStack(alignment: .center, spacing: Spacing.x3) {
            Text(showsAdvanced ? ViewerL10n.advanced : ViewerL10n.export)
                .font(Typography.title2)
                .foregroundStyle(.token(.fgPrimary))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if showsAdvanced, let model {
                Button {
                    withAnimation(reduceMotion ? nil : Motion.standard) { model.showsAdvanced = false }
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.circleIcon)
                .accessibilityLabel(Text(ViewerL10n.advanced))
                .accessibilityValue(Text(ViewerL10n.expanded))
            } else {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.circleIcon)
                .accessibilityLabel(Text(ViewerL10n.close))
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.top, Spacing.x6)
        .padding(.bottom, Spacing.x3)
    }

    private func content(_ model: ExportModel) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.x4) {
                if model.showsAdvanced {
                    AdvancedExportOptions(model: model, hasRealSize: hasRealSize)
                    notes(model)
                } else {
                    presets(model)
                    advancedToggle(model)
                    notes(model)
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.x6)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            footer(model)
        }
    }

    // MARK: Presets

    private func presets(_ model: ExportModel) -> some View {
        let columns = typeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: Spacing.gridGap), GridItem(.flexible())]
        return VStack(spacing: Spacing.gridGap) {
            LazyVGrid(columns: columns, spacing: Spacing.gridGap) {
                ForEach([ExportPreset.print3D, .arWeb, .gameEditor, .pointCloud], id: \.self) { preset in
                    card(preset, model: model)
                }
            }
            card(.rawData, model: model, style: .row)
        }
    }

    private func card(_ preset: ExportPreset, model: ExportModel, style: PresetCard.Style = .tile) -> some View {
        let available = model.isAvailable(preset)
        let detail = available
            ? ViewerL10n.presetDetail(preset, cameraPoses: model.rawDataHasCameraPoses)
            : ViewerL10n.presetUnavailable(preset, pointCloud: model.isPointCloud)
        return PresetCard(
            title: Text(ExportPresetSetting(stored: preset.rawValue).title),
            detail: Text(verbatim: detail),
            systemImage: Self.symbol(of: preset),
            isSelected: model.preset == preset && !model.isCustomFormat,
            style: style
        ) {
            withAnimation(reduceMotion ? nil : Motion.snappy) { model.select(preset) }
            storedPreset = preset.rawValue
        }
        .disabled(!available || model.phase != .ready)
    }

    static func symbol(of preset: ExportPreset) -> String {
        switch preset {
        case .print3D: "printer"
        case .arWeb: "arkit"
        case .gameEditor: "gamecontroller"
        case .pointCloud: "aqi.medium"
        case .rawData: "doc.text"
        }
    }

    /// «Розширено ⌄»: opens the options page.
    private func advancedToggle(_ model: ExportModel) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : Motion.standard) { model.showsAdvanced = true }
        } label: {
            HStack {
                Text(ViewerL10n.advanced)
                    .font(Typography.body)
                    .foregroundStyle(.token(.fgPrimary))
                Spacer()
                Image(systemName: "chevron.down")
                    .font(Typography.subheadlineEmphasized)
                    .foregroundStyle(.token(.fgSecondary))
            }
            .padding(.horizontal, Spacing.x1)
            .frame(minHeight: ControlMetrics.touchTarget)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(ViewerL10n.collapsed))
    }

    @ViewBuilder
    private func notes(_ model: ExportModel) -> some View {
        if !hasRealSize, model.preset != .rawData || model.isCustomFormat {
            note(ViewerL10n.exportNoSizeNote)
        }
        if model.isPointCloud {
            note(ViewerL10n.pointCloudFormatsNote)
        }
        if model.preset == .rawData, !model.isCustomFormat {
            note(model.rawDataHasCameraPoses ? ViewerL10n.rawDataPosesNote : ViewerL10n.rawDataNote)
        }
        if let check = model.printCheck {
            printLine(check)
        }
        if let outcome = model.outcome, outcome != .cancelled {
            Banner(.success, title: Text(outcome == .saved ? ViewerL10n.savedToFiles : ViewerL10n.shared))
        }
    }

    /// «3D-друк»: one line on the closed copy the print formats get (docs/dev/export-formats.md «Друк»).
    @ViewBuilder
    private func printLine(_ check: ExportModel.PrintCheck) -> some View {
        switch check {
        case .checking:
            Label {
                Text(ExportL10n.checking)
            } icon: {
                ProgressView()
                    .controlSize(.small)
            }
            .font(Typography.footnote)
            .foregroundStyle(.token(.fgSecondary))
        case .ready(let closed):
            Banner(.success, title: Text(closed > 0 ? ExportL10n.holesClosed(closed) : ExportL10n.closedAlready))
        case .holes(let count, let atBottom):
            Banner(.warning, title: Text(ExportL10n.holesLeft(count)), message: Text(atBottom ? ExportL10n.bottomHint : ExportL10n.holesHint))
        case .tangled:
            Banner(.warning, title: Text(ExportL10n.tangled), message: Text(ExportL10n.tangledHint))
        }
    }

    private func note(_ text: LocalizedStringResource) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "info.circle")
        }
        .font(Typography.footnote)
        .foregroundStyle(.token(.fgSecondary))
    }

    // MARK: Footer

    /// Presets page: the sizes over «Поділитися» and the folder; options page: «Поділитися · N МБ».
    private func footer(_ model: ExportModel) -> some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            if case .exporting(let fraction) = model.phase, let fraction {
                ProgressBar(value: fraction)
                    .accessibilityLabel(Text(ViewerL10n.preparingFiles))
                    .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
            }
            if model.showsAdvanced {
                shareButton(model, label: model.totalBytes > 0
                    ? ViewerL10n.shareWithSize(ScanFormat.bytes(model.totalBytes)) : ViewerL10n.share)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: sizes(model))
                        .font(Typography.footnote.monospacedDigit())
                        .foregroundStyle(.token(.fgSecondary))
                    Spacer(minLength: Spacing.x2)
                    if let unit = unitLabel(model) {
                        Text(verbatim: unit)
                            .font(Typography.footnote)
                            .foregroundStyle(.token(.fgSecondary))
                    }
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: Spacing.x3) {
                    shareButton(model, label: ViewerL10n.share)
                    Button {
                        Task { await hand(model, to: .files) }
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.circleIcon)
                    .accessibilityLabel(Text(ViewerL10n.saveToFiles))
                    .disabled(!canExport(model))
                }
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.top, Spacing.x3)
        .padding(.bottom, Spacing.x2)
        .background(.token(.bgPrimary))
    }

    private func shareButton(_ model: ExportModel, label: LocalizedStringResource) -> some View {
        Button {
            Task { await hand(model, to: .share) }
        } label: {
            Label {
                Text(label)
            } icon: {
                Image(systemName: "square.and.arrow.up")
            }
        }
        .buttonStyle(.primary(isLoading: isExporting(model)))
        .disabled(!canExport(model))
    }

    private func canExport(_ model: ExportModel) -> Bool {
        model.phase == .ready && (!model.formats.isEmpty || model.preset == .rawData)
    }

    private func isExporting(_ model: ExportModel) -> Bool {
        if case .exporting = model.phase { return true }
        return false
    }

    /// «USDZ 18,4 МБ · GLB 16,9 МБ», or the frames' size.
    private func sizes(_ model: ExportModel) -> String {
        if model.preset == .rawData, !model.isCustomFormat {
            return String(localized: ViewerL10n.framesSize(ScanFormat.bytes(model.rawBytes)))
        }
        return model.estimates
            .map { "\($0.format.displayName) \(ScanFormat.bytes($0.bytes))" }
            .joined(separator: " · ")
    }

    /// «1:1, мм»: the model keeps its real size, in the file's unit.
    private func unitLabel(_ model: ExportModel) -> String? {
        guard model.preset != .rawData || model.isCustomFormat, hasRealSize else { return nil }
        let unit = model.fixedUnit ?? model.options.unit
        return "1:1, " + UnitsSetting(stored: unit.rawValue).symbol
    }

    private func hand(_ model: ExportModel, to destination: ExportModel.Destination) async {
        model.outcome = nil
        var fields: Log.Fields = [
            "scan": .string(model.item.id.uuidString), "preset": .string(model.preset.rawValue),
            "formats": .string(model.formats.map(\.rawValue).joined(separator: " ")),
            "custom": .bool(model.isCustomFormat), "to": .string(destination == .share ? "share" : "files"),
        ]
        let started = ContinuousClock.now
        do {
            let urls = try await model.export(for: destination)
            fields["files"] = .int(urls.count)
            fields["seconds"] = .seconds(AppUptime.seconds(started.duration(to: .now)))
            Log.export.info("export_written", "", fields)
            let handed: @MainActor (FileHandoff.Outcome) -> Void = { outcome in
                Log.export.info("export_handoff", "", ["to": fields["to"]!, "outcome": .string(String(describing: outcome))])
            }
            switch destination {
            case .share:
                FileHandoff.shared.share(urls) { outcome in
                    handed(outcome)
                    model.outcome = outcome
                }
            case .files:
                FileHandoff.shared.saveToFiles(urls) { outcome in
                    handed(outcome)
                    model.outcome = outcome
                    if outcome == .saved { Announcer.post(String(localized: ViewerL10n.savedToFiles)) }
                }
            }
        } catch {
            Log.export.error("export_failed", error: error, fields)
            failed = true
        }
    }
}

/// «Розширено» (sheet 15, right): format, detail with the live count and size, texture, units, up
/// axis, centring, file name. Controls a format fixes are shown with its value and disabled.
private struct AdvancedExportOptions: View {
    @Bindable var model: ExportModel
    let hasRealSize: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x4) {
            section(ViewerL10n.format) {
                ChoiceChips(
                    selection: Binding(get: { model.chosenFormat ?? .usdz }, set: { model.choose($0) }),
                    chips: ExportFormat.allCases.map { ChoiceChip($0, title: Text(verbatim: $0.displayName), isEnabled: model.isAvailable($0)) },
                    monospaced: true)
            }
            if model.totalTriangles > 0 {
                section(ViewerL10n.detail) {
                    VStack(alignment: .leading, spacing: Spacing.x2) {
                        Slider(value: $model.detail, in: 0...1) { Text(ViewerL10n.detail) }
                            .tint(Color.token(.accent))
                            .accessibilityValue(Text(ViewerL10n.trianglesCount(model.shownTriangles)))
                        HStack {
                            Text(verbatim: "\(ScanFormat.count(model.shownTriangles)) ▲")
                                .font(Typography.mono.weight(.semibold))
                            Spacer()
                            Text(verbatim: ScanFormat.bytes(model.totalBytes))
                                .font(Typography.headline)
                        }
                        .foregroundStyle(.token(.fgPrimary))
                        .accessibilityHidden(true)
                    }
                    .padding(Spacing.x4)
                    .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card, style: .continuous))
                }
            }
            VStack(spacing: 0) {
                row(ViewerL10n.texture) {
                    ChoiceChips(
                        selection: $model.options.textureSize,
                        chips: TextureSize.allCases.map {
                            ChoiceChip($0, title: Text(ViewerL10n.title(of: $0)), isEnabled: model.carriesTexture)
                        })
                        .fixedSize()
                }
                Divider()
                row(ViewerL10n.units) {
                    let fixed = model.fixedUnit
                    if !hasRealSize {
                        // The numbers in the file are the model's own: no unit makes them millimetres.
                        Text(ViewerL10n.sizeNotSetValue)
                            .font(Typography.body)
                            .foregroundStyle(.token(.fgTertiary))
                            .frame(minHeight: ControlMetrics.touchTarget)
                    } else {
                        Menu {
                            Picker(selection: $model.options.unit) {
                                ForEach(ExportUnit.allCases, id: \.self) { unit in
                                    Text(verbatim: UnitsSetting(stored: unit.rawValue).symbol).tag(unit)
                                }
                            } label: {
                                Text(ViewerL10n.units)
                            }
                        } label: {
                            Text(verbatim: UnitsSetting(stored: (fixed ?? model.options.unit).rawValue).symbol)
                                .font(Typography.body)
                                .foregroundStyle(.token(fixed == nil ? .fgSecondary : .fgTertiary))
                                .frame(minHeight: ControlMetrics.touchTarget)
                        }
                        .disabled(fixed != nil)
                    }
                }
                Divider()
                row(ViewerL10n.upAxis) {
                    ChoiceChips(
                        selection: Binding(get: { model.fixedUpAxis ?? model.options.upAxis }, set: { model.options.upAxis = $0 }),
                        chips: UpAxis.allCases.map {
                            ChoiceChip($0, title: Text(verbatim: $0.rawValue.uppercased()), isEnabled: model.fixedUpAxis == nil)
                        })
                        .fixedSize()
                }
                Divider()
                Toggle(isOn: $model.options.centerAtOrigin) {
                    Text(ViewerL10n.centerAtOrigin)
                        .font(Typography.body)
                        .foregroundStyle(.token(.fgPrimary))
                }
                .tint(Color.token(.accent))
                .padding(.horizontal, Spacing.x4)
                .frame(minHeight: ControlMetrics.touchTarget + Spacing.x2)
                Divider()
                row(ViewerL10n.fileName) {
                    HStack(spacing: 0) {
                        TextField(text: $model.fileName) { Text(ViewerL10n.fileName) }
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityHint(Text(ViewerL10n.fileNameHint(fileExtension)))
                        if !fileExtension.isEmpty {
                            Text(verbatim: "." + fileExtension)
                                .accessibilityHidden(true)
                        }
                    }
                    .font(Typography.monoFootnote)
                    .foregroundStyle(.token(.fgSecondary))
                }
            }
            .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card, style: .continuous))
        }
    }

    private var fileExtension: String {
        model.preset == .rawData && !model.isCustomFormat ? "zip" : (model.chosenFormat?.fileExtension ?? "")
    }

    private func section<Content: View>(_ title: LocalizedStringResource, @ViewBuilder content: () -> Content) -> some View {
        let body = content()
        return VStack(alignment: .leading, spacing: Spacing.x2) {
            Text(title)
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgSecondary))
                .accessibilityAddTraits(.isHeader)
            body
        }
    }

    private func row<Content: View>(_ title: LocalizedStringResource, @ViewBuilder content: () -> Content) -> some View {
        let control = content()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.x3) {
                Text(title)
                    .font(Typography.body)
                    .foregroundStyle(.token(.fgPrimary))
                Spacer(minLength: Spacing.x2)
                control
            }
            VStack(alignment: .leading, spacing: Spacing.x2) {
                Text(title)
                    .font(Typography.body)
                    .foregroundStyle(.token(.fgPrimary))
                control
            }
        }
        .padding(.horizontal, Spacing.x4)
        .padding(.vertical, Spacing.x2)
        .frame(minHeight: ControlMetrics.touchTarget + Spacing.x2)
    }
}
