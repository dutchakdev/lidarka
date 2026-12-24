import LidarkaUI
import MeshCore
import ScanCore
import SwiftUI

/// S16 · the model viewer (sheet 13): the model full screen on the dark stage, orbit / pinch / pan,
/// «Текстура · Глина · Сітка», the info chip, «скинути вид» and the bar «Редагувати · План · AR ·
/// Експорт». A model of unknown size (from photos) says so and offers «Задати розмір».
/// With AI cleanup in the release, «AI-обробка» joins the bar (`AICleanupAvailability`): early access
/// for someone who hasn't supported, the run for a supporter (`AICleanupSheet`). «Виміряти», «Друк»
/// and «Точність» come later. Pushed on the library's stack, so the system back button and the swipe
/// back work; the «…» menu renames, shows the details or deletes.
struct ModelViewerScreen: View {
    let id: UUID
    /// Opens the export sheet as soon as the model shows (the screenshot mode's export screen).
    var opensExport = false
    /// Opens «AI-обробка» as soon as the model shows, with its finished run if given (the screenshot
    /// mode's AI screen). Nothing opens when this release or this person has no AI cleanup.
    var aiCleanup: AICleanupStart?
    /// Opens the plan, or the editor's «Масштаб» with these points marked, as soon as the model shows
    /// (the screenshot mode's plan and scale screens).
    var opensPlan = false
    var scaleMarks: [CGPoint]?
    /// The first-open turntable; off for a still screenshot.
    var turntable = true

    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppSettings.Key.units) private var unitsSetting = AppSettings.Default.units
    @AppStorage(ARQuickLookPresenter.hintShownKey) private var arHintShown = false
    @Environment(SupportStore.self) private var support: SupportStore?
    /// The supporter's switch in «Для підтримувачів».
    @AppStorage(PremiumFeature.aiRefinement.settingKey) private var aiSwitch = PremiumFeature.aiRefinement.isOnByDefault

    @State private var model: ViewerModel?
    @State private var renaming: LibraryScan?
    @State private var deleting: LibraryScan?
    @State private var showsDetails = false
    /// The editor is open, starting with this tool.
    @State private var editing: EditModel.Tool?
    @State private var showsPlan = false
    @State private var isExporting = false
    @State private var showsARHint = false
    @State private var didTurntable = false
    @State private var ai: AICleanupModel?
    @State private var showsAI = false
    /// «Про підтримку» in the AI sheet: the Support screen opens once the sheet is gone.
    @State private var supportAfterAI = false
    @State private var showsSupport = false
    private let aiText = AIText()

    var body: some View {
        ZStack {
            Rectangle().fill(.token(.bgCapture)).ignoresSafeArea()
            if let model {
                stage(model)
            }
        }
        .captureTheme()
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                titleView
            }
            ToolbarItem(placement: .topBarTrailing) {
                moreMenu
            }
        }
        .task {
            guard model == nil else { return }
            let model = ViewerModel(id: id, library: library.library)
            self.model = model
            await model.load()
        }
        .onDisappear {
            // «План» is pushed on top and draws this model.
            if !showsPlan { model?.close() }
        }
        .onChange(of: model?.phase) { _, phase in
            guard phase == .ready, !didTurntable else { return }
            didTurntable = true
            if turntable, !reduceMotion { model?.camera.turntable() }
            if let model { Announcer.post(String(localized: summary(model))) }
            if opensExport, model?.item != nil { isExporting = true }
            if opensPlan, model?.canPlan == true { showsPlan = true }
            if scaleMarks != nil, model?.canEdit == true { editing = .scale }
            if aiCleanup != nil, model?.item != nil, aiText != nil, aiAvailability.showsAction {
                let cleanup = openAI()
                #if DEBUG || LIDARKA_INTERNAL
                if let result = aiCleanup?.result { cleanup.showFinished(result) }
                // The model turned a little and moved up above the half-height sheet, as one would
                // drag it to see both (the screenshot mode's AI screen).
                if let camera = model?.camera {
                    camera.orbit(by: CGSize(width: 60, height: 20))
                    camera.zoom(by: 0.85)
                    camera.raise(by: 0.2)
                }
                #else
                _ = cleanup
                #endif
            }
        }
        .sheet(isPresented: $showsDetails, onDismiss: {
            // «Версії моделі» may have made another version current.
            guard let model, library.item(id)?.availableModel?.path != model.item?.availableModel?.path else { return }
            Task { await model.load() }
        }) {
            ScanDetailsSheet(id: id, openModel: {})
        }
        .sheet(isPresented: $isExporting) {
            if let model, let item = model.item {
                ExportSheet(item: item, viewer: model)
            }
        }
        .fullScreenCover(item: $editing) { tool in
            if let model, let item = model.item {
                EditScreen(item: item, viewer: model, tool: tool, marks: scaleMarks ?? []) { saved in
                    editing = nil
                    if saved {
                        Task {
                            await model.load()
                            await library.refresh()
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showsAI, onDismiss: {
            guard supportAfterAI else { return }
            supportAfterAI = false
            showsSupport = true
        }) { [ai] in
            // `ai` read here, in the body: the sheet's first open (`openAI` sets it and opens the sheet
            // at once) sees the model, not the nil before it (a blank sheet otherwise).
            if let aiText, let ai, let item = currentItem {
                AICleanupSheet(
                    text: aiText, item: item, availability: aiAvailability, model: ai,
                    onSaved: {
                        await model?.load()
                        await library.refresh()
                    },
                    onSupport: {
                        supportAfterAI = true
                        showsAI = false
                    })
            }
        }
        .navigationDestination(isPresented: $showsSupport) {
            SupportScreen()
        }
        .navigationDestination(isPresented: $showsPlan) {
            if let model {
                PlanScreen(viewer: model)
            }
        }
        .alert(Text(hasRealSize ? ViewerL10n.arHintTitle : ViewerL10n.sizeNotSet), isPresented: $showsARHint) {
            if !hasRealSize {
                Button { editing = .scale } label: { Text(ViewerL10n.setSize) }
            }
            Button {
                if hasRealSize { arHintShown = true }
                openAR()
            } label: {
                Text(ViewerL10n.openAR)
            }
            Button(role: .cancel) {} label: { Text(ViewerL10n.cancel) }
        } message: {
            Text(hasRealSize ? ViewerL10n.arHintMessage : ViewerL10n.arNoSizeMessage)
        }
        .scanEditPrompts(renaming: $renaming, deleting: $deleting) { dismiss() }
    }

    private var units: UnitsSetting { UnitsSetting(stored: unitsSetting) }

    private var hasRealSize: Bool { model?.facts.hasRealSize != false }

    private var currentItem: LibraryScan? {
        library.item(id) ?? model?.item
    }

    // MARK: Stage

    @ViewBuilder
    private func stage(_ model: ViewerModel) -> some View {
        switch model.phase {
        case .loading:
            loading
        case .missing:
            InterruptState(
                systemImage: "questionmark.folder", tint: .stateWarning, title: Text(ViewerL10n.missingTitle),
                message: Text(ViewerL10n.missingMessage), actionTitle: Text(ViewerL10n.backToLibrary)
            ) {
                dismiss()
            }
        case .corrupted:
            corrupted(model)
        case .ready:
            ready(model)
        }
    }

    private var loading: some View {
        VStack(spacing: Spacing.x4) {
            if let item = currentItem, item.hasThumbnail {
                ScanThumbnail(url: item.bundle.thumbnailURL, mode: item.manifest.mode)
                    .frame(maxWidth: 220, maxHeight: 220)
                    .clipShape(.rect(cornerRadius: Radius.card))
                    .opacity(0.6)
                    .accessibilityHidden(true)
            }
            ProgressView()
                .tint(Color(.fgPrimary, theme: .capture))
            Text(ViewerL10n.openingModel)
                .font(Typography.subheadline)
                .foregroundStyle(.token(.fgSecondary))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func corrupted(_ model: ViewerModel) -> some View {
        if let item = model.item, item.canReprocess {
            // «Файл моделі пошкоджено · Сирі дані цілі · Переобробити» (S29).
            InterruptState(.fileCorrupted, action: {
                Task {
                    try? await library.reprocess(item.id)
                    dismiss()
                }
            }, onClose: { dismiss() })
        } else {
            InterruptState(
                systemImage: "xmark.circle", tint: .stateDanger, title: Text(ViewerL10n.unreadableTitle),
                message: Text(ViewerL10n.unreadableMessage), actionTitle: Text(ViewerL10n.backToLibrary)
            ) {
                dismiss()
            }
        }
    }

    private func ready(_ model: ViewerModel) -> some View {
        ZStack {
            ModelViewport(
                scene: model.scene, camera: model.camera, accessibilitySummary: Text(summary(model)),
                hitTest: { model.hit(at: $0) }
            )
            .ignoresSafeArea()

            VStack(spacing: Spacing.x3) {
                modePicker(model)
                    .padding(.top, Spacing.x2)
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: Spacing.x3) {
                    VStack(alignment: .leading, spacing: Spacing.x2) {
                        if !model.facts.hasRealSize, model.canEdit {
                            Button { editing = .scale } label: {
                                Label { Text(ViewerL10n.setSize) } icon: { Image(systemName: "ruler") }
                            }
                            .buttonStyle(GlassCapsuleButtonStyle())
                        }
                        InfoChip(facts: model.facts, units: units, isExpanded: Binding(
                            get: { model.isInfoExpanded }, set: { model.isInfoExpanded = $0 }))
                    }
                    Spacer(minLength: 0)
                    Button {
                        model.camera.reset(animated: !reduceMotion)
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .buttonStyle(.circleIcon)
                    .accessibilityLabel(Text(ViewerL10n.resetView))
                }
                // iPad: the chip, the reset button and the bar stay a centred column, not the screen's edges.
                .frame(maxWidth: LayoutMetrics.readableWidth)
                actionBar(model)
                    .frame(maxWidth: LayoutMetrics.readableWidth)
            }
            .padding(.horizontal, Spacing.screenMargin)
            .padding(.bottom, Spacing.x2)
        }
    }

    private func modePicker(_ model: ViewerModel) -> some View {
        let modes: [ViewerMode] = model.isPointCloud ? [.texture, .clay] : ViewerMode.allCases
        return PillPicker(
            selection: Binding(get: { model.mode }, set: { model.mode = $0 }),
            options: modes.map { PillPicker.Option($0, title: Text(ViewerL10n.title(of: $0, pointCloud: model.isPointCloud))) }
        )
        .accessibilityLabel(Text(ViewerL10n.displayMode))
    }

    private func actionBar(_ model: ViewerModel) -> some View {
        var items = [
            ActionBarItem(
                id: "edit", title: Text(ViewerL10n.edit), systemImage: "crop", isEnabled: model.canEdit
            ) {
                editing = .crop
            },
            ActionBarItem(id: "plan", title: Text(PlanL10n.plan), systemImage: "ruler", isEnabled: model.canPlan) {
                showsPlan = true
            },
            ActionBarItem(id: "ar", title: Text(verbatim: "AR"), systemImage: "arkit", isEnabled: model.canShowAR) {
                if arHintShown, hasRealSize { openAR() } else { showsARHint = true }
            },
        ]
        if let aiText, aiAvailability.showsAction {
            items.append(ActionBarItem(
                id: "ai", title: Text(aiText.title), systemImage: "wand.and.stars", isEnabled: model.item != nil
            ) {
                openAI()
            })
        }
        items.append(ActionBarItem(
            id: "export", title: Text(ViewerL10n.export), systemImage: "square.and.arrow.up", isProminent: true,
            isEnabled: model.item != nil
        ) {
            isExporting = true
        })
        return ActionBar(items)
    }

    /// «AI-обробка» for this scan and this person (hidden without it in the release or with the
    /// supporter's switch off).
    private var aiAvailability: AICleanupAvailability {
        guard let item = currentItem else { return .hidden }
        return AICleanupAvailability(item, isSupporter: support?.isSupporter ?? false, isOn: aiSwitch)
    }

    @discardableResult
    private func openAI() -> AICleanupModel {
        let model = ai ?? AICleanupModel(engine: DeviceAICleanupEngine(library: library.library))
        ai = model
        showsAI = true
        return model
    }

    // MARK: Top bar

    private var titleView: some View {
        VStack(spacing: 0) {
            Text(verbatim: currentItem?.manifest.name ?? "")
                .font(Typography.headline)
                .foregroundStyle(.token(.fgPrimary))
                .lineLimit(1)
            if let subtitle {
                Text(verbatim: subtitle)
                    .font(Typography.caption)
                    .foregroundStyle(.token(.fgSecondary))
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// «Максимум · Mac», «На пристрої», «Імпортовано · OBJ», «Демо», with «змінено» for an edit.
    private var subtitle: String? {
        guard let item = currentItem else { return nil }
        return ViewerL10n.subtitle(for: item)
    }

    private var moreMenu: some View {
        Menu {
            if let item = currentItem {
                Button {
                    renaming = item
                } label: {
                    Label { Text(ViewerL10n.rename) } icon: { Image(systemName: "pencil") }
                }
                Button {
                    showsDetails = true
                } label: {
                    Label { Text(ViewerL10n.details) } icon: { Image(systemName: "info.circle") }
                }
                Divider()
                Button(role: .destructive) {
                    deleting = item
                } label: {
                    Label { Text(ViewerL10n.delete) } icon: { Image(systemName: "trash") }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(Text(ViewerL10n.more))
    }

    // MARK: Actions

    private func openAR() {
        guard let url = model?.modelURL else { return }
        ARQuickLookPresenter.shared.present(url)
    }

    private func summary(_ model: ViewerModel) -> LocalizedStringResource {
        let name = currentItem?.manifest.name ?? ""
        let size = model.facts.dimensionsMillimetres.map { ScanFormat.dimensions($0, units: units) }
            ?? (model.facts.hasRealSize ? "" : String(localized: ViewerL10n.sizeNotSet))
        return ViewerL10n.viewportSummary(name, size, String(localized: ViewerL10n.title(of: model.mode, pointCloud: model.isPointCloud)))
    }
}

/// The info chip (sheet 13): the size in the chosen units («Розмір не задано» without a real one) over «248 тис. ▲ · 86 МБ · ±2 мм»; for
/// Quick LiDAR, «Відповідність LiDAR ±4 мм» on a line below instead. A tap folds it to the size alone.
struct InfoChip: View {
    let facts: ModelFacts
    let units: UnitsSetting
    @Binding var isExpanded: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : Motion.snappy) { isExpanded.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: Spacing.x1) {
                if let size = facts.dimensionsMillimetres {
                    Text(verbatim: ScanFormat.dimensions(size, units: units))
                        .font(Typography.subheadlineEmphasized)
                        .foregroundStyle(.token(.fgPrimary))
                } else if !facts.hasRealSize {
                    Text(ViewerL10n.sizeNotSet)
                        .font(Typography.subheadlineEmphasized)
                        .foregroundStyle(.token(.fgPrimary))
                }
                if isExpanded, let detail = Self.detail(facts, units: units) {
                    Text(verbatim: detail)
                        .font(Typography.footnote)
                        .foregroundStyle(.token(.fgSecondary))
                }
                if isExpanded, let match = Self.lidarMatch(facts, units: units) {
                    Text(match)
                        .font(Typography.footnote)
                        .foregroundStyle(.token(.fgSecondary))
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, Spacing.x4)
            .padding(.vertical, Spacing.x3)
            .frame(minHeight: ControlMetrics.touchTarget)
            .glassPanel(in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(isExpanded ? ViewerL10n.collapseHint : ViewerL10n.expandHint))
    }

    /// «248 тис. ▲ · 86 МБ · ±2 мм».
    static func detail(_ facts: ModelFacts, units: UnitsSetting) -> String? {
        var parts: [String] = []
        if let triangles = facts.triangles {
            parts.append("\(triangles.formatted(.number.notation(.compactName))) ▲")
        } else if let points = facts.points {
            parts.append(String(localized: ViewerL10n.pointsCompact(points.formatted(.number.notation(.compactName)))))
        }
        if let bytes = facts.fileBytes {
            parts.append(ScanFormat.bytes(bytes))
        }
        if let accuracy = facts.accuracyMillimetres, facts.accuracyMethod != nil, facts.accuracyMethod != .lidarAgreement {
            parts.append("±" + ViewerFormat.length(millimetres: accuracy, units: units))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// «Відповідність LiDAR ±4 мм», on a line of its own: Quick LiDAR's number is how closely the
    /// model follows its own depth, not an accuracy (`CaptureMode.accuracyMethod(of:)`).
    static func lidarMatch(_ facts: ModelFacts, units: UnitsSetting) -> LocalizedStringResource? {
        guard facts.accuracyMethod == .lidarAgreement, let accuracy = facts.accuracyMillimetres else { return nil }
        return ViewerL10n.matchesLiDAR("±" + ViewerFormat.length(millimetres: accuracy, units: units))
    }
}

/// Lengths in the chosen units for the viewer, the editor and export.
enum ViewerFormat {
    /// «2 мм», «0,2 см», «12,5 мм» (one more decimal than the size line, for small values).
    static func length(millimetres: Double, units: UnitsSetting, extraDigits: Int = 0) -> String {
        let value = millimetres / units.millimetres
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...(units.fractionDigits + extraDigits)))
        return value.formatted(style) + " " + units.symbol
    }
}
