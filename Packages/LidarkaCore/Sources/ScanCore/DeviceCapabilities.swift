/// What the device can do, read once at launch by the app (ARKit, RealityKit, RoomPlan, Metal)
/// and turned here into a tier and per-mode availability. Kept free of Apple frameworks so the
/// rules are tested on every platform.
public struct DeviceCapabilities: Equatable, Sendable {
    /// ARKit scene reconstruction (`.mesh`) is supported: the device has a LiDAR scanner.
    public var hasLiDAR: Bool
    /// `ObjectCaptureSession.isSupported`: LiDAR and an A14 or newer GPU.
    public var supportsObjectCapture: Bool
    /// `RoomCaptureSession.isSupported`.
    public var supportsRoomPlan: Bool
    /// `PhotogrammetrySession.isSupported`: photos can become a model here. Apple ties it to the
    /// same devices as Object Capture; asked separately, so the app follows if that changes.
    public var supportsPhotogrammetry: Bool
    /// RealityKit's native Gaussian splat rendering (iOS 27, Apple7 GPU family or newer).
    public var supportsNativeSplatRendering: Bool

    public init(
        hasLiDAR: Bool,
        supportsObjectCapture: Bool,
        supportsRoomPlan: Bool,
        supportsNativeSplatRendering: Bool,
        supportsPhotogrammetry: Bool? = nil
    ) {
        self.hasLiDAR = hasLiDAR
        self.supportsObjectCapture = supportsObjectCapture
        self.supportsRoomPlan = supportsRoomPlan
        self.supportsNativeSplatRendering = supportsNativeSplatRendering
        self.supportsPhotogrammetry = supportsPhotogrammetry ?? supportsObjectCapture
    }

    /// The device tier (product plan §5).
    public var tier: DeviceTier {
        guard hasLiDAR else { return .limited }
        return supportsObjectCapture ? .full : .lidar
    }

    /// Whether a capture mode can be used on this device, and how, in this release (`ReleaseScope`).
    public func availability(of mode: CaptureMode, in scope: ReleaseScope = .current) -> ModeAvailability {
        // Photos come from any camera: the device only has to reconstruct them.
        if mode == .photos { return supportsPhotogrammetry ? .available : .unavailable(.noPhotogrammetry) }
        guard hasLiDAR else { return .unavailable(.noLiDAR) }
        switch mode {
        case .photos:
            return .available
        case .quickLidar:
            return .available
        case .object, .area:
            if supportsObjectCapture { return .available }
            // Without Object Capture the photos and depth could still be captured here and
            // reconstructed on the user's Mac, once the Mac companion ships.
            return scope.macApp ? .captureOnly : .unavailable(.noObjectCapture)
        case .room:
            guard scope.roomMode else { return .unavailable(.notInRelease) }
            return supportsRoomPlan ? .available : .unavailable(.noRoomPlan)
        }
    }
}

/// Device tiers (product plan §5).
public enum DeviceTier: String, Codable, Sendable, CaseIterable {
    /// LiDAR and Object Capture (A14 or newer): every mode, processed on the device.
    case full
    /// LiDAR without Object Capture (iPad Pro 2020, A12Z): Quick LiDAR on the device; object and
    /// area captures reconstructed on a Mac once the Mac app ships (`ReleaseScope.macApp`).
    case lidar
    /// No LiDAR: library, viewer, import, export and AR only.
    case limited
}

public enum ModeAvailability: Equatable, Sendable {
    /// Capture and processing on the device.
    case available
    /// Capture on the device, processing on the user's Mac (only with `ReleaseScope.macApp`).
    case captureOnly
    case unavailable(UnavailableReason)

    public enum UnavailableReason: String, Equatable, Sendable {
        case noLiDAR = "no-lidar"
        case noRoomPlan = "no-roomplan"
        /// LiDAR without Object Capture (A12Z) while there is no Mac app to process its captures.
        case noObjectCapture = "no-object-capture"
        /// The device can't turn photos into a model (`PhotogrammetrySession`).
        case noPhotogrammetry = "no-photogrammetry"
        /// The mode is not in this release (`ReleaseScope`): it is never listed.
        case notInRelease = "not-in-release"
    }
}
