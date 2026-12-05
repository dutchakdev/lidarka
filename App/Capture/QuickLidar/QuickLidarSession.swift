import CoreVideo
import Foundation
import FusionCore
import os
import SwiftUI

/// How well ARKit tracks the camera.
enum QuickLidarTracking: Equatable, Sendable {
    case normal
    /// Limited (too fast, too few features, relocalizing): frames are not fused.
    case limited
    case notAvailable
}

/// A pixel buffer handed across threads; ARKit's buffers are not `Sendable`, but the one reader at a
/// time (the fusion queue, then the encoder) never writes it.
struct SendablePixelBuffer: @unchecked Sendable {
    let buffer: CVPixelBuffer
}

/// One camera frame, its depth already copied out of ARKit's buffers.
struct QuickLidarFrame: Sendable {
    /// World pose (ARKit world: gravity up, metres), depth at depth resolution, ARKit confidence.
    var depth: DepthFrame
    /// The colour camera (`capturedImage`'s resolution).
    var colorIntrinsics: CameraIntrinsics
    var tracking: QuickLidarTracking
    /// `capturedImage`, for a keyframe; dropped as soon as the frame is handled.
    var image: SendablePixelBuffer?
    /// ARKit's reason when tracking is limited (`excessive_motion`, `relocalizing`…), for the logs.
    var trackingReason: String? = nil
}

/// What the camera session says besides frames.
enum QuickLidarSessionEvent: Equatable, Sendable {
    /// Another app took the camera, or the app went to the background.
    case interrupted
    case interruptionEnded
    case failed(String)
}

/// The camera behind S12: ARKit with scene depth on a device, a script in the tests. Frames arrive
/// on a background queue; everything else on the main actor.
@MainActor
protocol QuickLidarSessionDriving: AnyObject {
    /// Starts the camera. `frames` is called on the session's queue, `events` on the main actor.
    func start(frames: @escaping @Sendable (QuickLidarFrame) -> Void, events: @escaping @MainActor (QuickLidarSessionEvent) -> Void)
    func pause()
    func resume()
    func stop()
    /// The camera feed with the live mesh over it.
    func cameraView(preview: QuickLidarPreview?) -> AnyView
}

/// Memory the process may still allocate before the system ends it (`os_proc_available_memory`).
enum QuickLidarMemory {
    static func available() -> UInt64? {
        let bytes = os_proc_available_memory()
        return bytes > 0 ? UInt64(bytes) : nil
    }
}

/// Whether this device runs Quick LiDAR: ARKit scene depth (a LiDAR scanner) and Metal. Never in
/// the Simulator.
enum QuickLidarAvailability {
    static var isSupported: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        ARKitLidarSession.isSupported
        #endif
    }

    @MainActor
    static func makeSession() -> (any QuickLidarSessionDriving)? {
        #if targetEnvironment(simulator)
        nil
        #else
        ARKitLidarSession.isSupported ? ARKitLidarSession() : nil
        #endif
    }
}
