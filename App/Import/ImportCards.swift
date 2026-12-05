import LidarkaUI
import SwiftUI

/// S28 · the import in progress (sheet 17, left): the file, what is in it, the progress, and that
/// the viewer opens next.
struct ImportProgressCard: View {
    let progress: ImportModel.Progress

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            HStack(spacing: Spacing.x3) {
                Image(systemName: "cube")
                    .font(Typography.title3)
                    .foregroundStyle(.token(.fgSecondary))
                    .frame(width: 56, height: 56)
                    .background(.token(.bgSecondary), in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.x1) {
                    Text(verbatim: progress.fileName)
                        .font(Typography.headline)
                        .foregroundStyle(.token(.fgPrimary))
                        .lineLimit(2)
                    if let summary = progress.summary {
                        Text(ViewerL10n.importSummary(summary))
                            .font(Typography.footnote)
                            .foregroundStyle(.token(.fgSecondary))
                    }
                }
            }
            ProgressBar(value: progress.fraction)
            Text(ViewerL10n.importProgress(Int((progress.fraction * 100).rounded())))
                .font(Typography.caption)
                .foregroundStyle(.token(.fgSecondary))
        }
        .padding(Spacing.cardPadding + Spacing.x1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card, style: .continuous))
        .elevation(Elevation.raised)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// S28 · an import that failed (sheet 17): what and why in two sentences, one way out.
struct ImportProblemCard: View {
    let problem: ImportModel.Problem
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            Label {
                Text(ViewerL10n.title(of: problem.failure))
                    .font(Typography.headline)
                    .foregroundStyle(.token(.fgPrimary))
            } icon: {
                Image(systemName: "xmark.circle")
                    .foregroundStyle(.token(.stateDanger))
            }
            Text(ViewerL10n.message(of: problem.failure, fileName: problem.fileName))
                .font(Typography.subheadline)
                .foregroundStyle(.token(.fgSecondary))
            Button(action: onDismiss) {
                Text(ViewerL10n.gotIt)
            }
            .buttonStyle(.secondary(size: .compact))
            .fixedSize()
        }
        .padding(Spacing.cardPadding + Spacing.x1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card, style: .continuous))
        .elevation(Elevation.raised)
        .accessibilityElement(children: .contain)
    }
}
