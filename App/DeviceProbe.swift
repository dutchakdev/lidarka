import ARKit
import Metal
import ScanCore
import UIKit

#if canImport(RoomPlan) && !targetEnvironment(simulator)
import RoomPlan
#endif
#if !targetEnvironment(simulator)
// ObjectCaptureSession lives in the RealityKit × SwiftUI cross-import overlay
// (_RealityKit_SwiftUI): it is visible only where both modules are imported.
import RealityKit
import SwiftUI
#endif

/// Reads what this device can do from the system frameworks, once, on the main actor.
/// The rules that turn it into a tier live in ScanCore (tested on every platform).
struct DeviceProbe: Equatable, Sendable {
    /// The hardware model identifier, e.g. `iPhone19,2`.
    var model: String
    var systemVersion: String
    var capabilities: DeviceCapabilities

    @MainActor
    static func current() -> DeviceProbe {
        DeviceProbe(
            model: modelIdentifier(),
            systemVersion: UIDevice.current.systemVersion,
            capabilities: DeviceCapabilities(
                hasLiDAR: ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh),
                supportsObjectCapture: objectCaptureSupported(),
                supportsRoomPlan: roomPlanSupported(),
                supportsNativeSplatRendering: nativeSplatRenderingSupported(),
                supportsPhotogrammetry: photogrammetrySupported()
            )
        )
    }

    @MainActor
    private static func objectCaptureSupported() -> Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return ObjectCaptureSession.isSupported
        #endif
    }

    /// Photos can become a model here («Із фото»). Asked apart from Object Capture: Apple names the same
    /// devices for both today.
    @MainActor
    private static func photogrammetrySupported() -> Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return PhotogrammetrySession.isSupported
        #endif
    }

    private static func roomPlanSupported() -> Bool {
        #if canImport(RoomPlan) && !targetEnvironment(simulator)
        return RoomCaptureSession.isSupported
        #else
        return false
        #endif
    }

    /// RealityKit renders Gaussian splats natively from iOS 27 on Apple7-family GPUs (A14+).
    private static func nativeSplatRenderingSupported() -> Bool {
        guard #available(iOS 27, *) else { return false }
        return MTLCreateSystemDefaultDevice()?.supportsFamily(.apple7) ?? false
    }

    /// `hw.machine` (through `uname`), e.g. `iPhone19,2`; the Simulator's simulated model. Any thread.
    static func modelIdentifier() -> String {
        #if targetEnvironment(simulator)
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated
        }
        #endif
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
