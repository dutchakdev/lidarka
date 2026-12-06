import LidarkaUI
import ScanCore
import SwiftUI

// MARK: - S10 · between passes

/// S10 (sheet 10, left): the pass is done. Two equal choices: done now with a quick model, or
/// another lap for a more accurate one (a flip while it works); the other kind of lap is a link.
struct CaptureBetweenPassesView: View {
    let model: CaptureModel
    let onClose: () -> Void

    var body: some View {
        let plan = model.betweenPasses
        let wasComplete = model.passes.current.isComplete
        VStack(spacing: 0) {
            HStack {
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.circleIcon)
                    .accessibilityLabel(Text(CaptureL10n.close))
                Spacer()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.x3) {
                    FlipIllustration(isFlip: plan.lap == .flip)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Spacing.x6)
                    Label {
                        Text(verbatim: String(localized: CaptureL10n.passDone(plan.finishedPass)) + " · "
                            + String(localized: CaptureL10n.framesCount(plan.shotsInPass)))
                    } icon: {
                        Image(systemName: "checkmark")
                    }
                    .font(Typography.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.token(.fgSecondary))
                    Text(Self.title(plan, wasComplete: wasComplete))
                        .font(Typography.largeTitle)
                        .foregroundStyle(.token(.fgPrimary))
                        .accessibilityAddTraits(.isHeader)
                    Text(CaptureL10n.levelsWhy)
                        .font(Typography.body)
                        .foregroundStyle(.token(.fgSecondary))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)

            VStack(spacing: Spacing.x3) {
                PassChoiceRow(
                    systemImage: "checkmark",
                    title: Text(plan.isPlanDone ? CaptureL10n.doneFullModel : CaptureL10n.doneQuickModel),
                    detail: Text(Self.gap(plan.gap))
                ) { model.choose(.finish) }
                if let lap = plan.lap {
                    PassChoiceRow(
                        systemImage: lap == .flip ? "arrow.triangle.2.circlepath" : "arrow.up.to.line",
                        title: Text(CaptureL10n.anotherLap),
                        detail: Text(Self.gain(of: lap, plan: plan))
                    ) { model.choose(lap) }
                }
                if let other = plan.otherLap {
                    Button { model.choose(other) } label: {
                        Text(other == .flip ? CaptureL10n.otherLapFlip : CaptureL10n.otherLapHigher)
                    }
                    .buttonStyle(.text)
                }
            }
            .padding(.top, Spacing.x4)
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x2)
        .frame(maxWidth: LayoutMetrics.readableWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.token(.bgCapture))
    }

    static func title(_ plan: BetweenPassesPlan, wasComplete: Bool) -> LocalizedStringResource {
        if plan.isPlanDone { return CaptureL10n.allLapsDone }
        return wasComplete ? CaptureL10n.lapDoneWhatNext : CaptureL10n.whatNext
    }

    /// What the model so far lacks, under «Готово».
    static func gap(_ gap: BetweenPassesPlan.Gap) -> LocalizedStringResource {
        switch gap {
        case .openBottom: CaptureL10n.gapOpenBottom
        case .lessDetail: CaptureL10n.gapLessDetail
        case .nothing: CaptureL10n.gapNone
        }
    }

    /// What another lap adds, under «Ще коло».
    static func gain(of lap: BetweenPassesPlan.Choice, plan: BetweenPassesPlan) -> LocalizedStringResource {
        switch lap {
        case .flip: plan.gap == .openBottom ? CaptureL10n.lapFlipForBottom : CaptureL10n.lapFlipOtherSide
        case .higher, .finish: CaptureL10n.lapHigherNoTexture
        }
    }
}

/// «Upright ↻ on its side» (sheet 10).
private struct FlipIllustration: View {
    let isFlip: Bool

    var body: some View {
        HStack(spacing: Spacing.x8) {
            Image(systemName: "cylinder.fill")
            Image(systemName: isFlip ? "arrow.triangle.2.circlepath" : "arrow.up")
                .font(Typography.title2)
            Image(systemName: "cylinder.fill")
                .rotationEffect(.degrees(isFlip ? 90 : 0))
                .offset(y: isFlip ? 0 : -Spacing.x6)
        }
        .font(.system(size: ControlMetrics.heroIcon, weight: .light))
        .foregroundStyle(.token(.fgPrimary))
        .accessibilityHidden(true)
    }
}

/// One of S10's two choices. They look the same: neither is pushed (docs/dev/capture.md).
private struct PassChoiceRow: View {
    let systemImage: String
    let title: Text
    let detail: Text
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.x4) {
                Image(systemName: systemImage)
                    .font(Typography.headline)
                    .frame(width: Spacing.x6)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.x1 / 2) {
                    title.font(Typography.headline)
                    detail
                        .font(Typography.footnote)
                        .opacity(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(Typography.footnoteEmphasized)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(.token(.fgPrimary))
            .padding(.horizontal, Spacing.x4)
            .padding(.vertical, Spacing.x3)
            .frame(minHeight: ControlMetrics.captureTouchTarget)
            .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
            .contentShape(.rect(cornerRadius: Radius.card))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - S11 · review

/// S11 (sheet 10, right): before `finish()`. The point cloud, frames and passes, the warnings,
/// on device or later, the name; «Доснімати» / «Обробити».
struct CaptureReviewView: View {
    @Bindable var model: CaptureModel
    let onClose: () -> Void

    @FocusState private var isNameFocused: Bool

    private var frames: Int { model.isSessionAlive ? model.shots : model.framesAtFailure }
    private var passes: Int { max(model.passes.countForStats(totalShots: model.shots), frames > 0 ? 1 : 0) }
    private var wasInterrupted: Bool { !model.isSessionAlive }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.x4) {
                    pointCloud
                    stats
                    warnings
                    VStack(spacing: Spacing.x2) {
                        QualityCard(
                            systemImage: "iphone", title: Text(CaptureL10n.onDevice),
                            detail: Text(CaptureL10n.onDeviceDetail),
                            isSelected: model.reviewChoice == .onDevice
                        ) { model.reviewChoice = .onDevice }
                        QualityCard(
                            systemImage: "doc", title: Text(CaptureL10n.later),
                            detail: Text(CaptureL10n.laterDetail),
                            isSelected: model.reviewChoice == .later
                        ) { model.reviewChoice = .later }
                    }
                    nameField
                }
                .padding(.bottom, Spacing.x4)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            actions
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x2)
        .frame(maxWidth: LayoutMetrics.readableWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.token(.bgCapture))
    }

    private var header: some View {
        ZStack {
            Text(CaptureL10n.reviewTitle)
                .font(Typography.headline)
                .foregroundStyle(.token(.fgPrimary))
                .accessibilityAddTraits(.isHeader)
            HStack {
                if model.canAddShots {
                    Button(action: model.addShots) { Image(systemName: "chevron.left") }
                        .buttonStyle(.circleIcon)
                        .accessibilityLabel(Text(CaptureL10n.back))
                }
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.circleIcon)
                    .accessibilityLabel(Text(CaptureL10n.cancelCapture))
            }
        }
        .padding(.bottom, Spacing.x3)
    }

    private var pointCloud: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Radius.panel).fill(.token(.bgElevated))
            if let view = model.pointCloudView() {
                view.clipShape(.rect(cornerRadius: Radius.panel))
            } else {
                LidarDotsIllustration()
                    .frame(width: ControlMetrics.illustration)
            }
        }
        .frame(height: 220)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(CaptureL10n.pointCloud))
    }

    private var stats: some View {
        HStack {
            StatColumn(value: frames, text: CaptureL10n.framesCount(frames))
            StatColumn(value: passes, text: CaptureL10n.passesCount(passes))
        }
    }

    @ViewBuilder
    private var warnings: some View {
        let items = warningItems
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.x2) {
                ForEach(items.indices, id: \.self) { index in
                    let item = items[index]
                    Label { Text(item.text) } icon: {
                        Image(systemName: item.symbol).foregroundStyle(.token(item.tint))
                    }
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
                }
            }
        }
    }

    private var warningItems: [(symbol: String, tint: ColorToken, text: LocalizedStringResource)] {
        var items: [(symbol: String, tint: ColorToken, text: LocalizedStringResource)] = []
        if wasInterrupted {
            items.append(("info.circle", .fgSecondary, CaptureL10n.keptAfterInterruption))
        }
        if frames < CaptureReviewWarnings.fewFrames {
            items.append(("exclamationmark.triangle", .stateWarning, CaptureL10n.fewFrames))
        }
        if model.mode == .object, passes == 1 {
            items.append(("info.circle", .fgSecondary, CaptureL10n.onePassOpenBottom))
        }
        return items
    }

    private var nameField: some View {
        HStack(spacing: Spacing.x3) {
            TextField(text: $model.reviewName, prompt: Text(verbatim: model.defaultName)) {
                Text(CaptureL10n.scanName)
            }
            .font(Typography.body)
            .foregroundStyle(.token(.fgPrimary))
            .focused($isNameFocused)
            .submitLabel(.done)
            .textInputAutocapitalization(.sentences)
            Text(CaptureL10n.nameLabel)
                .font(Typography.caption)
                .foregroundStyle(.token(.fgTertiary))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Spacing.x4)
        .frame(minHeight: ControlMetrics.buttonHeight)
        .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.thumbnail))
        .onTapGesture { isNameFocused = true }
    }

    private var actions: some View {
        HStack(spacing: Spacing.x3) {
            if model.canAddShots {
                Button(action: model.addShots) { Text(CaptureL10n.addShots) }
                    .buttonStyle(.secondary)
            }
            Button(action: model.save) {
                Text(model.reviewChoice == .later ? CaptureL10n.save : CaptureL10n.process)
            }
            .buttonStyle(.primary)
        }
        .padding(.top, Spacing.x2)
    }
}

/// S11's warnings without coverage data (the API does not report it).
enum CaptureReviewWarnings {
    /// Below this many frames a model may come out incomplete.
    static let fewFrames = 30
}

/// «186 / кадрів»: the figure large, the word under it. Xcode requires a plural to show its figure,
/// so the word is the localized count without it; VoiceOver reads the whole count.
struct StatColumn: View {
    let value: Int
    let text: LocalizedStringResource

    nonisolated static func word(of count: String, value: Int) -> String {
        count.replacingOccurrences(of: String(value), with: "").trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        let count = String(localized: text)
        VStack(spacing: Spacing.x1 / 2) {
            Text(value, format: .number)
                .font(Typography.title2)
                .monospacedDigit()
                .foregroundStyle(.token(.fgPrimary))
            Text(verbatim: Self.word(of: count, value: value))
                .font(Typography.caption)
                .foregroundStyle(.token(.fgSecondary))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: count))
    }
}

/// On device / later (sheet 10): the selected one has a white outline and a check.
private struct QualityCard: View {
    let systemImage: String
    let title: Text
    let detail: Text
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.x4) {
                Image(systemName: systemImage)
                    .font(Typography.headline)
                    .frame(width: Spacing.x6)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.x1 / 2) {
                    title
                        .font(Typography.headline)
                        .foregroundStyle(.token(.fgPrimary))
                    detail
                        .font(Typography.footnote)
                        .foregroundStyle(.token(.fgSecondary))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark")
                    .font(Typography.subheadlineEmphasized)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(.token(.fgPrimary))
            .padding(.horizontal, Spacing.x4)
            .padding(.vertical, Spacing.x3)
            .frame(minHeight: ControlMetrics.captureTouchTarget)
            .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.card)
                    .strokeBorder(.token(.fgPrimary), lineWidth: isSelected ? 1.5 : 0)
            }
            .contentShape(.rect(cornerRadius: Radius.card))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}
