/// The modes the camera's switcher offers (S06). Only modes this build can capture and this device
/// can process are listed: no teasers for modes that arrive later (brief §4.6).
public enum CaptureModeMenu {
    /// Modes the capture flow implements, in switcher order (sheet 7: «Об'єкт · Швидкий LiDAR ·
    /// Ділянка»). Room comes later.
    public static let implemented: [CaptureMode] = [.object, .quickLidar, .area]

    /// The implemented modes this device captures and processes itself.
    public static func modes(for capabilities: DeviceCapabilities) -> [CaptureMode] {
        implemented.filter { capabilities.availability(of: $0) == .available }
    }

    /// The mode to open with: the one remembered from the last capture if it is offered, else the first.
    public static func initial(remembered: String?, in modes: [CaptureMode]) -> CaptureMode? {
        if let remembered, let mode = CaptureMode(rawValue: remembered), modes.contains(mode) {
            return mode
        }
        return modes.first
    }
}
