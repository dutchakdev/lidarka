import Foundation
import ScanCore
import Observation
import SwiftUI

#if !targetEnvironment(simulator)
// ObjectCaptureSession, ObjectCaptureView and ObjectCapturePointCloudView live in the RealityKit ×
// SwiftUI cross-import overlay: this file imports both (docs/spikes/s1-object-capture.md).
import RealityKit

/// `ObjectCaptureSession` behind `CaptureSessionDriving`. Device only: the Simulator has no
/// Object Capture.
@MainActor
final class ObjectCaptureDriver: CaptureSessionDriving {
    private let session = ObjectCaptureSession()
    private var observers: [Task<Void, Never>] = []
    private var lastTracking: Bool?
    private var isObserving = false

    /// `ObjectCaptureSession.isSupported`: LiDAR and an A14 or newer.
    static var isSupported: Bool { ObjectCaptureSession.isSupported }

    var maximumShots: Int { session.maximumNumberOfInputImages }

    var isAutoCaptureEnabled: Bool {
        get { session.isAutoCaptureEnabled }
        set { session.isAutoCaptureEnabled = newValue }
    }

    func start(imagesDirectory: URL, checkpointDirectory: URL) -> AsyncStream<CaptureSessionEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: CaptureSessionEvent.self)
        let session = self.session
        isObserving = true
        observers = [
            Task {
                for await state in session.stateUpdates {
                    continuation.yield(.state(Self.state(state)))
                }
            },
            Task {
                for await feedback in session.feedbackUpdates {
                    continuation.yield(.feedback(
                        Set(feedback.compactMap { Self.issue($0) }), notFlippable: feedback.contains(.objectNotFlippable)))
                }
            },
            Task {
                for await shots in session.numberOfShotsTakenUpdates {
                    continuation.yield(.shots(shots))
                }
            },
            Task {
                for await completed in session.userCompletedScanPassUpdates {
                    continuation.yield(.passCompleted(completed))
                }
            },
            Task {
                for await canRequest in session.canRequestImageCaptureUpdates {
                    continuation.yield(.canRequestImageCapture(canRequest))
                }
            },
        ]
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.stopObserving() }
        }
        // `cameraTrackingUpdates` cannot be iterated in Swift 6 (`Tracking` is not `Sendable`):
        // observe the property instead.
        observeTracking(continuation)

        var configuration = ObjectCaptureSession.Configuration()
        configuration.checkpointDirectory = checkpointDirectory
        // On-device reconstruction uses at most `maximumNumberOfInputImages`; the Mac companion
        // (over-capture) comes later.
        configuration.isOverCaptureEnabled = false
        // The flow plays its own haptics (brief §10.8, the «shot haptics» setting).
        session.shouldPlayHaptics = false
        session.start(imagesDirectory: imagesDirectory, configuration: configuration)
        return stream
    }

    func startDetecting() -> Bool { session.startDetecting() }
    func resetDetection() { session.resetDetection() }
    func startCapturing() { session.startCapturing() }
    func beginNewScanPass() { session.beginNewScanPass() }
    func beginNewScanPassAfterFlip() { session.beginNewScanPassAfterFlip() }
    func requestImageCapture() { session.requestImageCapture() }
    func pause() { session.pause() }
    func resume() { session.resume() }
    func finish() { session.finish() }
    func cancel() { session.cancel() }

    func cameraView(hidesReticle: Bool) -> AnyView {
        AnyView(ObjectCaptureView(session: session).hideObjectReticle(hidesReticle))
    }

    func pointCloudView() -> AnyView? {
        switch session.state {
        case .ready, .detecting, .capturing: AnyView(ObjectCapturePointCloudView(session: session))
        default: nil
        }
    }

    private func stopObserving() {
        isObserving = false
        observers.forEach { $0.cancel() }
        observers = []
    }

    private func observeTracking(_ continuation: AsyncStream<CaptureSessionEvent>.Continuation) {
        guard isObserving else { return }
        let isNormal = withObservationTracking {
            session.cameraTracking == .normal
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeTracking(continuation) }
        }
        if isNormal != lastTracking {
            lastTracking = isNormal
            continuation.yield(.tracking(isNormal: isNormal))
        }
    }

    nonisolated static func state(_ state: ObjectCaptureSession.CaptureState) -> CaptureSessionState {
        switch state {
        case .initializing: .initializing
        case .ready: .ready
        case .detecting: .detecting
        case .capturing: .capturing
        case .finishing: .finishing
        case .completed: .completed
        case .failed(let error): .failed(failure(error))
        @unknown default: .failed(.other(String(describing: state)))
        }
    }

    nonisolated static func failure(_ error: any Error) -> CaptureSessionFailure {
        guard let captureError = error as? ObjectCaptureSession.Error else {
            return .other(String(describing: error))
        }
        switch captureError {
        case .cancelled: return .cancelled
        case .directoryNotEmpty: return .directoryNotEmpty
        case .insufficientStorage(let bytes): return .insufficientStorage(requiredBytes: bytes)
        case .sensorFailed: return .sensorFailed
        case .trackingFailed: return .trackingFailed
        @unknown default: return .other(String(describing: captureError))
        }
    }

    /// `objectNotFlippable` is not a chip: it changes S10's recommendation.
    nonisolated static func issue(_ feedback: ObjectCaptureSession.Feedback) -> CaptureIssue? {
        switch feedback {
        case .environmentLowLight: .lowLight
        case .environmentTooDark: .tooDark
        case .movingTooFast: .movingTooFast
        case .objectNotDetected: .objectNotDetected
        case .objectTooClose: .tooClose
        case .objectTooFar: .tooFar
        case .outOfFieldOfView: .outOfFrame
        case .overCapturing: .shotLimitReached
        case .objectNotFlippable: nil
        @unknown default: nil
        }
    }
}
#endif

/// Whether this build and device can run Object Capture, and a driver for it.
enum ObjectCaptureAvailability {
    @MainActor
    static var isSupported: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        ObjectCaptureDriver.isSupported
        #endif
    }

    @MainActor
    static func makeDriver() -> (any CaptureSessionDriving)? {
        #if targetEnvironment(simulator)
        nil
        #else
        isSupported ? ObjectCaptureDriver() : nil
        #endif
    }
}
