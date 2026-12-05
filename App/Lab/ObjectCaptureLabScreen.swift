import ScanCore
import SwiftUI

/// The S1 spike's lab (docs/spikes/s1-object-capture.md): Object Capture on this device, every
/// detail level, and a report to paste into the chat. Internal: English, `Text(verbatim:)`.
struct ObjectCaptureLabScreen: View {
    @State private var store: LabStore
    private let support: LabSupport
    private let probe: DeviceProbe
    @State private var capturing: LabRun?
    @State private var opened: LabRun?
    @State private var problem: String?

    init() {
        self.init(store: LabStore(), support: .current(), probe: .current())
    }

    init(store: LabStore, support: LabSupport, probe: DeviceProbe) {
        _store = State(initialValue: store)
        self.support = support
        self.probe = probe
    }

    var body: some View {
        List {
            deviceSection
            if !support.canCapture {
                Section {
                    LabUnsupportedView(reason: support.reason)
                }
            }
            runsSection
        }
        .navigationTitle(Text(verbatim: "Object Capture lab"))
        .toolbar {
            if support.canCapture {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(LabCaptureMode.allCases, id: \.self) { mode in
                            Button { startCapture(mode) } label: { Text(verbatim: "New \(mode.rawValue) capture") }
                        }
                    } label: {
                        Label { Text(verbatim: "New capture") } icon: { Image(systemName: "plus") }
                    }
                }
            }
        }
        .task { store.reload() }
        .navigationDestination(item: $opened) { run in
            LabRunScreen(run: run, store: store, support: support)
        }
        .fullScreenCover(item: $capturing) { run in
            LabCaptureScreen(run: run) {
                capturing = nil
                opened = run
            }
        }
        .alert(
            Text(verbatim: "The lab could not start"),
            isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
        ) {
            Button(role: .cancel) {} label: { Text(verbatim: "OK") }
        } message: {
            Text(verbatim: problem ?? "")
        }
    }

    private var deviceSection: some View {
        Section {
            LabRow("Model", probe.model)
            LabRow("System", "iOS \(probe.systemVersion)")
            LabRow("Object Capture", support.objectCapture ? "supported" : "not supported")
            LabRow("Photogrammetry", support.photogrammetry ? "supported" : "not supported")
            if let images = support.reconstructionMaximumImages {
                LabRow("Max images", "\(images)")
            }
            if let dimension = support.reconstructionMaximumImageDimension {
                LabRow("Max image side", "\(dimension) px")
            }
            if !support.levels.isEmpty {
                LabRow("Detail levels", support.levels.map(\.name).joined(separator: ", "))
            }
        } header: {
            Text(verbatim: "This device")
        }
    }

    private var runsSection: some View {
        Section {
            if store.runs.isEmpty {
                Text(verbatim: "No runs yet.").foregroundStyle(.secondary)
            }
            ForEach(store.runs) { run in
                Button { opened = run } label: { LabRunRow(report: run.report) }
                    .tint(.primary)
            }
            ForEach(store.loadErrors, id: \.self) { error in
                Text(verbatim: error).font(.caption).foregroundStyle(.red)
            }
        } header: {
            Text(verbatim: "Runs")
        } footer: {
            Text(verbatim: "Files: On My iPhone › Lidarka › Lab")
        }
    }

    private func startCapture(_ mode: LabCaptureMode) {
        do {
            capturing = try store.newRun(mode: mode, support: support, probe: probe)
        } catch {
            problem = String(describing: error)
        }
    }
}

/// The unsupported state: the Simulator, or a device without Object Capture.
struct LabUnsupportedView: View {
    let reason: String?

    var body: some View {
        ContentUnavailableView {
            Label { Text(verbatim: "Object Capture is not supported on this device") } icon: {
                Image(systemName: "cube.transparent")
            }
        } description: {
            Text(verbatim: reason ?? "")
        }
    }
}

struct LabRunRow: View {
    let report: LabReport

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: report.label.isEmpty ? report.runID : report.label).font(.headline)
                Spacer()
                Text(verbatim: report.mode.rawValue).font(.caption).foregroundStyle(.secondary)
            }
            Text(verbatim: summary).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private var summary: String {
        var parts = [
            report.createdAt.formatted(date: .abbreviated, time: .shortened),
            "\(report.capture.shotsTaken) shots",
            "capture \(report.capture.outcome.rawValue)",
        ]
        if let reduced = report.reconstructions.last(where: { $0.outcome == .completed }),
           let finished = reduced.finishedT {
            parts.append("\(reduced.level) \(LabMath.clock(finished - reduced.requestedT))")
        } else if let last = report.reconstructions.last {
            parts.append("\(last.level) \(last.outcome.rawValue)")
        }
        return parts.joined(separator: " · ")
    }
}

/// A label and a value, both verbatim.
struct LabRow: View {
    let title: String
    let value: String

    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        LabeledContent {
            Text(verbatim: value).monospacedDigit().textSelection(.enabled)
        } label: {
            Text(verbatim: title)
        }
    }
}
