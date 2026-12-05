import Foundation

/// What a reconstruction attempt reports, free of RealityKit types: the device code turns each
/// `PhotogrammetrySession.Output` into one of these, and `LabReport.apply(_:attempt:t:)` records it.
enum ReconstructionEvent: Equatable, Sendable {
    case inputComplete
    case progress(fraction: Double)
    case progressInfo(stage: String?, etaSeconds: Double?)
    case invalidSample(id: Int, reason: String)
    case skippedSample(id: Int)
    case automaticDownsampling
    case stitchingIncomplete
    /// `requestComplete` with a model file, its path relative to the run directory.
    case modelReady(file: String)
    /// `requestError`.
    case requestFailed(LabError)
    /// The session's initializer or `process(requests:)` threw.
    case rejected(LabError)
    /// The output stream threw.
    case streamFailed(LabError)
    case cancelled
    /// `processingComplete`.
    case processingComplete
    /// An output this build does not know, as the runtime prints it.
    case other(String)
}

// MARK: - Capture

extension LabReport {
    mutating func log(_ kind: String, _ value: String, t: Double) {
        events.append(LabEvent(t: LabMath.round(t), kind: kind, value: value))
    }

    mutating func record(_ error: LabError, t: Double) {
        var error = error
        error.t = LabMath.round(t)
        errors.append(error)
    }

    mutating func startCapture(t: Double) {
        capture.outcome = .running
        capture.startedT = LabMath.round(t)
        log("action", "capture started", t: t)
    }

    /// A new `ObjectCaptureSession.CaptureState`; the first `capturing` opens pass 1.
    mutating func recordCaptureState(_ state: String, t: Double) {
        log("state", state, t: t)
        if state == "capturing", capture.passes.isEmpty {
            capture.passes.append(ScanPass(
                index: 1, flipped: false, startedT: LabMath.round(t), shotsAtStart: capture.shotsTaken))
        }
    }

    mutating func recordShots(_ shots: Int) {
        capture.shotsTaken = shots
    }

    /// `userCompletedScanPass` turned true: the current pass is complete (once).
    mutating func completePass(t: Double) {
        guard let last = capture.passes.indices.last, capture.passes[last].completedT == nil else { return }
        capture.passes[last].completedT = LabMath.round(t)
        capture.passes[last].shotsAtEnd = capture.shotsTaken
        log("pass", "pass \(capture.passes[last].index) complete, \(capture.shotsTaken) shots", t: t)
    }

    /// `beginNewScanPass()` or `beginNewScanPassAfterFlip()`.
    mutating func beginPass(flipped: Bool, t: Double) {
        closeLastPass()
        let index = (capture.passes.last?.index ?? 0) + 1
        capture.passes.append(ScanPass(
            index: index, flipped: flipped, startedT: LabMath.round(t), shotsAtStart: capture.shotsTaken))
        log("pass", "pass \(index) started\(flipped ? ", flipped" : "")", t: t)
    }

    mutating func endCapture(_ outcome: LabOutcome, error: LabError? = nil, t: Double) {
        guard !capture.outcome.isFinished else { return }
        closeLastPass()
        capture.outcome = outcome
        capture.finishedT = LabMath.round(t)
        if let error {
            var stamped = error
            stamped.t = LabMath.round(t)
            capture.error = stamped
            errors.append(stamped)
        }
        log("action", "capture \(outcome.rawValue)", t: t)
    }

    private mutating func closeLastPass() {
        guard let last = capture.passes.indices.last, capture.passes[last].shotsAtEnd == nil else { return }
        capture.passes[last].shotsAtEnd = capture.shotsTaken
    }
}

// MARK: - Reconstruction

extension LabReport {
    /// Opens an attempt (running) and returns its id; the report is saved before the attempt
    /// starts, so an attempt that takes the process down is still on record.
    mutating func beginAttempt(level: String, rawValue: String, configuration: ReconstructionConfiguration,
                               t: Double) -> Int {
        let id = (reconstructions.map(\.id).max() ?? 0) + 1
        reconstructions.append(ReconstructionAttempt(
            id: id, level: level, levelRawValue: rawValue, configuration: configuration,
            imagesOnDisk: capture.imagesOnDisk, requestedT: LabMath.round(t)))
        log("reconstruction", "#\(id) \(level) requested", t: t)
        return id
    }

    /// Records one event of attempt `id`. Progress is throttled to a mark per 5 % or 10 s (and
    /// one for each new ETA after none); an attempt that already ended ignores everything but
    /// `processingComplete`.
    mutating func apply(_ event: ReconstructionEvent, attempt id: Int, t rawT: Double) {
        guard let index = reconstructions.firstIndex(where: { $0.id == id }) else { return }
        let t = LabMath.round(rawT)
        var attempt = reconstructions[index]
        defer { reconstructions[index] = attempt }
        let tag = "#\(id) \(attempt.level)"

        func finish(_ outcome: LabOutcome, _ error: LabError?) {
            guard attempt.outcome == .running else { return }
            attempt.outcome = outcome
            attempt.finishedT = t
            if let error {
                var stamped = error
                stamped.t = t
                attempt.error = stamped
                errors.append(stamped)
            }
            log("reconstruction", "\(tag) \(outcome.rawValue)", t: t)
        }

        switch event {
        case .inputComplete:
            attempt.inputCompleteT = t
            log("reconstruction", "\(tag) input complete", t: t)
        case .progress(let fraction):
            guard attempt.outcome == .running else { return }
            attempt.fraction = fraction
            let last = attempt.progress.last
            // 0.05 less a hair: fractions like 0.15 − 0.10 fall just short of 0.05 in binary.
            if last == nil || fraction - (last?.fraction ?? 0) >= 0.05 - 1e-9 || t - (last?.t ?? 0) >= 10 || fraction >= 1 {
                attempt.progress.append(ProgressMark(t: t, fraction: fraction, etaSeconds: attempt.etaSeconds))
            }
        case .progressInfo(let stage, let eta):
            guard attempt.outcome == .running else { return }
            let firstEstimate = eta != nil && attempt.etaSeconds == nil
            if let eta { attempt.etaSeconds = LabMath.round(eta, places: 0) }
            if let stage, attempt.stages.last?.stage != stage {
                attempt.stages.append(StageMark(t: t, stage: stage))
                attempt.progress.append(ProgressMark(t: t, fraction: attempt.fraction, etaSeconds: attempt.etaSeconds))
            } else if firstEstimate {
                attempt.progress.append(ProgressMark(t: t, fraction: attempt.fraction, etaSeconds: attempt.etaSeconds))
            }
        case .invalidSample(_, let reason):
            attempt.warnings.invalidSamples += 1
            if attempt.warnings.invalidReasons.count < 10, !attempt.warnings.invalidReasons.contains(reason) {
                attempt.warnings.invalidReasons.append(reason)
            }
        case .skippedSample:
            attempt.warnings.skippedSamples += 1
        case .automaticDownsampling:
            attempt.warnings.automaticDownsampling = true
            log("reconstruction", "\(tag) automatic downsampling", t: t)
        case .stitchingIncomplete:
            attempt.warnings.stitchingIncomplete = true
            log("reconstruction", "\(tag) stitching incomplete", t: t)
        case .modelReady(let file):
            attempt.output = ModelMetrics(file: file, fileBytes: 0)
            attempt.fraction = 1
            finish(.completed, nil)
        case .requestFailed(let error):
            finish(.failed, error)
        case .rejected(let error):
            finish(.rejected, error)
        case .streamFailed(let error):
            finish(.failed, error)
        case .cancelled:
            finish(.cancelled, nil)
        case .processingComplete:
            log("reconstruction", "\(tag) processing complete", t: t)
            finish(.failed, LabError(
                t: t, context: "reconstruction\(tag)", description: "processingComplete without a result",
                localizedDescription: "", domain: "lab", code: 0))
        case .other(let description):
            log("reconstruction", "\(tag) \(description)", t: t)
        }
    }

    /// The running attempt, if any.
    var runningAttempt: ReconstructionAttempt? {
        reconstructions.last { $0.outcome == .running }
    }
}
