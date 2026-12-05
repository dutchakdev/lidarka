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
    /// RealityKit's native Gaussian splat rendering (iOS 27, Apple7 GPU family or newer).
    public var supportsNativeSplatRendering: Bool

    public init(
        hasLiDAR: Bool,
        supportsObjectCapture: Bool,
        supportsRoomPlan: Bool,
        supportsNativeSplatRendering: Bool
    ) {
        self.hasLiDAR = hasLiDAR
        self.supportsObjectCapture = supportsObjectCapture
        self.supportsRoomPlan = supportsRoomPlan
        self.supportsNativeSplatRendering = supportsNativeSplatRendering
    }

    /// The device tier (product plan §5).
    public var tier: DeviceTier {
        guard hasLiDAR else { return .limited }
        return supportsObjectCapture ? .full : .lidar
    }

    /// Whether a capture mode can be used on this device, and how.
    public func availability(of mode: CaptureMode) -> ModeAvailability {
        guard hasLiDAR else { return .unavailable(.noLiDAR) }
        switch mode {
        case .quickLidar:
            return .available
        case .object, .area:
            // Without Object Capture the photos and depth are still captured here and
            // reconstructed on the user's Mac (Mac companion).
            return supportsObjectCapture ? .available : .captureOnly
        case .room:
            return supportsRoomPlan ? .available : .unavailable(.noRoomPlan)
        }
    }
}

/// Device tiers (product plan §5).
public enum DeviceTier: String, Codable, Sendable, CaseIterable {
    /// LiDAR and Object Capture (A14 or newer): every mode, processed on the device.
    case full
    /// LiDAR without Object Capture (iPad Pro 2020, A12Z): Quick LiDAR on the device,
    /// object and area captures reconstructed on a Mac.
    case lidar
    /// No LiDAR: library, viewer, import, export and AR only.
    case limited
}

public enum ModeAvailability: Equatable, Sendable {
    /// Capture and processing on the device.
    case available
    /// Capture on the device, processing on the user's Mac.
    case captureOnly
    case unavailable(UnavailableReason)

    public enum UnavailableReason: String, Equatable, Sendable {
        case noLiDAR = "no-lidar"
        case noRoomPlan = "no-roomplan"
    }
}
