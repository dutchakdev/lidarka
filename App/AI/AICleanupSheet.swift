import FusionCore
import LidarkaUI
import ScanCore
import SwiftUI

/// «AI-обробка» from the viewer (docs/dev/ai-cleanup.md): what it does and that it stays on the device,
/// then, depending on `AICleanupAvailability`, early access with the way to support, the one reason
/// this scan can't, or «Почати»; the run's progress with «Скасувати»; what it did. Can't be swiped
/// away while it runs.
struct AICleanupSheet: View {
    let text: AIText
    let item: LibraryScan
    let availability: AICleanupAvailability
    let model: AICleanupModel
    /// A new version was saved: the viewer shows it.
    let onSaved: @MainActor () async -> Void
    /// «Про підтримку»: the sheet closes and the Support screen opens.
    let onSupport: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.x5) {
                    content
                }
                .frame(maxWidth: LayoutMetrics.readableWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(Spacing.screenMargin)
            }
            .background(.token(.bgPrimary))
            .navigationTitle(Text(text.title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !model.isRunning {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel(Text(ViewerL10n.close))
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(model.isRunning ? .hidden : .visible)
        .interactiveDismissDisabled(model.isRunning)
        .onDisappear { model.reset() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            before
        case .running(let stage):
            running(stage, cancelling: false)
        case .cancelling:
            running(.preparing, cancelling: true)
        case .finished(let result):
            finished(result)
        case .failed(let failure):
            failed(failure)
        case .cancelled:
            Text(text.cancelled)
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgSecondary))
            before
        }
    }

    // MARK: Before it runs

    @ViewBuilder
    private var before: some View {
        explanation
        switch availability {
        case .hidden:
            EmptyView()
        case .earlyAccess:
            VStack(alignment: .leading, spacing: Spacing.x3) {
                Label { Text(text.earlyAccess) } icon: { Image(systemName: "heart") }
                    .font(Typography.headline)
                    .foregroundStyle(.token(.fgPrimary))
                Text(text.earlyAccessNote)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
                Button(action: onSupport) {
                    Text(text.aboutSupport)
                }
                .buttonStyle(.secondary)
            }
        case .unavailable(let reason):
            Banner(.info, title: Text(text.reason(reason)))
        case .ready:
            VStack(alignment: .leading, spacing: Spacing.x3) {
                Text(text.takesAWhile)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
                Button {
                    start()
                } label: {
                    Text(text.start)
                }
                .buttonStyle(.primary)
            }
        }
    }

    /// What it does, and once: on the device, offline.
    private var explanation: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            Image(systemName: "wand.and.stars")
                .font(Typography.title2)
                .foregroundStyle(.token(.fgPrimary))
                .accessibilityHidden(true)
            Text(text.whatItDoes)
                .font(Typography.body)
                .foregroundStyle(.token(.fgPrimary))
            Label { Text(text.onDevice) } icon: { Image(systemName: "lock.shield") }
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgSecondary))
        }
        .padding(Spacing.x4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
        .accessibilityElement(children: .combine)
    }

    // MARK: While it runs

    private func running(_ stage: AICleanupStage, cancelling: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.x4) {
            if let fraction = stage.fraction, !cancelling {
                ProgressView(value: fraction)
                    .tint(Color.token(.accent))
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
            Text(cancelling ? text.cancelling : text.stage(stage))
                .font(Typography.subheadline)
                .foregroundStyle(.token(.fgSecondary))
                .monospacedDigit()
                .accessibilityAddTraits(.updatesFrequently)
            Text(text.takesAWhile)
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgSecondary))
            Button(role: .cancel) {
                model.cancel()
            } label: {
                Text(ViewerL10n.cancel)
            }
            .buttonStyle(.secondary)
            .disabled(cancelling)
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: What it did

    @ViewBuilder
    private func finished(_ result: AICleanupResult) -> some View {
        let summary = result.summary
        VStack(alignment: .leading, spacing: Spacing.x3) {
            switch summary.outcome {
            case .cutOut:
                Label { Text(text.cutOutTitle) } icon: { Image(systemName: "checkmark.circle") }
                    .font(Typography.title3)
                Text(text.cutOutMessage(Double(summary.removedShare).formatted(.percent.precision(.fractionLength(0)))))
                    .font(Typography.body)
            case .cleaned:
                Label { Text(text.cleanedTitle) } icon: { Image(systemName: "checkmark.circle") }
                    .font(Typography.title3)
                ForEach(Array(Self.changes(summary, text: text).enumerated()), id: \.offset) { _, line in
                    Label { Text(line) } icon: { Image(systemName: "checkmark") }
                        .font(Typography.body)
                }
            case .nothingToClean:
                Label { Text(text.nothingToCleanTitle) } icon: { Image(systemName: "info.circle") }
                    .font(Typography.title3)
                Text(text.nothingToCleanMessage)
                    .font(Typography.body)
            case .nothingFound:
                Label { Text(text.nothingFoundTitle) } icon: { Image(systemName: "info.circle") }
                    .font(Typography.title3)
                Text(text.nothingFoundMessage)
                    .font(Typography.body)
            }
            if result.saved != nil {
                Text(text.savedAsNewVersion)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }
            Button {
                dismiss()
            } label: {
                Text(ViewerL10n.done)
            }
            .buttonStyle(.primary)
        }
        .foregroundStyle(.token(.fgPrimary))
    }

    private func failed(_ failure: AICleanupFailure) -> some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            switch failure {
            case .unavailable(let reason):
                Banner(.info, title: Text(text.reason(reason)))
            case .failed:
                Banner(.warning, title: Text(text.failedTitle), message: Text(text.failedMessage))
            case .saveFailed:
                Banner(.warning, title: Text(text.failedTitle), message: Text(text.saveFailedMessage))
            }
            Button {
                dismiss()
            } label: {
                Text(ViewerL10n.close)
            }
            .buttonStyle(.secondary)
        }
    }

    /// The space's changes, one line each, only what happened.
    static func changes(_ summary: AICleanupSummary, text: AIText) -> [LocalizedStringResource] {
        var lines: [LocalizedStringResource] = []
        if summary.peopleRemoved { lines.append(text.peopleRemoved) }
        if summary.movingThingsRemoved { lines.append(text.movingThingsRemoved) }
        if summary.surfacesStraightened { lines.append(text.surfacesStraightened) }
        if summary.holesFilled > 0 { lines.append(text.holesFilled(summary.holesFilled)) }
        if summary.looseBitsRemoved { lines.append(text.looseBitsRemoved) }
        return lines
    }

    // MARK: Actions

    private func start() {
        let model = model, item = item, onSaved = onSaved, text = text
        Task {
            let saved = await model.start(item)
            switch model.phase {
            case .finished(let result):
                Announcer.post(String(localized: Self.title(of: result, text: text)))
            case .cancelled:
                Announcer.post(String(localized: text.cancelled))
            default:
                break
            }
            if saved { await onSaved() }
        }
    }

    static func title(of result: AICleanupResult, text: AIText) -> LocalizedStringResource {
        switch result.summary.outcome {
        case .cutOut: text.cutOutTitle
        case .cleaned: text.cleanedTitle
        case .nothingToClean: text.nothingToCleanTitle
        case .nothingFound: text.nothingFoundTitle
        }
    }
}
