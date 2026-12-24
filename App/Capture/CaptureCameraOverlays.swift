import LidarkaUI
import ScanCore
import SwiftUI

// The controls over the camera: S06 (aiming, mode switcher), S08 (the box), S09 (the HUD) and the
// warm-up. Sheets 7–8 of the design. Dynamic Type stops at XXXL here so the camera stays visible
// (brief §11); everything else on these screens scales freely.

/// X · the chip or hint · «?» (sheets 7, 8).
struct CaptureTopBar: View {
    let model: CaptureModel
    let onClose: () -> Void
    var showsTips = true

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.x3) {
            Button(action: onClose) { Image(systemName: "xmark") }
                .buttonStyle(.circleIcon)
                .accessibilityLabel(Text(CaptureL10n.close))
            Spacer(minLength: 0)
            CaptureChipView(issue: model.visibleChip, hint: model.visibleHint)
            Spacer(minLength: 0)
            if showsTips {
                Button { model.setTipsVisible(true) } label: { Image(systemName: "questionmark") }
                    .buttonStyle(.circleIcon)
                    .accessibilityLabel(Text(CaptureL10n.tips))
            } else {
                Color.clear.frame(width: ControlMetrics.circleIcon, height: ControlMetrics.circleIcon)
            }
        }
    }
}

/// The one chip (`CaptureFeedbackFilter`), else the step's hint.
struct CaptureChipView: View {
    let issue: CaptureIssue?
    let hint: CaptureHint?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let issue {
                FeedbackChip(issue.chipKind, title: Text(CaptureL10n.title(of: issue)), systemImage: issue.symbol)
                    .id(issue)
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0.9).combined(with: .opacity))
            } else if let hint {
                FeedbackChip(.info, title: Text(hint.title), systemImage: hint.symbol)
                    .id(hint)
                    .transition(.opacity)
            }
        }
        .multilineTextAlignment(.center)
        .animation(reduceMotion ? nil : Motion.snappy, value: issue)
        .animation(reduceMotion ? nil : Motion.snappy, value: hint)
    }
}

extension CaptureIssue {
    var chipKind: FeedbackChip.Kind {
        switch severity {
        case .info: .info
        case .warning: .warning
        case .blocking: .blocking
        }
    }

    var symbol: String {
        switch self {
        case .trackingLost: "xmark.circle"
        case .tooDark, .lowLight: "sun.max"
        case .movingTooFast: "gauge.with.dots.needle.33percent"
        case .tooClose: "minus.magnifyingglass"
        case .tooFar: "plus.magnifyingglass"
        case .outOfFrame, .objectNotDetected: "viewfinder"
        case .shotLimitReached: "checkmark.circle"
        }
    }
}

extension CaptureHint {
    var title: LocalizedStringResource {
        switch self {
        case .adjustBox: CaptureL10n.hintAdjustBox
        case .layOnSide: CaptureL10n.hintLayOnSide
        case .areaOverlap: CaptureL10n.hintAreaOverlap
        }
    }

    var symbol: String {
        switch self {
        case .adjustBox: "cube"
        case .layOnSide: "arrow.triangle.2.circlepath"
        case .areaOverlap: "square.on.square"
        }
    }
}

/// A lasting problem or stalled shots under the top bar (S08, S09): what to do and why, until it is
/// fixed (`CaptureGuidance`). It replaces the chip while it is up.
struct CaptureGuidanceCard: View {
    let guidance: CaptureGuidance

    var body: some View {
        Banner(
            guidance.bannerKind, title: Text(CaptureL10n.title(of: guidance)),
            message: Text(CaptureL10n.message(of: guidance)), systemImage: guidance.symbol)
            .frame(maxWidth: LayoutMetrics.readableWidth)
            .accessibilityElement(children: .combine)
    }
}

extension CaptureGuidance {
    /// The problem's chip symbol; walking around when shots stall for no reported reason.
    var symbol: String {
        issue?.symbol ?? "figure.walk"
    }

    var bannerKind: Banner.Kind {
        isStalled || issue?.severity != .info ? .warning : .info
    }
}

/// One banner at a time over the camera: disk, then battery, then heat (S29).
struct CaptureBanners: View {
    let model: CaptureModel

    var body: some View {
        if case .low(let free) = model.storage {
            banner(.lowStorage(freeBytes: free), action: nil)
        } else if let percent = model.lowBatteryPercent {
            banner(.lowBattery(percent: percent), action: finishAction)
        } else if model.showsThermalBanner {
            banner(.thermalSerious, action: model.dismissThermalBanner)
        }
    }

    /// «Завершити» on the battery banner, once there is something to finish.
    private var finishAction: (() -> Void)? {
        guard model.shots > 0 else { return nil }
        return model.goToReview
    }

    private func banner(_ kind: InterruptKind, action: (() -> Void)?) -> some View {
        var actionTitle: Text?
        if action != nil, let title = kind.actionTitle {
            actionTitle = Text(title)
        }
        return Banner(
            .warning, title: Text(kind.title), message: Text(kind.message), systemImage: kind.systemImage,
            actionTitle: actionTitle, action: action)
            .frame(maxWidth: LayoutMetrics.readableWidth)
            .transition(.opacity)
    }
}

/// A round glass button of the camera's bottom row (pause, Auto), 56 pt (brief §10.3).
struct CaptureRoundButtonStyle: ButtonStyle {
    static let diameter = ControlMetrics.captureTouchTarget + Spacing.x1

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.subheadlineEmphasized)
            .foregroundStyle(.token(.fgPrimary))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(Spacing.x1)
            .frame(width: Self.diameter, height: Self.diameter)
            .captureGlass(in: Circle(), interactive: true)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.circle)
    }
}

/// «Завершити» in the HUD: a glass capsule as tall as the round buttons beside it (sheet 8).
struct CaptureCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.headline)
            .foregroundStyle(.token(.fgPrimary))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, Spacing.x5)
            .frame(minHeight: CaptureRoundButtonStyle.diameter)
            .captureGlass(in: Capsule(), interactive: true)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.capsule)
    }
}

// MARK: - Warm-up

struct CaptureStartingOverlay: View {
    let model: CaptureModel
    let onClose: () -> Void

    var body: some View {
        VStack {
            CaptureTopBar(model: model, onClose: onClose, showsTips: false)
            Spacer()
            VStack(spacing: Spacing.x3) {
                ProgressView().controlSize(.large).tint(Color(.fgPrimary, theme: .capture))
                Text(CaptureL10n.preparingCamera)
                    .font(Typography.subheadline)
                    .foregroundStyle(.token(.fgSecondary))
            }
            .accessibilityElement(children: .combine)
            Spacer()
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x2)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

// MARK: - S06 · the camera, the mode switcher

struct CaptureAimingOverlay: View {
    let model: CaptureModel
    let onClose: () -> Void

    @AppStorage(CaptureFlowKeys.dismissedModeCards) private var dismissedCards = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canSwitch: Bool { model.modes.count > 1 && !model.isModeLocked }

    var body: some View {
        VStack(spacing: Spacing.x3) {
            CaptureTopBar(model: model, onClose: onClose)
            swipeArea
            CaptureBanners(model: model)
            if canSwitch, !isCardDismissed(model.mode) {
                CaptureModeCard(mode: model.mode) { dismissCard(model.mode) }
                    .transition(.opacity)
            }
            HStack {
                // The design's last-scan thumbnail is not in this step; the slot keeps the shutter centred.
                Color.clear.frame(width: CaptureRoundButtonStyle.diameter, height: CaptureRoundButtonStyle.diameter)
                Spacer()
                ShutterButton(.idle, action: model.shutter)
                Spacer()
                Button { model.setAutoCapture(!model.isAutoCapture) } label: {
                    Text(model.isAutoCapture ? CaptureL10n.auto : CaptureL10n.manual)
                }
                .buttonStyle(CaptureRoundButtonStyle())
                .accessibilityLabel(Text(CaptureL10n.automaticShots))
                .accessibilityValue(Text(model.isAutoCapture ? CaptureL10n.auto : CaptureL10n.manual))
            }
            .frame(maxWidth: LayoutMetrics.readableWidth)
            if canSwitch {
                CaptureModeSwitcher(modes: model.modes, selection: model.mode, onSelect: model.selectMode)
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x2)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .animation(reduceMotion ? nil : Motion.standard, value: model.mode)
    }

    /// The camera between the bars: a horizontal swipe changes the mode, like the system Camera.
    private var swipeArea: some View {
        Color.clear
            .contentShape(.rect)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .gesture(
                DragGesture(minimumDistance: Spacing.x8)
                    .onEnded { value in
                        guard canSwitch, abs(value.translation.width) > abs(value.translation.height) else { return }
                        let modes = model.modes
                        guard let index = modes.firstIndex(of: model.mode) else { return }
                        let next = value.translation.width < 0 ? index + 1 : index - 1
                        if modes.indices.contains(next) { model.selectMode(modes[next]) }
                    },
                isEnabled: canSwitch)
            .accessibilityHidden(true)
    }

    private func isCardDismissed(_ mode: CaptureMode) -> Bool {
        dismissedCards.split(separator: ",").contains { $0 == mode.rawValue }
    }

    private func dismissCard(_ mode: CaptureMode) {
        guard !isCardDismissed(mode) else { return }
        dismissedCards = (dismissedCards.split(separator: ",").map(String.init) + [mode.rawValue]).joined(separator: ",")
    }
}

/// «Для чого цей режим» on the first visit to a mode (sheet 7).
struct CaptureModeCard: View {
    let mode: CaptureMode
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.x3) {
            VStack(alignment: .leading, spacing: Spacing.x1) {
                Text(CaptureL10n.title(of: mode))
                    .font(Typography.headline)
                    .foregroundStyle(.token(.fgPrimary))
                Text(CaptureL10n.summary(of: mode))
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            HStack(spacing: Spacing.x3) {
                ForEach(examples, id: \.self) { symbol in
                    Image(systemName: symbol)
                        .font(Typography.headline)
                        .foregroundStyle(.token(.fgSecondary))
                }
            }
            .accessibilityHidden(true)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(Typography.footnoteEmphasized)
                    .foregroundStyle(.token(.fgSecondary))
                    .frame(width: ControlMetrics.touchTarget, height: ControlMetrics.touchTarget)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(CaptureL10n.hide))
        }
        .padding(.leading, Spacing.x4)
        .padding(.vertical, Spacing.x2)
        .captureGlass(in: .rect(cornerRadius: Radius.card))
        .frame(maxWidth: LayoutMetrics.readableWidth)
    }

    private var examples: [String] {
        switch mode {
        case .area: ["tree", "leaf", "square.split.2x2"]
        case .quickLidar: ["sofa", "figure.stand", "car"]
        case .object, .room, .photos: ["mug", "cube", "paintbrush.pointed"]
        }
    }
}

/// «Об'єкт · Швидкий LiDAR · Ділянка» under the shutter; the selected mode is white with a dot (sheet 7).
struct CaptureModeSwitcher: View {
    let modes: [CaptureMode]
    let selection: CaptureMode
    let onSelect: (CaptureMode) -> Void

    var body: some View {
        HStack(spacing: Spacing.x6) {
            ForEach(modes, id: \.self) { mode in
                let isSelected = mode == selection
                Button { onSelect(mode) } label: {
                    VStack(spacing: Spacing.x1) {
                        Text(CaptureL10n.title(of: mode))
                            .font(isSelected ? Typography.subheadlineEmphasized : Typography.subheadline)
                            .foregroundStyle(.token(isSelected ? .fgPrimary : .fgSecondary))
                        Circle()
                            .fill(.token(.fgPrimary))
                            .frame(width: Spacing.x1 + 1, height: Spacing.x1 + 1)
                            .opacity(isSelected ? 1 : 0)
                    }
                    .frame(minHeight: ControlMetrics.touchTarget)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(CaptureL10n.captureModes))
    }
}

// MARK: - S08 · the box

struct CaptureDetectingOverlay: View {
    let model: CaptureModel
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Spacing.x3) {
            CaptureTopBar(model: model, onClose: onClose)
            if let guidance = model.guidance {
                CaptureGuidanceCard(guidance: guidance)
                    .transition(.opacity)
            }
            // The box's handles are dragged on the camera view underneath.
            Spacer().allowsHitTesting(false)
            CaptureBanners(model: model)
            if model.modes.contains(.area), !model.isModeLocked {
                Button(action: model.switchToArea) {
                    Label { Text(CaptureL10n.noBoxItsAnArea) } icon: { Image(systemName: "mountain.2") }
                        .font(Typography.footnoteEmphasized)
                        .foregroundStyle(.token(.fgPrimary))
                        .padding(.horizontal, Spacing.x4)
                        .frame(minHeight: ControlMetrics.compactHeight)
                        .captureGlass(in: Capsule(), interactive: true)
                        .frame(minHeight: ControlMetrics.touchTarget)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
            Button(action: model.startCapture) { Text(CaptureL10n.startCapture) }
                .buttonStyle(.primary)
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x2)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .animation(reduceMotion ? nil : Motion.standard, value: model.guidance)
    }
}

// MARK: - S09 · capturing

struct CaptureCapturingHUD: View {
    let model: CaptureModel
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Spacing.x3) {
            CaptureTopBar(model: model, onClose: onClose)
            HStack {
                if model.mode == .object {
                    HUDCounter(.pass(current: model.passes.number, total: model.passes.planned))
                }
                Spacer(minLength: Spacing.x2)
                // The shots alone: the device's maximum is a ceiling, not a target (S09).
                let counter = model.shotCounter
                HUDCounter(.text(
                    String(localized: CaptureL10n.text(of: counter)),
                    accessibilityLabel: CaptureL10n.accessibilityText(of: counter)))
            }
            if let guidance = model.guidance {
                CaptureGuidanceCard(guidance: guidance)
                    .transition(.opacity)
            }
            Spacer().allowsHitTesting(false)
            CaptureBanners(model: model)
            PillPicker(
                selection: Binding(get: { model.isAutoCapture }, set: { model.setAutoCapture($0) }),
                options: [
                    .init(true, title: Text(CaptureL10n.auto)),
                    .init(false, title: Text(CaptureL10n.manual)),
                ])
                .accessibilityLabel(Text(CaptureL10n.automaticShots))
            HStack {
                Button(action: model.pauseByUser) { Image(systemName: "pause.fill") }
                    .buttonStyle(CaptureRoundButtonStyle())
                    .accessibilityLabel(Text(CaptureL10n.pause))
                Spacer()
                center
                Spacer()
                Button(action: model.endPass) { Text(CaptureL10n.finish) }
                    .buttonStyle(CaptureCapsuleButtonStyle())
            }
            .frame(maxWidth: LayoutMetrics.readableWidth)
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x2)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .animation(reduceMotion ? nil : Motion.standard, value: model.guidance)
    }

    /// The shutter in manual mode (brief S09). With automatic shots: the ring for an area; for an
    /// object an empty slot, since Object Capture's dial around the object is the progress.
    @ViewBuilder
    private var center: some View {
        if model.isAutoCapture {
            if let progress = model.progress {
                ProgressRing(progress)
            } else {
                Color.clear
                    .frame(width: ControlMetrics.progressRing, height: ControlMetrics.progressRing)
                    .accessibilityHidden(true)
            }
        } else {
            ShutterButton(model.canRequestShot ? .idle : .disabled, action: model.shutter)
                .accessibilityLabel(Text(CaptureL10n.takeShot))
        }
    }
}
