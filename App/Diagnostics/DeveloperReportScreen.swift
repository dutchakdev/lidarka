import LidarkaUI
import Observation
import ScanCore
import SwiftUI
import UIKit

/// «Звіт для розробника»: the state behind the screen. Reads the journal's size, makes the ZIP and
/// the short report off the main thread, and hands them over only on the person's tap.
@MainActor @Observable
final class DeveloperReportModel {
    enum Phase: Equatable {
        case idle
        /// Writing the ZIP; the fraction zipped.
        case building(Double?)
        case failed
    }

    let sources: DeveloperReport.Sources
    private(set) var summary: DeveloperReport.Summary?
    private(set) var header: Log.Fields = [:]
    private(set) var phase: Phase = .idle
    var includesRawScan = false
    var scanID: UUID?
    private(set) var copied = false

    @ObservationIgnored private var work: URL?

    init(sources: DeveloperReport.Sources = .device) {
        self.sources = sources
    }

    var isBuilding: Bool {
        if case .building = phase { return true }
        return false
    }

    func load() async {
        await DiagnosticsSink.shared.flushed()
        let sources = sources
        let (summary, header) = await Task.detached(priority: .userInitiated) {
            (DeveloperReport.summary(of: sources), SessionHeader.current())
        }.value
        self.summary = summary
        self.header = header
    }

    /// «Поділитися звітом»: the ZIP, then the share sheet. The file is removed once the sheet closes.
    func share(rawScan: ScanBundle?) async {
        guard !isBuilding else { return }
        phase = .building(rawScan == nil ? nil : 0)
        await DiagnosticsSink.shared.flushed()
        let sources = sources
        let folder = FileManager.default.temporaryDirectory.appending(path: "report-\(UUID().uuidString)", directoryHint: .isDirectory)
        work = folder
        let model = self
        let report: @Sendable (Double) -> Void = { fraction in
            Task { @MainActor in if model.isBuilding, rawScan != nil { model.phase = .building(fraction) } }
        }
        let started = ContinuousClock.now
        do {
            let archive = try await Task.detached(priority: .userInitiated) {
                try DeveloperReport.write(
                    sources: sources, header: SessionHeader.current(), rawScan: rawScan, created: Date(), to: folder,
                    progress: report)
            }.value
            Log.app.info("report_made", "", [
                "bytes_mb": .megabytes(archive.bytes), "files": .int(archive.plan.entries.count),
                "skipped": .int(archive.plan.skipped.count), "raw_scan": .bool(archive.plan.rawScan != nil),
                "seconds": .seconds(AppUptime.seconds(started.duration(to: .now))),
            ])
            phase = .idle
            FileHandoff.shared.share([archive.url]) { outcome in
                Log.app.info("report_handoff", "", ["outcome": .string(String(describing: outcome))])
                model.cleanUp()
            }
        } catch {
            Log.app.error("report_failed", error: error, ["raw_scan": .bool(rawScan != nil)])
            cleanUp()
            phase = .failed
        }
    }

    /// «Скопіювати короткий звіт».
    func copyShortReport() async {
        await DiagnosticsSink.shared.flushed()
        let sources = sources
        let text = await Task.detached(priority: .userInitiated) {
            DeveloperReport.shortReport(sources: sources, header: SessionHeader.current(), created: Date())
        }.value
        UIPasteboard.general.string = text
        Log.app.info("report_copied", "", ["bytes": .int(text.utf8.count)])
        Announcer.post(String(localized: "Short report copied"))
        copied = true
        try? await Task.sleep(for: .seconds(2))
        copied = false
    }

    func dismissFailure() {
        if phase == .failed { phase = .idle }
    }

    func cleanUp() {
        if let work { try? FileManager.default.removeItem(at: work) }
        work = nil
    }
}

/// «Звіт для розробника» (Settings, near About; the internal tools menu): what the report holds and
/// what it never does, the device it describes, the optional raw data of one scan, «Поділитися
/// звітом» and «Скопіювати короткий звіт». Nothing leaves the device without the share sheet.
struct DeveloperReportScreen: View {
    @Environment(LibraryModel.self) private var library
    @State private var model = DeveloperReportModel()

    private var rawScans: [LibraryScan] {
        library.items.filter { $0.hasRawData && !$0.isBusy }
    }

    private var chosenScan: LibraryScan? {
        guard model.includesRawScan, let id = model.scanID else { return nil }
        return rawScans.first { $0.id == id }
    }

    var body: some View {
        @Bindable var model = model
        List {
            if model.phase == .failed {
                Section {
                    Banner(.danger, title: Text("Couldn't make the report"), onClose: { model.dismissFailure() })
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            Section {
                VStack(alignment: .leading, spacing: Spacing.x2) {
                    Label { Text("What's inside").font(Typography.headline) } icon: { Image(systemName: "doc.text.magnifyingglass") }
                    Text("When something goes wrong, this report helps the developer find out why: the app's technical log on this device (what it did and when, errors, the scanner's tracking, speed, memory and heat) and the crash and hang reports iOS keeps for Lidarka.")
                        .font(Typography.body)
                }
                .padding(.vertical, Spacing.x2)
                .groupedListRow()
                .accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: Spacing.x2) {
                    Label { Text("Privacy").font(Typography.headline) } icon: { Image(systemName: "checkmark.shield") }
                    Text("No scan names, file names, photos, location or anything you typed. Scans appear only as random IDs.")
                        .font(Typography.body)
                    Text("The report stays on this device until you share it.")
                        .font(Typography.body)
                }
                .padding(.vertical, Spacing.x2)
                .groupedListRow()
                .accessibilityElement(children: .combine)
            }

            deviceSection

            Section {
                Toggle(isOn: $model.includesRawScan) { Text("Add raw scan data") }
                    .groupedListRow()
                    .disabled(rawScans.isEmpty || model.isBuilding)
                if model.includesRawScan, !rawScans.isEmpty {
                    Picker(selection: $model.scanID) {
                        ForEach(rawScans) { item in
                            Text(verbatim: item.manifest.name).tag(Optional(item.id))
                        }
                    } label: {
                        Text("Scan")
                    }
                    .groupedListRow()
                    if let chosenScan {
                        LabeledContent {
                            Text(verbatim: ScanFormat.bytes(chosenScan.usage.raw))
                                .monospacedDigit()
                        } label: {
                            Text("Raw data size")
                        }
                        .groupedListRow()
                    }
                }
            } header: {
                ListSectionHeader(Text("Raw scan data"))
            } footer: {
                (rawScans.isEmpty
                    ? Text("No scan has raw data.")
                    : Text("The scan's frames, depth and camera positions, so the developer can rebuild it on a computer. Large; the scan's name stays out."))
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }

            Section {
                VStack(spacing: Spacing.x3) {
                    Button {
                        Task { await model.share(rawScan: chosenScan?.bundle) }
                    } label: {
                        if model.isBuilding {
                            Text("Making the report…")
                        } else {
                            Label { Text("Share report") } icon: { Image(systemName: "square.and.arrow.up") }
                        }
                    }
                    .buttonStyle(.primary)
                    .disabled(model.isBuilding || model.summary == nil)
                    if case .building(let fraction?) = model.phase {
                        ProgressView(value: fraction)
                            .accessibilityLabel(Text("Making the report…"))
                    }
                    Button {
                        Task { await model.copyShortReport() }
                    } label: {
                        if model.copied {
                            Text("Copied")
                        } else {
                            Label { Text("Copy short report") } icon: { Image(systemName: "doc.on.doc") }
                        }
                    }
                    .buttonStyle(.secondary)
                    .disabled(model.isBuilding)
                }
                .padding(.vertical, Spacing.x2)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text("The short report is plain text for a chat: the device, the last capture's numbers and the latest warnings and errors.")
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }
        }
        .groupedListStyle()
        .navigationTitle(Text("Report for the developer"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.load()
        }
        .onChange(of: model.includesRawScan) { _, includes in
            if includes, model.scanID == nil { model.scanID = rawScans.first?.id }
        }
        .onDisappear {
            if !model.isBuilding { model.cleanUp() }
        }
    }

    private var deviceSection: some View {
        Section {
            row(Text("Device"), value: header(DiagnosticsHeader.device))
            row(Text(verbatim: "iOS"), value: header(DiagnosticsHeader.system))
            row(Text("Version"), value: "\(BuildInfo.version) (\(BuildInfo.build))")
            row(Text("Commit"), value: BuildInfo.commit)
            // Shown before anything is shared: the reason the privacy manifest declares (7D9E.1).
            row(Text("Free space"), value: freeDisk)
            row(Text("Journal"), value: model.summary.map { ScanFormat.bytes($0.journalBytes) })
            row(Text("Sessions"), value: model.summary.map { "\($0.sessions)" })
            row(Text("Crash and hang reports"), value: model.summary.map { "\($0.metricKitFiles)" })
        } header: {
            ListSectionHeader(Text("This device"))
        }
    }

    private func header(_ key: String) -> String? {
        model.header[key]?.text
    }

    private var freeDisk: String? {
        guard case .int(let bytes) = model.header[DiagnosticsHeader.freeDisk] else { return nil }
        return ScanFormat.bytes(Int64(bytes))
    }

    private func row(_ label: Text, value: String?) -> some View {
        LabeledContent {
            Text(verbatim: value ?? "—")
                .monospacedDigit()
                .textSelection(.enabled)
        } label: {
            label
        }
        .groupedListRow()
        .redacted(reason: value == nil ? .placeholder : [])
    }
}
