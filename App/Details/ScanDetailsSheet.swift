import LidarkaUI
import QuickLook
import ScanCore
import SwiftUI

/// S05 · everything about a scan and what can be done with it (sheet 6): the capture, the model,
/// the storage, then the actions. Reads the live item from the library, so a rename shows at once;
/// closes itself when the scan is gone. «Обробити на Mac» stays hidden until the Mac companion exists.
struct ScanDetailsSheet: View {
    let id: UUID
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
            if let failure = item.manifest.failure {
                failureSection(failure, item: item)
            }
            storageSection(item)
            actionsSection(item)
        }
        .groupedListStyle()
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

    private func captureSection(_ item: LibraryScan) -> some View {
        let manifest = item.manifest
        return Section {
            row(Text("Mode"), value: Text(manifest.mode.title))
            row(Text("Date"), value: Text(verbatim: ScanFormat.longDate(manifest.createdAt)))
            row(Text("Device"), value: Text(verbatim: "\(manifest.device.model) · iOS \(manifest.device.systemVersion)"))
            if let passes = manifest.capture?.passes {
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
            if let size = entry.dimensionsMillimetres {
                row(Text("Size"), value: Text(verbatim: ScanFormat.dimensions(size, units: UnitsSetting(stored: units))))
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

    private func show(_ error: any Error) {
        failure = ScanEditFailure(error)
        showsFailure = true
    }
}
