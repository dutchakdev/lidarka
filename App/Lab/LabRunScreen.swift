import QuickLook
import SwiftUI
import UIKit

/// One run: the capture's record, reconstruction at each detail level with progress and ETA,
/// the ruler check, Quick Look, and Copy report / Share / Delete.
struct LabRunScreen: View {
    @Bindable var run: LabRun
    let store: LabStore
    let support: LabSupport
    @State private var useCheckpoint = true
    @State private var ruler = ""
    @State private var preview: URL?
    @State private var confirmDelete = false
    @State private var copied = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    private var report: LabReport { run.report }

    var body: some View {
        List {
            captureSection
            reconstructSection
            attemptsSection
            rulerSection
            resourcesSection
            notesSection
            actionsSection
        }
        .navigationTitle(Text(verbatim: report.runID))
        .navigationBarTitleDisplayMode(.inline)
        .quickLookPreview($preview)
        .onAppear {
            if ruler.isEmpty, let mm = report.rulerMM { ruler = Self.format(mm) }
            // An interrupted capture never counted its images: count what is on disk now.
            if !run.isReconstructing { run.refreshDiskUsage() }
            run.save()
        }
        .onDisappear { run.save() }
        .onChange(of: scenePhase) { _, phase in
            // Q7: what a reconstruction does while the app is away.
            if run.isReconstructing {
                let fraction = run.report.runningAttempt.map { " at \(Int($0.fraction * 100)) %" } ?? ""
                run.log("scene", "\(String(describing: phase))\(fraction)")
            }
        }
        .confirmationDialog(
            Text(verbatim: "Delete this run and its images and models?"), isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                store.delete(run)
                dismiss()
            } label: { Text(verbatim: "Delete run") }
        }
    }

    // MARK: Sections

    private var captureSection: some View {
        Section {
            TextField(text: $run.report.label, prompt: Text(verbatim: "e.g. cup 10 cm")) {
                Text(verbatim: "Label")
            }
            .onSubmit { run.save() }
            LabRow("Mode", report.mode.rawValue)
            LabRow("Created", report.createdAt.formatted(date: .abbreviated, time: .standard))
            LabRow("Capture", report.capture.outcome.rawValue)
            LabRow("Shots", "\(report.capture.shotsTaken)" + (report.device.captureMaximumImages.map { " / \($0)" } ?? ""))
            LabRow("Passes", passesText)
            LabRow("Images on disk", "\(report.capture.imagesOnDisk) · \(LabMath.megabytes(report.capture.imagesBytes))")
            if let start = report.capture.startedT {
                LabRow("Capture time", LabMath.clock((report.capture.finishedT ?? run.now) - start))
            }
            if let error = report.capture.error {
                LabErrorText(error: error)
            }
            if let saveError = run.saveError {
                Text(verbatim: "report.json not saved: \(saveError)").font(.caption).foregroundStyle(.red)
            }
        } header: {
            Text(verbatim: "Capture")
        }
    }

    @ViewBuilder
    private var reconstructSection: some View {
        Section {
            if !support.canReconstruct {
                Text(verbatim: "Reconstruction runs on a device with Object Capture.").foregroundStyle(.secondary)
            } else if report.capture.imagesOnDisk == 0 && !run.isReconstructing {
                Text(verbatim: "No images to reconstruct.").foregroundStyle(.secondary)
            } else if run.isReconstructing {
                LabProgressView(run: run)
                Button(role: .destructive) { run.cancelReconstruction() } label: {
                    Text(verbatim: "Cancel reconstruction")
                }
            } else {
                Toggle(isOn: $useCheckpoint) { Text(verbatim: "Use the capture's checkpoint") }
                ForEach(support.levels) { level in
                    Button { run.reconstruct([level], useCheckpoint: useCheckpoint) } label: {
                        Text(verbatim: "Reconstruct · \(level.name)")
                    }
                }
                Button { run.reconstruct(support.levels, useCheckpoint: useCheckpoint) } label: {
                    Text(verbatim: "Reconstruct at every level").fontWeight(.semibold)
                }
            }
        } header: {
            Text(verbatim: "Reconstruct")
        } footer: {
            Text(verbatim: "The screen stays on while the lab works. Levels: \(support.levels.map { "\($0.name) (\($0.rawValue))" }.joined(separator: ", "))")
        }
    }

    @ViewBuilder
    private var attemptsSection: some View {
        if !report.reconstructions.isEmpty {
            Section {
                ForEach(report.reconstructions.reversed()) { attempt in
                    LabAttemptRow(attempt: attempt, rulerMM: report.rulerMM)
                    if let url = run.modelURL(attempt) {
                        Button { preview = url } label: {
                            Label { Text(verbatim: "Quick Look · \(attempt.level) #\(attempt.id)") } icon: {
                                Image(systemName: "cube")
                            }
                        }
                    }
                }
            } header: {
                Text(verbatim: "Attempts")
            }
        }
    }

    private var rulerSection: some View {
        Section {
            TextField(text: $ruler, prompt: Text(verbatim: "largest dimension")) {
                Text(verbatim: "Ruler size, mm")
            }
            .keyboardType(.decimalPad)
            .onChange(of: ruler) { _, text in
                run.report.rulerMM = LabMath.millimetres(from: text)
                run.save(throttled: true)
            }
            ForEach(report.reconstructions.filter { $0.output?.largestMM != nil }) { attempt in
                if let ruler = report.rulerMM, let model = attempt.output?.largestMM,
                   let check = ScaleCheck(rulerMM: ruler, modelMM: model) {
                    LabRow(
                        "\(attempt.level) #\(attempt.id)",
                        "\(Self.format(check.modelMM)) mm · \(Self.signed(check.errorMM)) mm · \(Self.signed(check.errorPercent)) %")
                }
            }
        } header: {
            Text(verbatim: "Scale")
        } footer: {
            Text(verbatim: "Measure the object's largest dimension with a ruler; the error is the model's largest side minus it.")
        }
    }

    @ViewBuilder
    private var resourcesSection: some View {
        if let summary = report.finalized(at: run.now).resources {
            Section {
                if let peak = summary.peakFootprintMB { LabRow("Peak memory", "\(Self.format(peak)) MB") }
                if let available = summary.minAvailableMB { LabRow("Least headroom", "\(Self.format(available)) MB") }
                if let thermal = summary.maxThermal { LabRow("Hottest", thermal) }
                if let start = summary.batteryStartPercent, let end = summary.batteryEndPercent {
                    LabRow("Battery", "\(Self.format(start)) % → \(Self.format(end)) %")
                }
                LabRow("Samples", "\(summary.samples)")
            } header: {
                Text(verbatim: "Resources")
            }
        }
    }

    private var notesSection: some View {
        Section {
            TextField(text: $run.report.notes, prompt: Text(verbatim: "lighting, surface, what went wrong"), axis: .vertical) {
                Text(verbatim: "Notes")
            }
            .lineLimit(2...6)
        } header: {
            Text(verbatim: "Notes")
        }
    }

    private var actionsSection: some View {
        Section {
            Button {
                run.save()
                UIPasteboard.general.string = run.clipboardReport()
                copied = true
            } label: {
                Label { Text(verbatim: copied ? "Copied" : "Copy report") } icon: { Image(systemName: "doc.on.doc") }
            }
            ShareLink(items: run.shareItems) {
                Label { Text(verbatim: "Share models and report.json") } icon: { Image(systemName: "square.and.arrow.up") }
            }
            Button(role: .destructive) { confirmDelete = true } label: {
                Label { Text(verbatim: "Delete run") } icon: { Image(systemName: "trash") }
            }
            .disabled(run.isReconstructing)
        }
    }

    // MARK: Formatting

    private var passesText: String {
        let passes = report.capture.passes
        guard !passes.isEmpty else { return "0" }
        return passes.map { pass in
            let shots = (pass.shotsAtEnd ?? report.capture.shotsTaken) - pass.shotsAtStart
            return "\(pass.index)\(pass.flipped ? "f" : ""):\(shots)\(pass.completedT == nil ? "" : "✓")"
        }.joined(separator: " ")
    }

    static func format(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(LabMath.round(value, places: 1))
    }

    static func signed(_ value: Double) -> String {
        (value > 0 ? "+" : "") + format(value)
    }
}

/// The running attempt: level, stage, progress, ETA and elapsed time.
struct LabProgressView: View {
    let run: LabRun

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            if let attempt = run.report.runningAttempt {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: "#\(attempt.id) \(attempt.level) · \(attempt.stages.last?.stage ?? (attempt.inputCompleteT == nil ? "ingesting images" : "starting"))")
                        .font(.headline)
                    ProgressView(value: attempt.fraction)
                    Text(verbatim: progressLine(attempt)).font(.caption).monospacedDigit()
                }
            } else {
                ProgressView()
            }
        }
    }

    private func progressLine(_ attempt: ReconstructionAttempt) -> String {
        var parts = ["\(Int(attempt.fraction * 100)) %", "elapsed \(LabMath.clock(run.now - attempt.requestedT))"]
        if let eta = attempt.etaSeconds { parts.append("ETA \(LabMath.clock(eta))") }
        return parts.joined(separator: " · ")
    }
}

/// An attempt's outcome and what it produced.
struct LabAttemptRow: View {
    let attempt: ReconstructionAttempt
    let rulerMM: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: "#\(attempt.id) \(attempt.level)").font(.headline)
                Spacer()
                Text(verbatim: attempt.outcome.rawValue)
                    .font(.caption)
                    .foregroundStyle(attempt.outcome == .completed ? Color.green : Color.secondary)
            }
            ForEach(lines, id: \.self) { line in
                Text(verbatim: line).font(.caption).monospacedDigit()
            }
            if let error = attempt.error {
                LabErrorText(error: error)
            }
        }
        .textSelection(.enabled)
    }

    private var lines: [String] {
        var lines: [String] = []
        var timing: [String] = []
        if let finished = attempt.finishedT { timing.append("total \(LabMath.clock(finished - attempt.requestedT))") }
        if let input = attempt.inputCompleteT { timing.append("ingest \(LabMath.clock(input - attempt.requestedT))") }
        if let firstETA = attempt.progress.first(where: { $0.etaSeconds != nil })?.etaSeconds {
            timing.append("first ETA \(LabMath.clock(firstETA))")
        }
        timing.append("\(attempt.imagesOnDisk) images")
        timing.append(attempt.configuration.checkpoint ? "checkpoint" : "no checkpoint")
        lines.append(timing.joined(separator: " · "))
        if let output = attempt.output {
            var model = [LabMath.megabytes(output.fileBytes)]
            if let triangles = output.triangles { model.append("\(triangles) triangles") }
            if let extents = output.extentsMM {
                model.append(extents.map { LabRunScreen.format($0) }.joined(separator: " × ") + " mm")
            }
            lines.append(model.joined(separator: " · "))
            if !output.textures.isEmpty {
                let textures = output.textures.map { texture in
                    let size = texture.width.flatMap { w in texture.height.map { "\(w)×\($0)" } } ?? "?"
                    return "\(size) \(texture.format)"
                }
                lines.append("textures: " + textures.joined(separator: ", "))
            }
            lines.append(contentsOf: output.inspectionErrors)
        }
        let warnings = attempt.warnings
        var flags: [String] = []
        if warnings.invalidSamples > 0 { flags.append("\(warnings.invalidSamples) invalid samples") }
        if warnings.skippedSamples > 0 { flags.append("\(warnings.skippedSamples) skipped samples") }
        if warnings.automaticDownsampling { flags.append("downsampled") }
        if warnings.stitchingIncomplete { flags.append("stitching incomplete") }
        if !flags.isEmpty { lines.append(flags.joined(separator: " · ")) }
        return lines
    }
}

/// An error as it was reported, verbatim.
struct LabErrorText: View {
    let error: LabError

    var body: some View {
        Text(verbatim: "\(error.context): \(error.description)\n\(error.domain) \(error.code) · \(error.localizedDescription)")
            .font(.caption)
            .foregroundStyle(.red)
            .textSelection(.enabled)
    }
}
