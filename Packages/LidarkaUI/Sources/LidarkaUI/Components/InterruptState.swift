import Foundation
import SwiftUI

/// What interrupted a capture or a processing run (sheets 2, 9, 17; S03, S29). One pattern for all:
/// an icon, a title of up to five words, at most two sentences, one action. Frames and raw data are
/// never lost.
///
/// Cooling has no countdown: iOS reports a thermal state, not a forecast (docs/05-design-review.md,
/// fix 1). Capture resumes on its own once the state is back to `fair`.
public enum InterruptKind: Hashable, Sendable {
    /// A phone call took over the camera.
    case call
    /// `ProcessInfo.ThermalState.serious`: a non-blocking banner, preview quality is reduced.
    case thermalSerious
    /// `.critical`: capture pauses until the device cools down.
    case thermalCritical
    case lowBattery(percent: Int)
    case lowStorage(freeBytes: Int64)
    case processingInterrupted
    case fileCorrupted
    case trackingLost
    /// Another app holds the camera.
    case cameraBusy
    /// Camera permission is denied (S03).
    case cameraDenied

    /// One of each, in the order of sheet 17, for the gallery and the tests.
    public static let catalog: [InterruptKind] = [
        .call, .thermalSerious, .thermalCritical, .lowBattery(percent: 9), .lowStorage(freeBytes: 480_000_000),
        .processingInterrupted, .fileCorrupted, .trackingLost, .cameraBusy, .cameraDenied,
    ]

    public var title: LocalizedStringResource {
        switch self {
        case .call: L10n.callTitle
        case .thermalSerious: L10n.warmTitle
        case .thermalCritical: L10n.coolDownTitle
        case .lowBattery(let percent): L10n.batteryTitle(percent)
        case .lowStorage: L10n.storageTitle
        case .processingInterrupted: L10n.interruptedTitle
        case .fileCorrupted: L10n.corruptedTitle
        case .trackingLost: L10n.trackingTitle
        case .cameraBusy: L10n.cameraBusyTitle
        case .cameraDenied: L10n.cameraDeniedTitle
        }
    }

    public var message: LocalizedStringResource {
        switch self {
        case .call: L10n.callMessage
        case .thermalSerious: L10n.warmMessage
        case .thermalCritical: L10n.coolDownMessage
        case .lowBattery: L10n.batteryMessage
        case .lowStorage(let bytes): L10n.storageMessage(bytes.formatted(.byteCount(style: .file)))
        case .processingInterrupted: L10n.interruptedMessage
        case .fileCorrupted: L10n.corruptedMessage
        case .trackingLost: L10n.trackingMessage
        case .cameraBusy: L10n.cameraBusyMessage
        case .cameraDenied: L10n.cameraDeniedMessage
        }
    }

    /// The one action, if the user has something to do.
    public var actionTitle: LocalizedStringResource? {
        switch self {
        case .call: L10n.continueAction
        case .thermalSerious: L10n.gotIt
        case .thermalCritical, .trackingLost: nil
        case .lowBattery: L10n.finish
        case .lowStorage: L10n.freeUp
        case .processingInterrupted: L10n.resume
        case .fileCorrupted: L10n.reprocess
        case .cameraBusy: L10n.tryAgain
        case .cameraDenied: L10n.openSettings
        }
    }

    /// A way out that is not the action (S03: «До бібліотеки»).
    public var secondaryActionTitle: LocalizedStringResource? {
        self == .cameraDenied ? L10n.toLibrary : nil
    }

    public var systemImage: String {
        switch self {
        case .call: "iphone"
        case .thermalSerious, .thermalCritical: "thermometer.medium"
        case .lowBattery: "battery.25percent"
        case .lowStorage: "folder"
        case .processingInterrupted: "arrow.counterclockwise"
        case .fileCorrupted: "xmark.circle"
        case .trackingLost: "exclamationmark.triangle"
        case .cameraBusy, .cameraDenied: "camera"
        }
    }

    /// The icon's colour: warnings orange, damage red, the rest neutral (sheet 17).
    public var tint: ColorToken {
        switch self {
        case .thermalSerious, .thermalCritical, .lowBattery, .lowStorage: .stateWarning
        case .fileCorrupted, .trackingLost: .stateDanger
        default: .fgPrimary
        }
    }

    /// Blocks the screen (full-screen state) rather than showing as a banner or a row.
    public var isBlocking: Bool {
        switch self {
        case .thermalSerious, .lowBattery, .lowStorage: false
        default: true
        }
    }
}

/// An interrupt, full screen over the camera (always the capture theme) or as a row in a list
/// (sheets 2, 9, 17).
public struct InterruptState: View {
    public enum Style: Sendable {
        case fullScreen
        case row
    }

    /// The catalogue's kind; nil for a screen's own content.
    let kind: InterruptKind?
    private let content: InterruptContent
    let style: Style
    let action: (() -> Void)?
    let secondaryAction: (() -> Void)?
    let onClose: (() -> Void)?

    public init(
        _ kind: InterruptKind, style: Style = .fullScreen,
        action: (() -> Void)? = nil, secondaryAction: (() -> Void)? = nil, onClose: (() -> Void)? = nil
    ) {
        self.kind = kind
        self.content = InterruptContent(kind)
        self.style = style
        self.action = action
        self.secondaryAction = secondaryAction
        self.onClose = onClose
    }

    /// A screen's own interrupt in the same pattern, full screen: a failed capture that kept its
    /// frames, a device that cannot capture, a disk that filled up. Same rules as the catalogue:
    /// a title of up to five words, at most two sentences, one action.
    public init(
        systemImage: String, tint: ColorToken = .fgPrimary, title: Text, message: Text,
        actionTitle: Text? = nil, action: (() -> Void)? = nil,
        secondaryActionTitle: Text? = nil, secondaryAction: (() -> Void)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        self.kind = nil
        self.content = InterruptContent(
            systemImage: systemImage, tint: tint, title: title, message: message,
            actionTitle: actionTitle, secondaryActionTitle: secondaryActionTitle)
        self.style = .fullScreen
        self.action = action
        self.secondaryAction = secondaryAction
        self.onClose = onClose
    }

    public var body: some View {
        if style == .row, let kind {
            InterruptRow(kind: kind, action: action)
        } else {
            InterruptFullScreen(content: content, action: action, secondaryAction: secondaryAction, onClose: onClose)
                .captureTheme()
        }
    }
}

/// What a full-screen interrupt shows: from an `InterruptKind`, or a screen's own.
private struct InterruptContent {
    let systemImage: String
    let tint: ColorToken
    let title: Text
    let message: Text
    let actionTitle: Text?
    let secondaryActionTitle: Text?

    init(systemImage: String, tint: ColorToken, title: Text, message: Text, actionTitle: Text?, secondaryActionTitle: Text?) {
        self.systemImage = systemImage
        self.tint = tint
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.secondaryActionTitle = secondaryActionTitle
    }

    init(_ kind: InterruptKind) {
        self.init(
            systemImage: kind.systemImage, tint: kind.tint, title: Text(kind.title), message: Text(kind.message),
            actionTitle: kind.actionTitle.map { Text($0) },
            secondaryActionTitle: kind.secondaryActionTitle.map { Text($0) })
    }
}

private struct InterruptFullScreen: View {
    let content: InterruptContent
    let action: (() -> Void)?
    let secondaryAction: (() -> Void)?
    let onClose: (() -> Void)?

    var body: some View {
        VStack(spacing: Spacing.x4) {
            HStack {
                if let onClose {
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .buttonStyle(.circleIcon)
                        .accessibilityLabel(Text(L10n.close))
                }
                Spacer()
            }
            .frame(minHeight: ControlMetrics.touchTarget)

            Spacer(minLength: Spacing.x8)

            Image(systemName: content.systemImage)
                .font(Typography.title2)
                .foregroundStyle(.token(content.tint))
                .frame(width: ControlMetrics.heroIcon, height: ControlMetrics.heroIcon)
                .overlay(Circle().strokeBorder(.token(.strokeSubtle), lineWidth: 1))
                .accessibilityHidden(true)

            VStack(spacing: Spacing.x2) {
                content.title
                    .font(Typography.title3)
                    .foregroundStyle(.token(.fgPrimary))
                    .accessibilityAddTraits(.isHeader)
                content.message
                    .font(Typography.body)
                    .monospacedDigit()
                    .foregroundStyle(.token(.fgSecondary))
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: LayoutMetrics.readableWidth)

            Spacer(minLength: Spacing.x8)

            VStack(spacing: Spacing.x2) {
                if let title = content.actionTitle, let action {
                    Button(action: action) { title }.buttonStyle(.primary)
                }
                if let title = content.secondaryActionTitle, let secondaryAction {
                    Button(action: secondaryAction) { title }.buttonStyle(.text)
                }
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.token(.bgCapture))
    }
}

private struct InterruptRow: View {
    let kind: InterruptKind
    let action: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.x2))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.x3))
        layout {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.x3) {
                Image(systemName: kind.systemImage)
                    .font(Typography.headline)
                    .foregroundStyle(.token(kind.tint))
                    .frame(minWidth: Spacing.x6)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.x1) {
                    Text(kind.title)
                        .font(Typography.headline)
                        .foregroundStyle(.token(.fgPrimary))
                    Text(kind.message)
                        .font(Typography.subheadline)
                        .foregroundStyle(.token(.fgSecondary))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let title = kind.actionTitle, let action {
                Button(action: action) { Text(title) }
                    .buttonStyle(.secondary(size: .compact))
            }
        }
        .padding(.vertical, Spacing.x3)
        .accessibilityElement(children: .contain)
    }
}

#Preview("Full screen") {
    InterruptState(.cameraDenied, action: {}, secondaryAction: {}, onClose: {})
}

#Preview("Custom") {
    InterruptState(
        systemImage: "exclamationmark.triangle", tint: .stateWarning,
        title: Text(verbatim: "Зйомку перервано"),
        message: Text(verbatim: "84 кадри збережено. Можна обробити те, що встигли зняти."),
        actionTitle: Text(verbatim: "Зберегти зняте"), action: {},
        secondaryActionTitle: Text(verbatim: "Скасувати зйомку"), secondaryAction: {}, onClose: {})
}

#Preview("Rows") {
    VStack(spacing: 0) {
        ForEach(InterruptKind.catalog, id: \.self) { kind in
            InterruptState(kind, style: .row) {}
            Divider()
        }
    }
    .padding(.horizontal, Spacing.x4)
    .background(.token(.bgElevated))
}
