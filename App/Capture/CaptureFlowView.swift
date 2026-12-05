import LidarkaUI
import ScanCore
import SwiftUI
import UIKit

/// The capture flow (S03 camera permission, S06–S11, S29), presented full-screen from the
/// library's Scan button. Contract with the library and processing:
/// - a capture creates its bundle with `ScanBundle.create(in: libraryRoot, …)` at the start
///   (`status = .capturing`) and writes frames into `bundle.imagesURL`, so a crash loses nothing;
/// - on finish it sets `status = .captured` (process later) or `.processing` (queued for
///   on-device reconstruction, picked up by the processing queue), fills `capture`, writes
///   `thumbnail.jpg`, and calls `onClose(id)`; cancelling deletes the bundle and calls `onClose(nil)`.
///
/// The bundle exists from the moment the camera session starts (Object Capture needs its folders
/// at `start`); a camera closed before the first shot deletes it again. docs/dev/capture.md has the
/// states, the interruptions and the data contract.
struct CaptureFlowView: View {
    let libraryRoot: URL
    let onClose: (_ createdScan: UUID?) -> Void
    private let environment: CaptureEnvironment

    init(libraryRoot: URL, onClose: @escaping (_ createdScan: UUID?) -> Void) {
        self.init(libraryRoot: libraryRoot, environment: .shared, onClose: onClose)
    }

    init(libraryRoot: URL, environment: CaptureEnvironment, onClose: @escaping (_ createdScan: UUID?) -> Void) {
        self.libraryRoot = libraryRoot
        self.onClose = onClose
        self.environment = environment
    }

    var body: some View {
        CaptureGate(libraryRoot: libraryRoot, environment: environment, onClose: onClose)
            .captureTheme()
            .statusBarHidden()
    }
}

extension CaptureEnvironment {
    /// The device's environment, read once.
    @MainActor static let shared = CaptureEnvironment.live()
}

/// The flow's own UserDefaults keys (the shared ones are in `AppSettings`).
enum CaptureFlowKeys {
    /// The mode of the last capture (S06: «режим запам'ятовується»).
    static let lastMode = "capture.lastMode"
    /// Modes whose «what this mode is for» card was closed, comma-separated raw values.
    static let dismissedModeCards = "capture.modeCardsDismissed"
    /// Quick LiDAR's detail, «Звичайна» or «Висока» (`QuickLidarDetail` raw value).
    static let quickLidarDetail = "capture.quickLidarDetail"
}

/// Unsupported device → S03 permission → the camera.
struct CaptureGate: View {
    enum Gate: Equatable {
        case unsupported
        case permission(CameraAccess)
        case camera
    }

    let libraryRoot: URL
    let environment: CaptureEnvironment
    let onClose: (UUID?) -> Void

    @State private var gate: Gate
    @State private var isRequesting = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    init(libraryRoot: URL, environment: CaptureEnvironment, onClose: @escaping (UUID?) -> Void) {
        self.libraryRoot = libraryRoot
        self.environment = environment
        self.onClose = onClose
        _gate = State(initialValue: Self.gate(for: environment))
    }

    static func gate(for environment: CaptureEnvironment) -> Gate {
        guard !environment.modes.isEmpty else { return .unsupported }
        let access = environment.camera.status()
        return access == .authorized ? .camera : .permission(access)
    }

    var body: some View {
        Group {
            switch gate {
            case .unsupported:
                CaptureUnsupportedView { onClose(nil) }
            case .permission(.denied):
                InterruptState(
                    .cameraDenied,
                    action: openSettings,
                    secondaryAction: { onClose(nil) },
                    onClose: { onClose(nil) })
            case .permission:
                CapturePermissionView(isRequesting: isRequesting, onContinue: requestAccess, onClose: { onClose(nil) })
            case .camera:
                CaptureScreen(libraryRoot: libraryRoot, environment: environment, onClose: onClose)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Back from Settings with the camera allowed.
            if phase == .active, case .permission = gate {
                gate = Self.gate(for: environment)
            }
        }
    }

    private func requestAccess() {
        guard !isRequesting else { return }
        isRequesting = true
        let camera = environment.camera
        Task {
            let granted = await camera.request()
            isRequesting = false
            gate = granted ? .camera : .permission(.denied)
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }
}

/// S03: why the camera, before the system prompt (sheet 2, left).
struct CapturePermissionView: View {
    let isRequesting: Bool
    let onContinue: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: Spacing.x4) {
            HStack {
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.circleIcon)
                    .accessibilityLabel(Text(CaptureL10n.close))
                Spacer()
            }
            .frame(minHeight: ControlMetrics.touchTarget)

            Spacer(minLength: Spacing.x4)

            LidarDotsIllustration()
                .frame(width: ControlMetrics.illustration)
                .padding(Spacing.x10)
                .overlay(Circle().strokeBorder(.token(.strokeSubtle), style: StrokeStyle(lineWidth: 1, dash: [CGFloat(Spacing.x1)])))

            VStack(spacing: Spacing.x2) {
                Text(CaptureL10n.permissionTitle)
                    .font(Typography.title2)
                    .foregroundStyle(.token(.fgPrimary))
                    .accessibilityAddTraits(.isHeader)
                Text(CaptureL10n.permissionMessage)
                    .font(Typography.body)
                    .foregroundStyle(.token(.fgSecondary))
            }
            .multilineTextAlignment(.center)

            Spacer(minLength: Spacing.x4)

            VStack(spacing: Spacing.x2) {
                Button(action: onContinue) { Text(CaptureL10n.continueAction) }
                    .buttonStyle(.primary(isLoading: isRequesting))
                    .disabled(isRequesting)
                Text(CaptureL10n.permissionNext)
                    .font(Typography.caption)
                    .foregroundStyle(.token(.fgTertiary))
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.token(.bgCapture))
    }
}

/// No Object Capture here (the Simulator, devices without LiDAR or older than A14).
struct CaptureUnsupportedView: View {
    let onClose: () -> Void

    var body: some View {
        InterruptState(
            systemImage: "camera.metering.unknown",
            title: Text(CaptureL10n.unsupportedTitle),
            message: Text(CaptureL10n.unsupportedMessage),
            actionTitle: Text(CaptureL10n.backToLibrary),
            action: onClose,
            onClose: onClose)
    }
}

#Preview("Permission") {
    CapturePermissionView(isRequesting: false, onContinue: {}, onClose: {})
        .captureTheme()
}

#Preview("Unsupported") {
    CaptureUnsupportedView {}
}
