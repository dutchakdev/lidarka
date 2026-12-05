import LidarkaUI
import ScanCore
import SwiftUI
import UIKit

/// The camera and everything over it: S06–S11 and the S29 interruptions. Owns the model, the
/// device monitors, the idle timer and the haptics.
struct CaptureScreen: View {
    let libraryRoot: URL
    let environment: CaptureEnvironment
    let onClose: (UUID?) -> Void

    @State private var model: CaptureModel?
    @State private var monitors: CaptureMonitors?
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage(AppSettings.Key.autoCapture) private var autoCapture = AppSettings.Default.autoCapture
    @AppStorage(AppSettings.Key.shotHaptics) private var shotHaptics = AppSettings.Default.shotHaptics
    @AppStorage(AppSettings.Key.captureTipsDismissed) private var tipsDismissed = false
    @AppStorage(AppSettings.Key.processingQuality) private var processingQuality: String?
    @AppStorage(CaptureFlowKeys.lastMode) private var lastMode: String?

    var body: some View {
        ZStack {
            Rectangle().fill(.token(.bgCapture)).ignoresSafeArea()
            if let model {
                CaptureStageView(model: model, onTipsDismissedForever: { tipsDismissed = true })
            }
        }
        .onAppear(perform: start)
        .onDisappear {
            model?.tearDown()
            monitors?.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: scenePhase) { _, phase in model?.scenePhaseChanged(phase) }
        .onChange(of: model?.mode) { _, mode in
            if let mode { lastMode = mode.rawValue }
        }
    }

    private func start() {
        guard model == nil else { return }
        let modes = environment.modes
        guard let initial = CaptureModeMenu.initial(remembered: lastMode, in: modes),
              let driver = environment.makeDriver()
        else {
            onClose(nil)
            return
        }
        let root = libraryRoot
        let model = CaptureModel(
            libraryRoot: root,
            modes: modes,
            initialMode: initial,
            device: environment.device,
            settings: CaptureSettings(
                autoCapture: autoCapture,
                shotHaptics: shotHaptics,
                tipsDismissed: tipsDismissed,
                reviewDefault: CaptureReviewChoice(settingValue: processingQuality)),
            driver: driver,
            freeBytes: { CaptureMonitors.freeBytes(at: root) },
            announce: environment.announce,
            onClose: onClose)
        self.model = model
        UIApplication.shared.isIdleTimerDisabled = true
        model.start()
        if environment.monitorsDevice {
            let monitors = CaptureMonitors(libraryRoot: root)
            monitors.start(reportingTo: model)
            self.monitors = monitors
        }
    }
}

/// The step on screen, with the pause screens, the tips sheet and the cancel dialog.
struct CaptureStageView: View {
    @Bindable var model: CaptureModel
    let onTipsDismissedForever: () -> Void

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
        .accessibilityAction(.magicTap) {
            if model.step == .capturing { model.togglePause() }
        }
        .sheet(isPresented: Binding(get: { model.showsTips }, set: { model.setTipsVisible($0) })) {
            CaptureTipsSheet(
                onDone: { model.setTipsVisible(false) },
                onDontShowAgain: {
                    onTipsDismissedForever()
                    model.setTipsVisible(false)
                })
        }
        .confirmationDialog(
            Text(CaptureL10n.cancelQuestion), isPresented: $asksToCancel, titleVisibility: .visible
        ) {
            Button(role: .destructive) { model.discard() } label: { Text(CaptureL10n.deleteCapture) }
            if model.shots > 0, model.isSessionAlive, model.step != .review {
                Button { model.goToReview() } label: { Text(CaptureL10n.finishCapture) }
            }
            Button(role: .cancel) {} label: { Text(CaptureL10n.keepCapturing) }
        } message: {
            Text(CaptureL10n.framesWillBeDeleted(max(model.shots, model.framesOnDisk)))
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.step {
        case .starting:
            CaptureStartingOverlay(model: model, onClose: requestClose)
        case .aiming:
            CaptureAimingOverlay(model: model, onClose: requestClose)
        case .detecting:
            CaptureDetectingOverlay(model: model, onClose: requestClose)
        case .capturing:
            CaptureCapturingHUD(model: model, onClose: requestClose)
        case .betweenPasses:
            CaptureBetweenPassesView(model: model, onClose: requestClose)
        case .review:
            CaptureReviewView(model: model, onClose: requestClose)
        case .saving:
            CaptureSavingView()
        case .failed(let failure):
            failureState(failure)
        case .noRoom:
            InterruptState(
                systemImage: "folder", tint: .stateWarning,
                title: Text(CaptureL10n.noRoomTitle),
                message: Text(CaptureL10n.noRoomMessage(
                    CaptureLimits.storageStopBytes.formatted(.byteCount(style: .file)))),
                actionTitle: Text(CaptureL10n.tryAgain), action: model.retryStart,
                secondaryActionTitle: Text(CaptureL10n.backToLibrary), secondaryAction: model.discard,
                onClose: model.discard)
        case .closed:
            Color.clear
        }
    }

    /// X: straight out when nothing was shot, else ask.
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
            InterruptState(.call, action: model.continueCapture, onClose: requestClose)
        case .overheated:
            InterruptState(.thermalCritical, onClose: requestClose)
        case .cameraBusy:
            InterruptState(.cameraBusy, action: model.retryCamera, onClose: requestClose)
        case .storageFull:
            storageFullState
        case .user, .background, .inactive, .tips:
            CapturePauseView(model: model, onCancel: requestClose)
        }
    }

    private var storageFullState: some View {
        let hasShots = model.shots > 0
        let actionTitle: LocalizedStringResource = hasShots ? CaptureL10n.finishCapture : CaptureL10n.close
        let action: () -> Void = hasShots ? model.goToReview : model.discard
        return InterruptState(
            systemImage: "folder", tint: .stateWarning,
            title: Text(CaptureL10n.storageFullTitle),
            message: Text(CaptureL10n.storageFullMessage(model.shots)),
            actionTitle: Text(actionTitle),
            action: action,
            onClose: requestClose)
    }

    @ViewBuilder
    private func failureState(_ failure: CaptureSessionFailure) -> some View {
        let frames = model.framesAtFailure
        let title = Self.failureTitle(failure)
        let symbol = Self.failureSymbol(failure)
        if frames > 0 {
            // The frames are on disk: save them (S11 without the point cloud) or cancel.
            InterruptState(
                systemImage: symbol, tint: .stateWarning,
                title: Text(title),
                message: Text(CaptureL10n.failureKeptFrames(frames)),
                actionTitle: Text(CaptureL10n.saveWhatWasCaptured),
                action: model.keepFramesAfterFailure,
                secondaryActionTitle: Text(CaptureL10n.cancelCapture),
                secondaryAction: requestClose,
                onClose: requestClose)
        } else {
            InterruptState(
                systemImage: symbol, tint: .stateWarning,
                title: Text(title),
                message: Text(CaptureL10n.failureNoFrames),
                actionTitle: Text(CaptureL10n.close),
                action: model.discard,
                onClose: model.discard)
        }
    }

    static func failureTitle(_ failure: CaptureSessionFailure) -> LocalizedStringResource {
        switch failure {
        case .insufficientStorage: CaptureL10n.storageFullTitle
        case .sensorFailed: CaptureL10n.cameraStoppedTitle
        case .trackingFailed: CaptureL10n.trackingLostTitle
        case .cancelled, .directoryNotEmpty, .other: CaptureL10n.interruptedTitle
        }
    }

    static func failureSymbol(_ failure: CaptureSessionFailure) -> String {
        switch failure {
        case .insufficientStorage: "folder"
        case .sensorFailed: "camera"
        case .trackingFailed, .cancelled, .directoryNotEmpty, .other: "exclamationmark.triangle"
        }
    }
}

/// S09 pause (sheet 9, left): the pass, the frames kept, continue / end the pass / cancel.
struct CapturePauseView: View {
    let model: CaptureModel
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: Spacing.x4) {
            Spacer(minLength: Spacing.x8)
            VStack(spacing: Spacing.x2) {
                Text(model.progress, format: .percent.precision(.fractionLength(0)))
                    .font(Typography.largeTitle)
                    .monospacedDigit()
                    .foregroundStyle(.token(.fgPrimary))
                    .accessibilityHidden(true)
                Text(verbatim: String(localized: status) + " · " + String(localized: CaptureL10n.framesSaved(model.shots)))
                    .font(Typography.subheadline)
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.token(.fgSecondary))
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Spacing.x8)
            VStack(spacing: Spacing.x3) {
                Button(action: model.continueCapture) {
                    Label { Text(CaptureL10n.continueAction) } icon: { Image(systemName: "play.fill") }
                }
                .buttonStyle(.primary)
                if model.mode == .object {
                    Button(action: model.endPass) { Text(CaptureL10n.endPass) }
                        .buttonStyle(.secondary)
                } else {
                    Button(action: model.goToReview) { Text(CaptureL10n.finishCapture) }
                        .buttonStyle(.secondary)
                }
                Button(action: onCancel) { Text(CaptureL10n.cancelCapture) }
                    .buttonStyle(.destructive)
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.token(.bgCapture))
    }

    private var status: LocalizedStringResource {
        model.mode == .object
            ? CaptureL10n.pausedPass(model.passes.number, of: model.passes.planned)
            : CaptureL10n.paused
    }
}

/// `finish()` and writing the bundle.
struct CaptureSavingView: View {
    @Environment(\.tokenTheme) private var theme

    var body: some View {
        VStack(spacing: Spacing.x4) {
            ProgressView()
                .controlSize(.large)
                .tint(Color(.fgPrimary, theme: theme))
            Text(CaptureL10n.savingCapture)
                .font(Typography.headline)
                .foregroundStyle(.token(.fgPrimary))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.token(.bgCapture))
        .accessibilityElement(children: .combine)
    }
}
