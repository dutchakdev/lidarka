import SwiftUI

#if !targetEnvironment(simulator)
// ObjectCaptureSession and ObjectCaptureView live in the RealityKit × SwiftUI cross-import
// overlay: this file imports both.
import RealityKit

/// Drives one `ObjectCaptureSession` for a run and writes everything it reports to the run's
/// journal: states, feedback, tracking, shots and passes (Q1).
@MainActor @Observable
final class LabCaptureController {
    let run: LabRun
    let session = ObjectCaptureSession()
    private(set) var failure: String?
    private(set) var isFinished = false
    @ObservationIgnored private var observers: [Task<Void, Never>] = []

    init(run: LabRun) {
        self.run = run
    }

    var mode: LabCaptureMode { run.report.mode }

    func start() {
        guard observers.isEmpty, !isFinished else { return }
        observe()
        var configuration = ObjectCaptureSession.Configuration()
        if run.report.capture.configuration.checkpoint {
            configuration.checkpointDirectory = run.checkpointDirectory
        }
        configuration.isOverCaptureEnabled = run.report.capture.configuration.overCapture
        run.captureWillStart(maximumImages: session.maximumNumberOfInputImages)
        session.start(imagesDirectory: run.imagesDirectory, configuration: configuration)
    }

    /// Object mode: find the object and show its box.
    func detect() {
        let accepted = session.startDetecting()
        run.log("action", "startDetecting() -> \(accepted)")
    }

    /// From `.detecting` (object) or straight from `.ready` (area: no box).
    func startCapturing() {
        run.log("action", "startCapturing()")
        session.startCapturing()
    }

    func resetDetection() {
        let accepted = session.resetDetection()
        run.log("action", "resetDetection() -> \(accepted)")
    }

    func newPass(flipped: Bool) {
        run.captureBeginPass(flipped: flipped)
        if flipped {
            session.beginNewScanPassAfterFlip()
        } else {
            session.beginNewScanPass()
        }
    }

    func finish() {
        run.log("action", "finish()")
        session.finish()
    }

    func cancel() {
        run.log("action", "cancel()")
        session.cancel()
    }

    /// `cameraTracking` changed (observed by the screen).
    func trackingChanged() {
        run.captureTracking(String(describing: session.cameraTracking))
    }

    /// The screen went away: a session still running is cancelled.
    func tearDown() {
        if !isFinished {
            session.cancel()
        }
        observers.forEach { $0.cancel() }
        observers = []
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func observe() {
        let session = self.session
        observers = [
            Task { [weak self] in
                for await state in session.stateUpdates { self?.handle(state) }
            },
            Task { [weak self] in
                for await feedback in session.feedbackUpdates {
                    self?.run.captureFeedback(feedback.map(LabCaptureController.feedbackName).sorted())
                }
            },
            // `cameraTrackingUpdates` cannot be iterated in Swift 6: `Tracking` is not `Sendable`.
            // The screen reports tracking changes instead (`trackingChanged`).
            Task { [weak self] in
                for await shots in session.numberOfShotsTakenUpdates { self?.run.captureShots(shots) }
            },
            Task { [weak self] in
                for await completed in session.userCompletedScanPassUpdates where completed {
                    self?.run.capturePassCompleted()
                }
            },
        ]
    }

    private func handle(_ state: ObjectCaptureSession.CaptureState) {
        run.captureState(Self.stateName(state))
        switch state {
        case .ready:
            run.report.device.captureMaximumImages = session.maximumNumberOfInputImages
        case .completed:
            run.captureDidEnd(.completed)
            isFinished = true
        case .failed(let error):
            if let captureError = error as? ObjectCaptureSession.Error, case .cancelled = captureError {
                run.captureDidEnd(.cancelled)
            } else {
                let record = LabError(error, t: 0, context: "capture")
                failure = "\(record.description)\n\(record.domain) \(record.code): \(record.localizedDescription)"
                run.captureDidEnd(.failed, error: record)
            }
            isFinished = true
        default:
            break
        }
    }

    static func stateName(_ state: ObjectCaptureSession.CaptureState) -> String {
        switch state {
        case .initializing: "initializing"
        case .ready: "ready"
        case .detecting: "detecting"
        case .capturing: "capturing"
        case .finishing: "finishing"
        case .completed: "completed"
        case .failed: "failed"
        @unknown default: String(describing: state)
        }
    }

    static func feedbackName(_ feedback: ObjectCaptureSession.Feedback) -> String {
        switch feedback {
        case .environmentLowLight: "environmentLowLight"
        case .environmentTooDark: "environmentTooDark"
        case .movingTooFast: "movingTooFast"
        case .objectNotDetected: "objectNotDetected"
        case .objectNotFlippable: "objectNotFlippable"
        case .objectTooClose: "objectTooClose"
        case .objectTooFar: "objectTooFar"
        case .outOfFieldOfView: "outOfFieldOfView"
        case .overCapturing: "overCapturing"
        @unknown default: String(describing: feedback)
        }
    }
}

/// Full screen: `ObjectCaptureView` and a minimal overlay with the session's state, feedback,
/// shot count and the buttons the state allows.
struct LabCaptureScreen: View {
    let run: LabRun
    let onClose: () -> Void
    @State private var controller: LabCaptureController?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            if let controller, !controller.isFinished {
                ObjectCaptureView(session: controller.session)
                    .hideObjectReticle(controller.mode == .area)
                    .ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
            }
            if let controller {
                overlay(controller)
            }
        }
        .statusBarHidden()
        .onAppear {
            guard controller == nil else { return }
            UIApplication.shared.isIdleTimerDisabled = true
            let controller = LabCaptureController(run: run)
            self.controller = controller
            controller.start()
        }
        .onDisappear { controller?.tearDown() }
        .onChange(of: scenePhase) { _, phase in run.log("scene", String(describing: phase)) }
        .onChange(of: controller?.session.cameraTracking) { _, _ in controller?.trackingChanged() }
        .onChange(of: controller?.isFinished) { _, finished in
            // Completed and cancelled captures close on their own; a failure stays to be read.
            if finished == true, controller?.failure == nil { onClose() }
        }
    }

    private func overlay(_ controller: LabCaptureController) -> some View {
        let session = controller.session
        return VStack(spacing: 12) {
            HStack(alignment: .top) {
                if !controller.isFinished {
                    Button(role: .cancel) { controller.cancel() } label: { Text(verbatim: "Cancel") }
                        .buttonStyle(.bordered)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: "\(controller.mode.rawValue) · \(LabCaptureController.stateName(session.state))")
                        .font(.headline)
                    Text(verbatim: "\(session.numberOfShotsTaken) / \(session.maximumNumberOfInputImages) shots")
                        .monospacedDigit()
                    if let pass = run.report.capture.passes.last {
                        Text(verbatim: "pass \(pass.index)\(pass.flipped ? ", flipped" : "")\(session.userCompletedScanPass ? ", complete" : "")")
                    }
                    if session.cameraTracking != .normal {
                        Text(verbatim: "tracking: \(String(describing: session.cameraTracking))")
                    }
                }
                .font(.caption)
                .padding(8)
                .background(.ultraThinMaterial, in: .rect(cornerRadius: 8))
            }
            Spacer()
            if !session.feedback.isEmpty {
                Text(verbatim: session.feedback.map(LabCaptureController.feedbackName).sorted().joined(separator: "\n"))
                    .font(.callout)
                    .padding(8)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 8))
            }
            controls(controller)
        }
        .padding()
    }

    @ViewBuilder
    private func controls(_ controller: LabCaptureController) -> some View {
        let session = controller.session
        switch session.state {
        case .ready:
            if controller.mode == .object {
                action("Continue") { controller.detect() }
            } else {
                action("Start capture") { controller.startCapturing() }
            }
        case .detecting:
            HStack {
                action("Reset box") { controller.resetDetection() }
                action("Start capture") { controller.startCapturing() }
            }
        case .capturing:
            VStack(spacing: 8) {
                if controller.mode == .object, session.userCompletedScanPass {
                    HStack {
                        action("New pass, flipped") { controller.newPass(flipped: true) }
                        action("New pass") { controller.newPass(flipped: false) }
                    }
                }
                action("Finish") { controller.finish() }
            }
        case .finishing:
            ProgressView { Text(verbatim: "Saving…") }
                .padding()
                .background(.ultraThinMaterial, in: .rect(cornerRadius: 8))
        case .failed:
            VStack(spacing: 8) {
                Text(verbatim: controller.failure ?? "The capture ended.")
                    .font(.callout)
                    .textSelection(.enabled)
                action("Close") { onClose() }
            }
            .padding()
            .background(.ultraThinMaterial, in: .rect(cornerRadius: 8))
        case .completed:
            action("Close") { onClose() }
        default:
            ProgressView()
        }
    }

    private func action(_ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Text(verbatim: title).frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
    }
}

#else

/// The Simulator has no camera or LiDAR: there is nothing to capture.
struct LabCaptureScreen: View {
    let run: LabRun
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label { Text(verbatim: "Object Capture is not supported on this device") } icon: {
                    Image(systemName: "camera.metering.unknown")
                }
            } description: {
                Text(verbatim: LabSupport.simulator.reason ?? "")
            }
            .toolbar {
                Button { onClose() } label: { Text(verbatim: "Close") }
            }
        }
    }
}

#endif
