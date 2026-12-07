import FusionCore
import LidarkaUI
import ScanCore
import SwiftUI

// S12 · Quick LiDAR (sheet 11 of the design): the live mesh over the camera, the timer, the
// distance and scene-size chips, the coverage legend, «Звичайна · Висока», «Обмежити» and the
// stop shutter. Before recording the same screen wears S06's switcher and mode card (sheet 7);
// docs/dev/quick-lidar.md lists where it departs from the sheets and why.

/// The step on screen, with the pause screens, the tips and the cancel dialog.
struct QuickLidarStageView: View {
    let model: QuickLidarModel

    @State private var asksToCancel = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if model.showsCamera {
                model.cameraView()
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
            content
            if let reason = model.pauseScreen {
                pauseScreen(reason)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Motion.standard, value: model.step)
        .animation(reduceMotion ? nil : Motion.standard, value: model.pauseScreen)
        .sensoryFeedback(trigger: model.haptic) { _, event in event?.haptic.sensoryFeedback }
        .accessibilityAction(.magicTap) { model.shutter() }
        .sheet(isPresented: Binding(get: { model.showsTips }, set: { model.setTipsVisible($0) })) {
            CaptureTipsSheet(tips: CaptureTipsSheet.quickLidarTips, onDone: { model.setTipsVisible(false) })
        }
        .confirmationDialog(
            Text(CaptureL10n.cancelQuestion), isPresented: $asksToCancel, titleVisibility: .visible
        ) {
            Button(role: .destructive) { model.discard() } label: { Text(CaptureL10n.deleteCapture) }
            if model.isRecording {
                Button { model.stop() } label: { Text(CaptureL10n.finishCapture) }
            }
            Button(role: .cancel) {} label: { Text(CaptureL10n.keepCapturing) }
        } message: {
            Text(CaptureL10n.recordingWillBeDeleted)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.step {
        case .starting:
            QuickLidarStartingOverlay(onClose: requestClose)
        case .ready:
            QuickLidarReadyOverlay(model: model, onClose: requestClose)
        case .recording:
            QuickLidarRecordingHUD(model: model, onClose: requestClose)
        case .finalizing:
            QuickLidarFinalizingOverlay(model: model)
        case .failed(let failure):
            failureState(failure)
        case .closed:
            Color.clear
        }
    }

    /// X: straight out when nothing was recorded, else ask.
    private func requestClose() {
        if model.needsCancelConfirmation {
            asksToCancel = true
        } else {
            model.discard()
        }
    }

    @ViewBuilder
    private func pauseScreen(_ reason: CapturePauseReason) -> some View {
        switch reason {
        case .call:
            InterruptState(.call, action: model.continueRecording, onClose: requestClose)
        case .overheated:
            InterruptState(.thermalCritical, onClose: requestClose)
        case .cameraBusy:
            InterruptState(.cameraBusy, onClose: requestClose)
        case .storageFull, .user, .background, .inactive, .tips:
            QuickLidarPauseView(model: model, onCancel: requestClose)
        }
    }

    @ViewBuilder
    private func failureState(_ failure: QuickLidarModel.QuickLidarFailure) -> some View {
        switch failure {
        case .noRoom:
            InterruptState(
                systemImage: "folder", tint: .stateWarning,
                title: Text(CaptureL10n.noRoomTitle),
                message: Text(CaptureL10n.noRoomMessage(
                    CaptureLimits.storageStopBytes.formatted(.byteCount(style: .file)))),
                actionTitle: Text(CaptureL10n.backToLibrary), action: model.discard,
                onClose: model.discard)
        case .camera:
            InterruptState(
                systemImage: "camera", tint: .stateWarning,
                title: Text(CaptureL10n.cameraStoppedTitle),
                message: Text(CaptureL10n.failureNoFrames),
                actionTitle: Text(CaptureL10n.close), action: model.discard,
                onClose: model.discard)
        case .finalize:
            InterruptState(
                systemImage: "exclamationmark.triangle", tint: .stateWarning,
                title: Text(CaptureL10n.modelNotBuiltTitle),
                message: Text(CaptureL10n.modelNotBuiltMessage),
                actionTitle: Text(CaptureL10n.backToLibrary), action: model.discard,
                onClose: model.discard)
        }
    }
}

// MARK: - Bars and chips

/// × · the centre · «?» (sheet 11, top row).
struct QuickLidarTopBar<Center: View>: View {
    let onClose: () -> Void
    var onTips: (() -> Void)?
    @ViewBuilder var center: Center

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.x3) {
            Button(action: onClose) { Image(systemName: "xmark") }
                .buttonStyle(.circleIcon)
                .accessibilityLabel(Text(CaptureL10n.close))
            Spacer(minLength: 0)
            center
            Spacer(minLength: 0)
            if let onTips {
                Button(action: onTips) { Image(systemName: "questionmark") }
                    .buttonStyle(.circleIcon)
                    .accessibilityLabel(Text(CaptureL10n.tips))
            } else {
                Color.clear.frame(width: ControlMetrics.circleIcon, height: ControlMetrics.circleIcon)
            }
        }
    }
}

/// A glass capsule with a short reading: «1,8 м · добре», «4,2 × 3,1 × 2,6 м» (sheet 11, second row).
struct QuickLidarChip: View {
    let text: Text
    var isWarning = false

    var body: some View {
        let label = text
            .font(Typography.subheadlineEmphasized)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(.token(isWarning ? .fgOnWarning : .fgPrimary))
            .padding(.horizontal, Spacing.x4)
            .frame(minHeight: ControlMetrics.touchTarget - Spacing.x1)
        Group {
            if isWarning {
                label.background(.token(.stateWarningFill), in: .capsule)
            } else {
                label.captureGlass(in: Capsule())
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer()
    }
}

/// The distance chip from the centre's depth: good in 0.3–3 m, else which way to move.
struct QuickLidarDistanceChip: View {
    let hint: DistanceHint

    var body: some View {
        QuickLidarChip(text: Text(Self.title(hint)), isWarning: !hint.isGood && hint != .unknown)
            .accessibilityAddTraits(.updatesFrequently)
    }

    static func title(_ hint: DistanceHint) -> LocalizedStringResource {
        switch hint {
        case .good(let d): CaptureL10n.distanceGood(metres(d))
        case .tooClose(let d): CaptureL10n.distanceTooClose(metres(d))
        case .tooFar(let d): CaptureL10n.distanceTooFar(metres(d))
        case .unknown: CaptureL10n.distanceUnknown
        }
    }

    /// One decimal in the reader's locale: «1,8».
    static func metres(_ value: Float) -> String {
        Double(value).formatted(.number.precision(.fractionLength(1)))
    }
}

/// «4,2 × 3,1 × 2,6 м»: the fused scene's width × height × depth.
struct QuickLidarExtentChip: View {
    let extent: SIMD3<Float>

    var body: some View {
        let m = QuickLidarDistanceChip.metres
        QuickLidarChip(text: Text(CaptureL10n.sceneExtent(m(extent.x), m(extent.y), m(extent.z))))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(CaptureL10n.sceneSize))
            .accessibilityValue(Text(CaptureL10n.sceneExtent(m(extent.x), m(extent.y), m(extent.z))))
    }
}

/// «знято · частково · немає» (sheet 11, under the size chip): the live mesh's two colours and the
/// hatching over what the LiDAR sees but the mesh does not cover yet.
struct QuickLidarLegend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x2) {
            row(CaptureL10n.coverageGood) { RoundedRectangle(cornerRadius: Radius.swatch).fill(.token(.coverageGood)) }
            row(CaptureL10n.coveragePartial) { RoundedRectangle(cornerRadius: Radius.swatch).fill(.token(.coveragePartial)) }
            row(CaptureL10n.coverageNone) {
                HatchPattern(line: .coverageNone)
                    .clipShape(.rect(cornerRadius: Radius.swatch))
                    .overlay(RoundedRectangle(cornerRadius: Radius.swatch).strokeBorder(.token(.coverageNone), lineWidth: 1))
            }
        }
        .padding(.horizontal, Spacing.x3)
        .padding(.vertical, Spacing.x3)
        .captureGlass(in: .rect(cornerRadius: Radius.card))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(CaptureL10n.coverage))
    }

    private func row<Swatch: View>(_ title: LocalizedStringResource, @ViewBuilder swatch: () -> Swatch) -> some View {
        HStack(spacing: Spacing.x2) {
            swatch()
                .frame(width: Spacing.x4, height: Spacing.x3)
                .accessibilityHidden(true)
            Text(title)
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgPrimary))
        }
    }
}

/// The issue under the chip rows: «Повернись туди, де зупинився», «Межа сцени», «Повільніше».
struct QuickLidarIssueChip: View {
    let issue: QuickLidarModel.Issue?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let issue {
                FeedbackChip(Self.kind(issue), title: Text(Self.title(issue)), systemImage: Self.symbol(issue))
                    .id(issue)
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: issue)
    }

    static func title(_ issue: QuickLidarModel.Issue) -> LocalizedStringResource {
        switch issue {
        case .trackingLost: CaptureL10n.issueTrackingLost
        case .holdStill: CaptureL10n.issueHoldStill
        case .sceneLimit: CaptureL10n.issueSceneLimit
        case .movingTooFast: CaptureL10n.issueSlowDown
        case .aimAtSurface: CaptureL10n.issueAimAtSurface
        }
    }

    static func symbol(_ issue: QuickLidarModel.Issue) -> String {
        switch issue {
        case .trackingLost: "xmark.circle"
        case .holdStill: "hand.raised"
        case .sceneLimit: "square.dashed"
        case .movingTooFast: "gauge.with.dots.needle.33percent"
        case .aimAtSurface: "viewfinder"
        }
    }

    static func kind(_ issue: QuickLidarModel.Issue) -> FeedbackChip.Kind {
        issue == .trackingLost ? .blocking : .warning
    }
}

/// «Звичайна · Висока» and «Обмежити» (sheet 11, bottom row).
struct QuickLidarControlsRow: View {
    let model: QuickLidarModel

    var body: some View {
        HStack(spacing: Spacing.x3) {
            PillPicker(
                selection: Binding(get: { model.detail }, set: { model.setDetail($0) }),
                options: [
                    .init(QuickLidarDetail.normal, title: Text(CaptureL10n.detailNormal)),
                    .init(QuickLidarDetail.high, title: Text(CaptureL10n.detailHigh)),
                ])
                .disabled(!model.canChangeDetail)
                .accessibilityLabel(Text(CaptureL10n.detail))
                .accessibilityHint(model.canChangeDetail ? Text(verbatim: "") : Text(CaptureL10n.detailLockedHint))
            Spacer(minLength: 0)
            Button(action: model.toggleLimit) {
                Label { Text(CaptureL10n.limitArea) } icon: { Image(systemName: "cube") }
            }
            .buttonStyle(QuickLidarToggleButtonStyle(isOn: model.limit != nil))
            .accessibilityAddTraits(model.limit != nil ? .isSelected : [])
            .accessibilityHint(Text(CaptureL10n.limitAreaHint))
        }
        .frame(maxWidth: LayoutMetrics.readableWidth)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// A glass capsule that turns white like the picker's selected segment while it is on.
struct QuickLidarToggleButtonStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(Typography.subheadlineEmphasized)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.token(isOn ? .fgOnAccent : .fgPrimary))
            .padding(.horizontal, Spacing.x4)
            .frame(minHeight: ControlMetrics.touchTarget)
        Group {
            if isOn {
                label.background(.token(.accent), in: .capsule)
            } else {
                label.captureGlass(in: Capsule(), interactive: true)
            }
        }
        .opacity(configuration.isPressed ? 0.7 : 1)
        .contentShape(.capsule)
    }
}

/// One banner at a time over the camera: disk, then battery, then heat (S29).
struct QuickLidarBanners: View {
    let model: QuickLidarModel

    var body: some View {
        if case .low(let free) = model.storage {
            banner(.lowStorage(freeBytes: free), action: nil)
        } else if let percent = model.lowBatteryPercent {
            banner(.lowBattery(percent: percent), action: finishAction)
        } else if model.showsThermalBanner {
            banner(.thermalSerious, action: model.dismissThermalBanner)
        }
    }

    /// «Завершити» on the battery banner while recording.
    private var finishAction: (() -> Void)? {
        guard model.isRecording else { return nil }
        return model.stop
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

// MARK: - Steps

/// The camera warms up.
struct QuickLidarStartingOverlay: View {
    let onClose: () -> Void

    var body: some View {
        VStack {
            QuickLidarTopBar(onClose: onClose) { EmptyView() }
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

/// Before «Запис»: sheet 11's controls with sheet 7's mode card and switcher.
struct QuickLidarReadyOverlay: View {
    let model: QuickLidarModel
    let onClose: () -> Void

    @AppStorage(CaptureFlowKeys.dismissedModeCards) private var dismissedCards = ""

    private var canSwitch: Bool { model.modes.count > 1 }

    var body: some View {
        VStack(spacing: Spacing.x3) {
            QuickLidarTopBar(onClose: onClose, onTips: { model.setTipsVisible(true) }) {
                QuickLidarIssueChip(issue: model.issue)
            }
            HStack {
                QuickLidarDistanceChip(hint: model.distanceHint)
                Spacer(minLength: 0)
            }
            swipeArea
            #if DEBUG || LIDARKA_INTERNAL
            if QuickLidarModel.lastFinalize != nil {
                QuickLidarDiagnosticsView(model: model)
            }
            #endif
            QuickLidarBanners(model: model)
            if canSwitch, !isCardDismissed {
                CaptureModeCard(mode: .quickLidar) { dismissCard() }
                    .transition(.opacity)
            }
            QuickLidarControlsRow(model: model)
            ShutterButton(.idle, action: model.record)
            if canSwitch {
                CaptureModeSwitcher(modes: model.modes, selection: .quickLidar, onSelect: model.selectMode)
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x2)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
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
                        guard let index = modes.firstIndex(of: .quickLidar) else { return }
                        let next = value.translation.width < 0 ? index + 1 : index - 1
                        if modes.indices.contains(next) { model.selectMode(modes[next]) }
                    },
                isEnabled: canSwitch)
            .accessibilityHidden(true)
    }

    private var isCardDismissed: Bool {
        dismissedCards.split(separator: ",").contains { $0 == CaptureMode.quickLidar.rawValue }
    }

    private func dismissCard() {
        guard !isCardDismissed else { return }
        dismissedCards = (dismissedCards.split(separator: ",").map(String.init) + [CaptureMode.quickLidar.rawValue])
            .joined(separator: ",")
    }
}

/// Sheet 11: recording.
struct QuickLidarRecordingHUD: View {
    let model: QuickLidarModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: Spacing.x3) {
            QuickLidarTopBar(onClose: onClose, onTips: { model.setTipsVisible(true) }) {
                HUDCounter(.elapsed(seconds: model.elapsedSeconds))
            }
            HStack(alignment: .top) {
                QuickLidarDistanceChip(hint: model.distanceHint)
                Spacer(minLength: Spacing.x2)
                VStack(alignment: .trailing, spacing: Spacing.x3) {
                    if let extent = model.stats.extent {
                        QuickLidarExtentChip(extent: extent)
                    }
                    QuickLidarLegend()
                }
            }
            QuickLidarIssueChip(issue: model.issue)
            Spacer().allowsHitTesting(false)
            #if DEBUG || LIDARKA_INTERNAL
            QuickLidarDiagnosticsView(model: model)
            #endif
            QuickLidarBanners(model: model)
            QuickLidarControlsRow(model: model)
            ShutterButton(.recording, action: model.stop)
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x2)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// «Стоп»: the model is being built (≤ 5 s for a 1 m object).
struct QuickLidarFinalizingOverlay: View {
    let model: QuickLidarModel

    var body: some View {
        VStack(spacing: Spacing.x3) {
            Spacer()
            VStack(spacing: Spacing.x3) {
                ProgressRing(
                    model.finalizeProgress,
                    label: Text(model.finalizeProgress, format: .percent.precision(.fractionLength(0))))
                Text(CaptureL10n.buildingModel)
                    .font(Typography.headline)
                    .foregroundStyle(.token(.fgPrimary))
            }
            .padding(Spacing.x6)
            .captureGlass(in: .rect(cornerRadius: Radius.card))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            Spacer()
            ShutterButton(.processing) {}
                .disabled(true)
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x2)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// Paused while recording (S09's pause, for Quick LiDAR): continue, finish, cancel.
struct QuickLidarPauseView: View {
    let model: QuickLidarModel
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: Spacing.x4) {
            Spacer(minLength: Spacing.x8)
            VStack(spacing: Spacing.x2) {
                Text(verbatim: Duration.seconds(model.elapsedSeconds).formatted(.time(pattern: .minuteSecond)))
                    .font(Typography.largeTitle)
                    .monospacedDigit()
                    .foregroundStyle(.token(.fgPrimary))
                    .accessibilityHidden(true)
                Text(CaptureL10n.paused)
                    .font(Typography.subheadline)
                    .foregroundStyle(.token(.fgSecondary))
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Spacing.x8)
            VStack(spacing: Spacing.x3) {
                Button(action: model.continueRecording) {
                    Label { Text(CaptureL10n.continueAction) } icon: { Image(systemName: "play.fill") }
                }
                .buttonStyle(.primary)
                Button(action: model.stop) { Text(CaptureL10n.finishCapture) }
                    .buttonStyle(.secondary)
                Button(action: onCancel) { Text(CaptureL10n.cancelCapture) }
                    .buttonStyle(.destructive)
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.token(.bgCapture))
    }
}
