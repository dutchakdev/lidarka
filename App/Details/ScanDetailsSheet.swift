import LidarkaUI
import QuickLook
import ScanCore
import SwiftUI

/// S05 · everything about a scan and what can be done with it (sheet 6): the capture, the model,
/// its versions (when it has more than one: edits and AI cleanup each save one), the storage, then
/// the actions. Reads the live item from the library, so a rename shows at once; closes itself when
/// the scan is gone. «Обробити на Mac» stays hidden until the Mac companion exists.
struct ScanDetailsSheet: View {
    let id: UUID
    /// Opens scrolled down to «Версії моделі» (the screenshot mode's versions screen).
    var showsVersions = false
    /// «Відкрити модель» opens the viewer (S16) through this, after the sheet closes; without it,
    /// Quick Look.
    var openModel: (() -> Void)? = nil

    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.Key.units) private var units = AppSettings.Default.units

    @State private var previewURL: URL?
    @State private var renaming: LibraryScan?
    @State private var deleting: LibraryScan?
    @State private var confirmsRawDeletion = false
    @State private var showsAccuracyInfo = false
    /// Which ⓘ is open: the LiDAR match's or an accuracy estimate's.
    @State private var accuracyInfo: AccuracyBadge.Method = .lidarAgreement
    @State private var failure: ScanEditFailure?
    @State private var showsFailure = false
    /// «Версії моделі»: the version whose actions are open, and the one about to be deleted.
    @State private var versionActions: ModelVersion?
    @State private var showsVersionActions = false
    @State private var deletingVersion: ModelVersion?
    @State private var showsVersionDeletion = false
    /// `showsVersions`: set once the sheet is laid out.
    @State private var scrollsToVersions = false

    var body: some View {
        NavigationStack {
            Group {
                if let item = model.item(id) {
                    content(item)
                } else {
                    Text("This scan is no longer in the library.")
                        .font(Typography.body)
                        .foregroundStyle(.token(.fgSecondary))
                        .multilineTextAlignment(.center)
                        .padding(Spacing.screenMarginWide)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.token(.bgPrimary))
                }
            }
            .navigationTitle(Text("Scan details"))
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
        .presentationDragIndicator(.visible)
        .quickLookPreview($previewURL)
        .scanEditPrompts(renaming: $renaming, deleting: $deleting) { dismiss() }
        .alert(Text("Couldn't change the scan"), isPresented: $showsFailure, presenting: failure) { _ in
            Button(role: .cancel) {} label: { Text("OK") }
        } message: { failure in
            failure.message
        }
    }

    private func content(_ item: LibraryScan) -> some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    VStack(alignment: .leading, spacing: Spacing.x2) {
                        Text(verbatim: item.manifest.name)
                            .font(Typography.title2)
                            .foregroundStyle(.token(.fgPrimary))
                            .accessibilityAddTraits(.isHeader)
                        if let badge = item.badge {
                            StatusBadge(badge)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                captureSection(item)
                if let entry = item.availableModel ?? item.manifest.bestModel {
                    modelSection(entry, mode: item.manifest.mode)
                }
                if item.versions.count > 1 {
                    versionsSection(item)
                }
                if let failure = item.manifest.failure {
                    failureSection(failure, item: item)
                }
                storageSection(item)
                actionsSection(item)
            }
            .groupedListStyle()
            .task {
                guard showsVersions, item.versions.count > 1 else { return }
                try? await Task.sleep(for: .milliseconds(400))
                scrollsToVersions = true
            }
            .onChange(of: scrollsToVersions) { _, scrolls in
                // The model's facts from the top edge, «Версії моделі» whole under them (iPhone and iPad).
                if scrolls { proxy.scrollTo(Self.modelRow, anchor: .top) }
            }
        }
        .confirmationDialog(
            Text("Delete the raw data?"), isPresented: $confirmsRawDeletion, titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                deleteRawData(item)
            } label: {
                Text("Delete raw data · \(ScanFormat.bytes(item.usage.raw))")
            }
        } message: {
            Text("The model stays. Reprocessing this scan won't be possible.")
        }
        .confirmationDialog(
            Text(verbatim: versionActions.map { VersionsL10n.name(of: $0) } ?? ""), isPresented: $showsVersionActions,
            titleVisibility: .visible, presenting: versionActions
        ) { version in
            if !version.isCurrent {
                Button {
                    makeCurrent(version, of: item)
                } label: {
                    Text(VersionsL10n.makeCurrent)
                }
            }
            if version.canDelete {
                Button(role: .destructive) {
                    deletingVersion = version
                    showsVersionDeletion = true
                } label: {
                    Text(VersionsL10n.deleteVersion)
                }
            }
        }
        .confirmationDialog(
            Text(VersionsL10n.deleteTitle), isPresented: $showsVersionDeletion, titleVisibility: .visible,
            presenting: deletingVersion
        ) { version in
            Button(role: .destructive) {
                deleteVersion(version, of: item)
            } label: {
                Text(VersionsL10n.deleteVersion)
            }
        } message: { version in
            Text(VersionsL10n.deleteMessage(ScanFormat.bytes(Self.fileSize(of: version.entry, in: item))))
        }
        .alert(
            accuracyInfo == .lidarAgreement ? Text("How the match with LiDAR is measured") : Text("How accuracy is estimated"),
            isPresented: $showsAccuracyInfo
        ) {
            Button(role: .cancel) {} label: { Text("OK") }
        } message: {
            if accuracyInfo == .lidarAgreement {
                Text("The median distance between the model and the LiDAR depth recorded during the scan: how closely the model follows the sensor. It isn't accuracy checked against a tape measure.")
            } else {
                Text(ScopedText.accuracyExplanation())
            }
        }
    }

    // MARK: Sections

    /// The model's first row: `showsVersions` scrolls it to the top edge.
    private static let modelRow = "model"

    private func captureSection(_ item: LibraryScan) -> some View {
        let manifest = item.manifest
        return Section {
            row(Text("Mode"), value: Text(manifest.mode.title))
            row(Text("Date"), value: Text(verbatim: ScanFormat.longDate(manifest.createdAt)))
            row(Text("Device"), value: Text(verbatim: "\(manifest.device.model) · iOS \(manifest.device.systemVersion)"))
            if manifest.mode == .photos {
                row(Text("Photos"), value: Text(verbatim: ScanFormat.count(item.frames)))
            } else if let passes = manifest.capture?.passes {
                row(Text("Frames · passes"), value: Text(verbatim: "\(ScanFormat.count(item.frames)) · \(passes)"))
            } else {
                row(Text("Frames"), value: Text(verbatim: ScanFormat.count(item.frames)))
            }
        } header: {
            ListSectionHeader(Text("Capture"))
        }
    }

    private func modelSection(_ entry: ModelEntry, mode: CaptureMode) -> some View {
        Section {
            if !entry.hasRealSize {
                row(Text("Size"), value: Text(ViewerL10n.sizeNotSetValue))
                    .id(Self.modelRow)
            } else if let size = entry.dimensionsMillimetres {
                row(Text("Size"), value: Text(verbatim: ScanFormat.dimensions(size, units: UnitsSetting(stored: units))))
                    .id(Self.modelRow)
            }
            if let triangles = entry.triangles {
                row(Text("Triangles"), value: Text(verbatim: ScanFormat.count(triangles)).font(Typography.mono))
            }
            if let texture = entry.textureSize {
                row(Text("Texture"), value: Text(verbatim: ScanFormat.texture(texture)))
            }
            if let accuracy = entry.accuracyMillimetres, let method = mode.accuracyMethod(of: entry.quality) {
                LabeledContent {
                    AccuracyBadge(millimeters: accuracy, method: method) {
                        accuracyInfo = method
                        showsAccuracyInfo = true
                    }
                } label: {
                    method == .lidarAgreement ? Text("Matches LiDAR") : Text("Accuracy")
                }
                .groupedListRow()
            }
            row(
                Text("Pipeline"),
                value: Text(verbatim: "\(entry.pipelineVersion) · \(String(localized: entry.quality.title))")
                    .font(Typography.mono))
        } header: {
            ListSectionHeader(Text("Model"))
        }
    }

    /// «Версії моделі»: oldest first, the current one marked; a tap offers «Зробити поточною» and
    /// «Видалити версію» (never the original's file), and «Повернути оригінал» when another is current.
    private func versionsSection(_ item: LibraryScan) -> some View {
        let current = item.versions.first(where: \.isCurrent)
        return Section {
            ForEach(item.versions) { version in
                if (!version.isCurrent || version.canDelete) && !item.isBusy {
                    Button {
                        versionActions = version
                        showsVersionActions = true
                    } label: {
                        versionRow(version)
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    .groupedListRow()
                } else {
                    versionRow(version)
                        .groupedListRow()
                }
            }
            if let current, current.kind != .original, item.versions.contains(where: { $0.kind == .original }) {
                actionRow(Text(VersionsL10n.restoreOriginal), systemImage: "arrow.uturn.backward") { restoreOriginal(of: item) }
                    .disabled(item.isBusy)
            }
        } header: {
            ListSectionHeader(Text(VersionsL10n.section))
        } footer: {
            Text(VersionsL10n.footer)
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgSecondary))
        }
    }

    private func versionRow(_ version: ModelVersion) -> some View {
        let entry = version.entry
        var detail = [ScanFormat.longDate(entry.createdAt)]
        if let triangles = entry.triangles { detail.append("\(ScanFormat.count(triangles)) ▲") }
        return HStack(alignment: .firstTextBaseline, spacing: Spacing.x3) {
            VStack(alignment: .leading, spacing: Spacing.x1) {
                Text(verbatim: VersionsL10n.name(of: version))
                    .font(Typography.body)
                    .foregroundStyle(.token(.fgPrimary))
                Text(verbatim: detail.joined(separator: " · "))
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
            if version.isCurrent {
                Label { Text(VersionsL10n.current) } icon: { Image(systemName: "checkmark") }
                    .font(Typography.footnoteEmphasized)
                    .foregroundStyle(.token(.fgPrimary))
            }
        }
        .multilineTextAlignment(.leading)
        .contentShape(.rect)
        // The separator under the row from its leading edge, not from the «Поточна» label's title.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(version.isCurrent ? .isSelected : [])
    }

    private func failureSection(_ failure: ScanFailure, item: LibraryScan) -> some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: Spacing.x1) {
                    (failure.code == ScanFailure.captureInterrupted
                        ? Text("The capture was interrupted") : Text("Processing failed"))
                        .font(Typography.headline)
                    (item.frameCount > 0
                        ? Text("The frames are kept: you can process them again.")
                        : Text("There are no frames to process again."))
                        .font(Typography.footnote)
                        .foregroundStyle(.token(.fgSecondary))
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.token(.stateDanger))
            }
            .groupedListRow()
            .accessibilityElement(children: .combine)
        }
    }

    private func storageSection(_ item: LibraryScan) -> some View {
        Section {
            StorageMeter(
                segments: [
                    .init(.models, bytes: item.usage.models + item.usage.other, label: Text("Model")),
                    .init(.rawData, bytes: item.usage.raw),
                ],
                legend: .inline
            )
            .padding(.vertical, Spacing.x2)
            .groupedListRow()
        } header: {
            ListSectionHeader(Text("Storage"))
        }
    }

    private func actionsSection(_ item: LibraryScan) -> some View {
        Section {
            if let url = item.modelURL {
                actionRow(Text("Open model"), systemImage: "cube") {
                    if let openModel {
                        dismiss()
                        openModel()
                    } else {
                        previewURL = url
                    }
                }
            }
            if item.manifest.status == .processing {
                Label { Text("Queued for processing") } icon: { Image(systemName: "clock") }
                    .foregroundStyle(.token(.fgSecondary))
                    .groupedListRow()
            } else if item.canReprocess {
                actionRow(Text("Reprocess"), systemImage: "arrow.counterclockwise") { reprocess(item) }
            }
            actionRow(Text("Rename"), systemImage: "pencil") { renaming = item }
            if item.canDeleteRawData {
                actionRow(Text("Delete raw data"), systemImage: "photo.stack") { confirmsRawDeletion = true }
            }
            Button(role: .destructive) {
                deleting = item
            } label: {
                Label { Text("Delete scan") } icon: { Image(systemName: "trash") }
                    .foregroundStyle(.token(.stateDanger))
            }
            .groupedListRow()
        } footer: {
            if !item.hasRawData, item.manifest.status != .processing {
                Text("Raw data is deleted, so this scan can't be reprocessed.")
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }
        }
    }

    private func row(_ title: Text, value: Text) -> some View {
        LabeledContent {
            value
                .foregroundStyle(.token(.fgSecondary))
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        } label: {
            title
        }
        .groupedListRow()
    }

    private func actionRow(_ title: Text, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { title } icon: { Image(systemName: systemImage) }
        }
        .groupedListRow()
    }

    // MARK: Actions

    private func reprocess(_ item: LibraryScan) {
        Task {
            do {
                try await model.reprocess(item.id)
                Announcer.post(String(localized: "Queued for processing"))
            } catch {
                show(error)
            }
        }
    }

    private func deleteRawData(_ item: LibraryScan) {
        Task {
            do {
                let freed = try await model.deleteRawData(of: item.id)
                Announcer.post(String(localized: "Freed \(ScanFormat.bytes(freed))"))
            } catch {
                show(error)
            }
        }
    }

    private func makeCurrent(_ version: ModelVersion, of item: LibraryScan) {
        Task {
            do {
                try await model.setCurrentModel(of: item.id, path: version.entry.path)
                Announcer.post(String(localized: VersionsL10n.madeCurrent))
            } catch {
                show(error)
            }
        }
    }

    private func restoreOriginal(of item: LibraryScan) {
        Task {
            do {
                try await model.restoreOriginal(of: item.id)
                Announcer.post(String(localized: VersionsL10n.restored))
            } catch {
                show(error)
            }
        }
    }

    private func deleteVersion(_ version: ModelVersion, of item: LibraryScan) {
        Task {
            do {
                try await model.deleteModel(of: item.id, path: version.entry.path)
                Announcer.post(String(localized: VersionsL10n.deleted))
            } catch {
                show(error)
            }
        }
    }

    static func fileSize(of entry: ModelEntry, in item: LibraryScan) -> Int64 {
        // A resource value, not `attributesOfItem`: that also reads timestamps (required-reason API).
        Int64((try? item.bundle.url(of: entry).resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    private func show(_ error: any Error) {
        failure = ScanEditFailure(error)
        showsFailure = true
    }
}
