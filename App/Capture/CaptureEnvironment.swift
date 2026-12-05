import AVFoundation
import ImageIO
import ScanCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Camera permission (S03): `AVCaptureDevice`'s status and prompt, replaceable in tests.
enum CameraAccess: Equatable, Sendable {
    case notDetermined
    /// Denied or restricted: only Settings can change it.
    case denied
    case authorized

    init(_ status: AVAuthorizationStatus) {
        switch status {
        case .authorized: self = .authorized
        case .notDetermined: self = .notDetermined
        case .denied, .restricted: self = .denied
        @unknown default: self = .denied
        }
    }
}

struct CameraPermission: Sendable {
    var status: @Sendable () -> CameraAccess
    /// The system prompt; true when granted.
    var request: @Sendable () async -> Bool

    static let live = CameraPermission(
        status: { CameraAccess(AVCaptureDevice.authorizationStatus(for: .video)) },
        request: { await AVCaptureDevice.requestAccess(for: .video) })
}

/// What the flow needs from the device; `live()` on a phone, fixed values in tests.
struct CaptureEnvironment {
    var capabilities: DeviceCapabilities
    var device: CaptureDevice
    /// Object Capture runs here (never in the Simulator).
    var isObjectCaptureSupported: Bool
    var camera: CameraPermission
    var makeDriver: @MainActor () -> (any CaptureSessionDriving)?
    /// Watch heat, battery, storage, calls and camera interruptions (off in tests).
    var monitorsDevice: Bool
    var announce: @MainActor (String, Bool) -> Void
    /// Quick LiDAR runs here: ARKit scene depth and Metal (never in the Simulator).
    var isQuickLidarSupported = false
    var makeQuickLidarSession: @MainActor () -> (any QuickLidarSessionDriving)? = { nil }

    /// The modes the switcher offers; none means the unsupported state. Object and Area need
    /// Object Capture, Quick LiDAR its own camera — on iPad Pro 2020 it is the only one.
    var modes: [CaptureMode] {
        CaptureModeMenu.modes(for: capabilities).filter { mode in
            mode == .quickLidar ? isQuickLidarSupported : isObjectCaptureSupported
        }
    }

    @MainActor
    static func live() -> CaptureEnvironment {
        let probe = DeviceProbe.current()
        return CaptureEnvironment(
            capabilities: probe.capabilities,
            device: CaptureDevice(model: probe.model, systemVersion: probe.systemVersion, tier: probe.capabilities.tier),
            isObjectCaptureSupported: ObjectCaptureAvailability.isSupported,
            camera: .live,
            makeDriver: { ObjectCaptureAvailability.makeDriver() },
            monitorsDevice: true,
            announce: { text, isImportant in CaptureAnnouncer.post(text, isImportant: isImportant) },
            isQuickLidarSupported: QuickLidarAvailability.isSupported,
            makeQuickLidarSession: { QuickLidarAvailability.makeSession() })
    }
}

/// VoiceOver announcements during capture (brief §11): problems, passes, progress by quarters.
enum CaptureAnnouncer {
    @MainActor
    static func post(_ text: String, isImportant: Bool) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        var announcement = AttributedString(text)
        if isImportant {
            announcement.accessibilitySpeechAnnouncementPriority = .high
        }
        AccessibilityNotification.Announcement(announcement).post()
    }
}

extension CaptureHaptic {
    /// Brief §10.8.
    var sensoryFeedback: SensoryFeedback {
        switch self {
        case .shot: .impact(weight: .light)
        case .passCompleted: .success
        case .warning: .warning
        case .error: .error
        case .selection: .selection
        }
    }
}

/// The library card's picture: a frame scaled to 512 px on its long side, JPEG (`thumbnail.jpg`).
enum CaptureThumbnail {
    static let maximumPixelSize = 512
    static let quality = 0.8

    /// Off the main actor; a frame that cannot be read leaves no thumbnail (it is optional).
    static func write(from image: URL, to destination: URL) async {
        await Task.detached(priority: .utility) {
            _ = CaptureThumbnail.make(from: image, to: destination)
        }.value
    }

    @discardableResult
    nonisolated static func make(from image: URL, to destination: URL, maximumPixelSize: Int = CaptureThumbnail.maximumPixelSize) -> Bool {
        guard let source = CGImageSourceCreateWithURL(image as CFURL, nil) else { return false }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let output = CGImageDestinationCreateWithURL(
                destination as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(
            output, thumbnail, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(output)
    }
}

extension CaptureThermalState {
    init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .critical
        }
    }
}
