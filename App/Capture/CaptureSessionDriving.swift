import Foundation
import ScanCore
import SwiftUI

/// The session's state, mirrored from `ObjectCaptureSession.CaptureState` so the flow runs (and is
/// tested) without RealityKit: the Simulator has no Object Capture.
enum CaptureSessionState: Equatable, Sendable {
    case initializing
    case ready
    case detecting
    case capturing
    case finishing
    case completed
    case failed(CaptureSessionFailure)
}

/// `ObjectCaptureSession.Error`, plus anything else verbatim.
enum CaptureSessionFailure: Equatable, Sendable {
    case cancelled
    case insufficientStorage(requiredBytes: Int64)
    case sensorFailed
    case trackingFailed
    case directoryNotEmpty
    case other(String)

    /// The stable description written to `ScanManifest.failure.message`.
    var message: String {
        switch self {
        case .cancelled: "cancelled"
        case .insufficientStorage(let bytes): "insufficientStorage(requiredBytes: \(bytes))"
        case .sensorFailed: "sensorFailed"
        case .trackingFailed: "trackingFailed"
        case .directoryNotEmpty: "directoryNotEmpty"
        case .other(let description): description
        }
    }
}

/// What the session reports, in order, on the main actor.
enum CaptureSessionEvent: Equatable, Sendable {
    case state(CaptureSessionState)
    /// The session's feedback mapped to issues; `notFlippable` is `objectNotFlippable`, which is
    /// about the next pass rather than the frame on screen.
    case feedback(Set<CaptureIssue>, notFlippable: Bool)
    case shots(Int)
    /// `userCompletedScanPass`.
    case passCompleted(Bool)
    /// `canRequestImageCapture` (manual shots).
    case canRequestImageCapture(Bool)
    /// `cameraTracking == .normal`.
    case tracking(isNormal: Bool)
}

/// One capture session: `ObjectCaptureSession` on a device (`ObjectCaptureDriver`), a fake in tests.
/// Calls mirror the session's; see docs/dev/capture.md for when each is valid.
@MainActor
protocol CaptureSessionDriving: AnyObject {
    /// `maximumNumberOfInputImages`: the session stops shooting there (over-capture is off).
    var maximumShots: Int { get }
    /// `isAutoCaptureEnabled` (iOS 18): off means only `requestImageCapture()` takes shots.
    var isAutoCaptureEnabled: Bool { get set }

    /// Starts the session writing into the bundle's folders and returns its events. Once per driver.
    func start(imagesDirectory: URL, checkpointDirectory: URL) -> AsyncStream<CaptureSessionEvent>
    /// Object mode: find the object and show the box. False when no surface is under the reticle.
    func startDetecting() -> Bool
    func resetDetection()
    /// From `.detecting` (object) or straight from `.ready` (area, freeform).
    func startCapturing()
    /// Same box, another height (object mode only).
    func beginNewScanPass()
    /// The object was flipped: back to `.ready` for a new box (object mode only).
    func beginNewScanPassAfterFlip()
    func requestImageCapture()
    /// While the camera view is not on screen (tips, pause, review, between passes).
    func pause()
    func resume()
    func finish()
    func cancel()

    /// The live camera with Object Capture's own guidance (`ObjectCaptureView`).
    func cameraView(hidesReticle: Bool) -> AnyView
    /// The point cloud for the review (`ObjectCapturePointCloudView`), while the session lives.
    func pointCloudView() -> AnyView?
}
