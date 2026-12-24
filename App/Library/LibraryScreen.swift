import LidarkaUI
import ScanCore
import SwiftUI

/// Screens pushed on the library's navigation stack.
enum LibraryRoute: Hashable {
    case settings, storage, capabilities, tips, about, license, thirdPartyLicenses, processing
    /// «Звіт для розробника» (docs/dev/diagnostics.md).
    case developerReport
    /// The voluntary supporter purchase (Settings, About, the library's prompt).
    case support
    /// The supporters' roadmap (the supporters' section).
    case roadmap
    /// S16 · the model viewer of a scan.
    case viewer(UUID)
}

/// The scan a details sheet is open for.
struct DetailsTarget: Identifiable, Hashable {
    let id: UUID
    /// Opens scrolled down to «Версії моделі» (the screenshot mode's versions screen).
    var showsVersions = false
}

/// S04 · the library, the app's root: the scans on disk in a grid with search and mode chips, the
/// banners, the floating «Сканувати». On a device without LiDAR it is S27: «Моделі», the LiDAR
/// banner and no Scan button; everything else works.
struct LibraryScreen: View {
    @Environment(LibraryModel.self) private var model
    @Environment(ProcessingRunner.self) private var processing: ProcessingRunner?
    @Environment(\.deviceProbe) private var probe
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(SupportStore.self) private var support: SupportStore?
    @AppStorage(AppSettings.Key.openCameraOnLaunch) private var openCameraOnLaunch = AppSettings.Default.openCameraOnLaunch

    @State private var path: [LibraryRoute] = []
    @State private var isCapturing = false
    @State private var details: DetailsTarget?
    @State private var imports = ImportModel()
    @State private var isImporting = false
    @State private var isPickingPhotos = false
    @State private var renaming: LibraryScan?
    @State private var deleting: LibraryScan?
    @State private var showsCompatibleDevices = false
    /// The grid's width between the margins: how many columns fit on iPad.
    @State private var gridWidth: CGFloat = 0
    /// Where it opens (`AppStart`): the bare library unless the screenshot mode says otherwise.
    private let start: AppStart

    init(start: AppStart = AppStart()) {
        self.start = start
        _path = State(initialValue: start.path)
        _details = State(initialValue: start.details.map { DetailsTarget(id: $0, showsVersions: start.detailsShowsVersions) })
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.x4) {
                    banners
                        .padding(.horizontal, Spacing.screenMargin)
                    if !model.items.isEmpty {
                        FilterChipBar(selection: $model.filter, chips: chips)
                    }
                    grid
                }
                .padding(.top, Spacing.x2)
                .padding(.bottom, Spacing.x6)
            }
            .scrollDismissesKeyboard(.immediately)
            .onGeometryChange(for: CGFloat.self) { $0.size.width - 2 * Spacing.screenMargin } action: { gridWidth = $0 }
            .background(.token(.bgPrimary))
            .navigationTitle(probe.canScan ? Text("Scans") : Text("Models"))
            .searchable(text: $model.search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search"))
            .toolbar {
                if let processing, processing.isWorking {
                    ToolbarItem(placement: .topBarTrailing) {
                        ProcessingToolbarButton(runner: processing) { path.append(.processing) }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // «Модель із фото» is here on every device: where it can't run, its sheet says why.
                    Menu {
                        Button { isImporting = true } label: {
                            Label { Text(ViewerL10n.importModel) } icon: { Image(systemName: "square.and.arrow.down") }
                        }
                        .disabled(imports.isBusy)
                        Button { isPickingPhotos = true } label: {
                            Label { Text(PhotosL10n.fromPhotos) } icon: { Image(systemName: CaptureMode.photos.symbol) }
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(Text(PhotosL10n.addModel))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    LibraryMoreMenu(entry: supportEntry) { path.append(.support) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: LibraryRoute.settings) {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel(Text("Settings"))
                }
                // A supporter's badge (their highest tier, HERO ♥) under the title, inline or large,
                // whichever the bar shows.
                if let tier = supportEntry.tier {
                    ToolbarItem(placement: .subtitle) {
                        SupporterHeaderBadge(tier: tier) { path.append(.support) }
                    }
                    ToolbarItem(placement: .largeSubtitle) {
                        SupporterHeaderBadge(tier: tier) { path.append(.support) }
                    }
                }
            }
            .internalToolsMenu()
            .navigationDestination(for: LibraryRoute.self) { route in
                destination(route)
            }
            .safeAreaInset(edge: .bottom) {
                if probe.canScan {
                    ScanButton { isCapturing = true }
                        .padding(.bottom, Spacing.x2)
                } else {
                    // S27: no LiDAR, «Імпортувати» takes the button's place.
                    ScanButton(.importModels) { isImporting = true }
                        .disabled(imports.isBusy)
                        .padding(.bottom, Spacing.x2)
                }
            }
            .onAppear {
                // Back from Settings or Storage: the files may have changed.
                if model.phase == .loaded {
                    Task { await model.refresh() }
                }
            }
        }
        .fullScreenCover(isPresented: $isCapturing) {
            CaptureFlowView(libraryRoot: model.root) { id in
                isCapturing = false
                Task {
                    await model.refresh()
                    // Quick LiDAR finishes with its model (S12: «Стоп → одразу Переглядач»).
                    if let id, model.item(id)?.manifest.status == .ready, model.item(id)?.modelURL != nil {
                        path = [.viewer(id)]
                    }
                }
            }
        }
        .sheet(item: $details) { target in
            ScanDetailsSheet(id: target.id, showsVersions: target.showsVersions) {
                path.append(.viewer(target.id))
            }
        }
        .sheet(isPresented: $showsCompatibleDevices) {
            CompatibleDevicesSheet()
        }
        .sheet(isPresented: $isPickingPhotos) {
            PhotoImportSheet(onCreated: { _ in
                isPickingPhotos = false
                // The queue starts it (`RootView`); its card shows the progress.
                Task { await model.refresh() }
            }, samples: start.photos ?? [], sampleCamera: sampleCamera)
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: ModelFileFormat.pickerTypes) { result in
            if case .success(let url) = result {
                startImport(url)
            }
        }
        .onOpenURL { url in
            // «Відкрити в Lidarka» from Files or another app (S28).
            guard url.isFileURL else { return }
            startImport(url)
        }
        .scanEditPrompts(renaming: $renaming, deleting: $deleting)
        .task {
            if start.photos != nil { isPickingPhotos = true }
            await start()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, model.phase != .loading {
                Task { await model.refresh() }
            }
        }
    }

    /// The offer, or a supporter's badge and thanks (the store is absent only in previews).
    private var supportEntry: SupportEntry {
        support?.entry ?? .offer
    }

    /// Recovery and the first load, then «Одразу камера при запуску» (once per launch).
    private func start() async {
        await model.prepare()
        guard !model.didOpenCameraAtLaunch else { return }
        model.didOpenCameraAtLaunch = true
        if openCameraOnLaunch, probe.canScan {
            isCapturing = true
        }
    }

    // MARK: Banners

    @ViewBuilder
    private var banners: some View {
        if let progress = imports.progress {
            ImportProgressCard(progress: progress)
        }
        if let problem = imports.problem {
            ImportProblemCard(problem: problem) { imports.problem = nil }
        }
        if !probe.canScan {
            Banner(
                .info, title: Text("Scanning needs an iPhone Pro or iPad Pro with LiDAR"),
                message: Text("You can still import, view, edit and export models and see them in AR."), systemImage: "dot.radiowaves.left.and.right",
                actionTitle: Text("Compatible devices")
            ) {
                showsCompatibleDevices = true
            }
        }
        if case .failed = model.phase {
            Banner(
                .danger, title: Text("Couldn't open the library"),
                message: Text("Your scans stay in Files › Lidarka › Scans."), actionTitle: Text("Try again")
            ) {
                Task { await model.refresh() }
            }
        }
        let recovered = model.recovered
        if !recovered.isEmpty {
            Banner(
                .info, title: Text("Recovered an unfinished capture"), message: recoveredMessage(recovered),
                systemImage: "arrow.counterclockwise", actionTitle: Text("OK")
            ) {
                Task { await model.acknowledgeRecovery() }
            }
        }
        if model.isLowOnSpace, let storage = model.deviceStorage {
            let raw = model.totalUsage.raw
            Banner(
                .warning, title: Text("\(ScanFormat.bytes(storage.available)) free"),
                message: raw > 0 ? Text("Raw data takes \(ScanFormat.bytes(raw))") : nil,
                actionTitle: Text("Free up")
            ) {
                path.append(.storage)
            }
        }
        if !model.unreadable.isEmpty {
            Banner(
                .danger, title: Text("\(model.unreadable.count) scans couldn't be read"),
                message: Text("They stay in Files › Lidarka › Scans.")
            )
        }
        SupportPromptBanner(isCapturing: isCapturing) { path.append(.support) }
    }

    private func recoveredMessage(_ items: [LibraryScan]) -> Text {
        if items.count == 1, let item = items.first {
            return Text("“\(item.manifest.name)” kept its frames. Process it when it suits you.")
        }
        return Text("\(items.count) captures kept their frames. Process them when it suits you.")
    }

    // MARK: Grid

    private var chips: [FilterChip<LibraryFilter>] {
        model.availableFilters.map { filter in
            switch filter {
            case .all: FilterChip(id: filter, title: Text("All"), count: model.items.count)
            case .mode(let mode): FilterChip(id: filter, title: Text(mode.filterTitle))
            }
        }
    }

    /// Two columns on iPhone (one at accessibility sizes). On iPad as many cards of at least
    /// `cardMinWidth` as fit, up to `gridMaxColumns`: 3–4 (an 11″ in portrait has 3).
    private var columns: [GridItem] {
        if sizeClass == .regular {
            let minimum = typeSize.isAccessibilitySize ? LayoutMetrics.cardMinWidthAccessibility : LayoutMetrics.cardMinWidth
            guard gridWidth > 0 else {
                return [GridItem(.adaptive(minimum: minimum), spacing: Spacing.gridGap, alignment: .top)]
            }
            let count = LayoutMetrics.gridColumns(width: gridWidth, minimum: minimum, spacing: Spacing.gridGap)
            return Array(repeating: GridItem(.flexible(), spacing: Spacing.gridGap, alignment: .top), count: count)
        }
        if typeSize.isAccessibilitySize {
            return [GridItem(.flexible(), alignment: .top)]
        }
        return [
            GridItem(.flexible(), spacing: Spacing.gridGap, alignment: .top),
            GridItem(.flexible(), alignment: .top),
        ]
    }

    @ViewBuilder
    private var grid: some View {
        let visible = model.visibleItems
        if model.phase == .loading, model.items.isEmpty {
            LazyVGrid(columns: columns, spacing: Spacing.gridGap) {
                ForEach(0..<4, id: \.self) { _ in SkeletonCard() }
            }
            .padding(.horizontal, Spacing.screenMargin)
        } else if model.items.isEmpty {
            if model.phase == .loaded {
                emptyState
                    .padding(.top, Spacing.x8)
            }
        } else if visible.isEmpty {
            noResults
        } else {
            LazyVGrid(columns: columns, spacing: Spacing.gridGap) {
                ForEach(visible) { item in
                    tile(item)
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
        }
    }

    private func tile(_ item: LibraryScan) -> some View {
        // A processing scan shows its live percent and strip (sheet 3).
        let live = processing?.progress(for: item.id)
        return Button {
            open(item)
        } label: {
            ScanCard(
                title: Text(verbatim: item.manifest.name), meta: Text(verbatim: ScanFormat.cardMeta(item)),
                status: live.map { .processing(percent: $0.percent) } ?? item.badge,
                progress: live.map { Double($0.percent) / 100 }
            ) {
                ScanThumbnail(url: item.hasThumbnail ? item.bundle.thumbnailURL : nil, mode: item.manifest.mode)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            menu(for: item)
        }
        .accessibilityHint(opensModel(item) ? Text("Opens the model") : Text("Opens the details"))
        .accessibilityAction(named: Text("Details")) { details = DetailsTarget(id: item.id) }
        .accessibilityAction(named: Text("Rename")) { renaming = item }
        .accessibilityAction(named: Text("Delete")) { deleting = item }
    }

    @ViewBuilder
    private func menu(for item: LibraryScan) -> some View {
        if opensModel(item) {
            Button {
                path.append(.viewer(item.id))
            } label: {
                Label { Text("Open model") } icon: { Image(systemName: "cube") }
            }
        }
        Button {
            details = DetailsTarget(id: item.id)
        } label: {
            Label { Text("Details") } icon: { Image(systemName: "info.circle") }
        }
        Button {
            renaming = item
        } label: {
            Label { Text("Rename") } icon: { Image(systemName: "pencil") }
        }
        Divider()
        Button(role: .destructive) {
            deleting = item
        } label: {
            Label { Text("Delete") } icon: { Image(systemName: "trash") }
        }
    }

    /// A ready scan opens its model in the viewer (S16); others open details.
    private func opensModel(_ item: LibraryScan) -> Bool {
        item.manifest.status == .ready && item.modelURL != nil
    }

    private func open(_ item: LibraryScan) {
        if opensModel(item) {
            path.append(.viewer(item.id))
        } else {
            details = DetailsTarget(id: item.id)
        }
    }

    /// The stand-in camera of the screenshot mode; nil: the device's.
    private var sampleCamera: PhotoCameraEnvironment? {
        #if DEBUG || LIDARKA_INTERNAL
        if start.showsPhotoCamera { return FixturePhotoCamera.environment }
        #endif
        return nil
    }

    /// S28: imports a model file, then opens it in the viewer.
    private func startImport(_ url: URL) {
        let device = CaptureDevice(model: probe.model, systemVersion: probe.systemVersion, tier: probe.capabilities.tier)
        let library = model.library
        Task {
            guard let id = await imports.start(url, library: library, device: device) else { return }
            await model.refresh()
            Announcer.post(String(localized: ViewerL10n.imported))
            path = [.viewer(id)]
        }
    }

    /// «Спробуй переглядач»: the demo vase, opened in the viewer.
    private func addDemo() {
        let device = CaptureDevice(model: probe.model, systemVersion: probe.systemVersion, tier: probe.capabilities.tier)
        let library = model.library
        let name = String(localized: ViewerL10n.demoName)
        Task {
            guard let id = await imports.addDemo(name: name, library: library, device: device) else { return }
            await model.refresh()
            path = [.viewer(id)]
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if probe.canScan {
            EmptyState(
                title: Text("Make your first scan"),
                message: Text("Put an object on a table and walk around it. About 5 minutes.")
            ) {
                emptyActions(LibraryEmptyAction.offered(canScan: true, photos: probe.capabilities.supportsPhotogrammetry))
            }
        } else {
            EmptyState(
                title: Text("Your models will be here"),
                message: Text(ViewerL10n.emptyModelsMessage)
            ) {
                emptyActions(LibraryEmptyAction.offered(canScan: false, photos: probe.capabilities.supportsPhotogrammetry))
            }
        }
    }

    private func emptyActions(_ actions: [LibraryEmptyAction]) -> some View {
        VStack(spacing: Spacing.x2) {
            ForEach(actions, id: \.self) { action in
                switch action {
                case .importModel:
                    Button { isImporting = true } label: { Text(ViewerL10n.importModel) }
                        .buttonStyle(.secondary)
                case .fromPhotos:
                    Button { isPickingPhotos = true } label: { Text(PhotosL10n.fromPhotos) }
                        .buttonStyle(.secondary)
                case .tryTheViewer:
                    Button(action: addDemo) { Text(ViewerL10n.tryTheViewer) }
                        .buttonStyle(.text)
                }
            }
        }
        .disabled(imports.isBusy)
    }

    private var noResults: some View {
        VStack(spacing: Spacing.x2) {
            Text("Nothing found")
                .font(Typography.title3)
                .foregroundStyle(.token(.fgPrimary))
            Text("Try another name or filter.")
                .font(Typography.body)
                .foregroundStyle(.token(.fgSecondary))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing.x8)
        .padding(.horizontal, Spacing.screenMarginWide)
        .accessibilityElement(children: .combine)
    }

    // MARK: Navigation

    @ViewBuilder
    private func destination(_ route: LibraryRoute) -> some View {
        switch route {
        case .settings: SettingsScreen()
        case .storage: StorageScreen(library: model.library)
        case .capabilities: CapabilitiesView(probe: probe)
        case .tips: TipsScreen()
        case .about: AboutScreen()
        case .developerReport: DeveloperReportScreen()
        case .license: LicenseScreen()
        case .thirdPartyLicenses: ThirdPartyLicensesScreen()
        case .viewer(let id): ModelViewerScreen(
            id: id, opensExport: start.export == id, aiCleanup: start.aiCleanup?.scan == id ? start.aiCleanup : nil,
            opensPlan: start.plan == id, scaleMarks: start.scale == id ? start.scaleMarks : nil, turntable: start.turntable)
        case .processing: ProcessingScreen { isCapturing = true }
        case .support: SupportScreen()
        case .roadmap: RoadmapScreen()
        }
    }
}

/// What an empty library offers (S04; S27 on a device without LiDAR). Every device gets the demo
/// vase («Спробуй переглядач»): App Review often runs on a device without LiDAR, and the demo is how it
/// reaches the viewer, editing, export and AR there (docs/release/app-store.md, notes for App Review).
/// Without LiDAR, import comes first. «Модель із фото» where the device can make one; elsewhere it stays
/// in the toolbar's «+», which says why it can't.
enum LibraryEmptyAction: Hashable, CaseIterable {
    case importModel
    case fromPhotos
    case tryTheViewer

    static func offered(canScan: Bool, photos: Bool) -> [LibraryEmptyAction] {
        (canScan ? [] : [.importModel]) + (photos ? [.fromPhotos] : []) + [.tryTheViewer]
    }
}

/// The toolbar's «…»: «Підтримати проєкт» (a supporter: «Ви підтримуєте Lidarka ♥»), then the theme
/// switch, Automatic · Light · Dark. It takes the place of sheet 3's sun button, so the support entry
/// adds no icon to a toolbar that already carries more than the design's two.
struct LibraryMoreMenu: View {
    let entry: SupportEntry
    let onSupport: () -> Void

    @AppStorage(AppSettings.Key.appearance) private var appearance = AppSettings.Default.appearance

    var body: some View {
        let current = AppearanceSetting(stored: appearance)
        Menu {
            Button(action: onSupport) {
                switch entry {
                case .offer: Label { Text(SupportL10n.supportProject) } icon: { Image(systemName: "heart") }
                case .supporter: Label { Text(SupportL10n.youSupport) } icon: { Image(systemName: "heart.fill") }
                }
            }
            Divider()
            Picker(selection: $appearance) {
                ForEach(AppearanceSetting.allCases) { option in
                    Label { Text(option.title) } icon: { Image(systemName: option.symbol) }
                        .tag(option.rawValue)
                }
            } label: {
                Label { Text("Appearance") } icon: { Image(systemName: current.symbol) }
            }
            .pickerStyle(.menu)
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(Text("More"))
    }
}

/// S27 «Сумісні пристрої»: where scanning works.
struct CompatibleDevicesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label { Text("iPhone 12 Pro and newer Pro and Pro Max models") } icon: { Image(systemName: "iphone") }
                        .groupedListRow()
                    Label { Text("iPad Pro from 2020 on: 11″, 12.9″ and 13″") } icon: { Image(systemName: "ipad") }
                        .groupedListRow()
                } footer: {
                    Text("Scanning uses the LiDAR scanner next to the cameras. Without it you can still import, view, edit and export models.")
                        .font(Typography.footnote)
                        .foregroundStyle(.token(.fgSecondary))
                }
            }
            .groupedListStyle()
            .navigationTitle(Text("Compatible devices"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(Text("Close"))
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
