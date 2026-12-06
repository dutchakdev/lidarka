#if DEBUG || LIDARKA_INTERNAL
import LidarkaUI
import SwiftUI

/// Spike S2's numbers over S12, in internal builds only (Debug, TestFlight): how often the volume
/// fuses and the live mesh refreshes, the pool, the raw data, and what the last finalize took.
/// English, not localized (team tool). docs/spikes/s2-metal-tsdf.md says how to read them.
struct QuickLidarDiagnosticsView: View {
    let model: QuickLidarModel

    var body: some View {
        Text(verbatim: Self.text(model))
            .font(Typography.monoFootnote)
            .foregroundStyle(.token(.fgSecondary))
            .multilineTextAlignment(.center)
            .padding(.horizontal, Spacing.x2)
            .padding(.vertical, Spacing.x1)
            .captureGlass(in: .rect(cornerRadius: Radius.thumbnail))
            .accessibilityHidden(true)
    }

    @MainActor
    static func text(_ model: QuickLidarModel) -> String {
        var lines: [String] = []
        let stats = model.stats
        if model.isRecording {
            var rates = String(format: "fuse %.0f Hz · mesh %.0f Hz", stats.fusionRate, model.previewRate)
            if let preview = model.preview {
                rates += " · " + triangles(preview.triangles, capacity: preview.capacity)
            }
            lines.append(rates)
            let used = stats.capacity > 0 ? Double(stats.blocks) / Double(stats.capacity) : 0
            lines.append(String(
                format: "blocks %d / %d (%.0f%%) · frames %d · kf %d", stats.blocks, stats.capacity, used * 100,
                stats.recordedFrames, stats.keyframes))
        }
        if let last = QuickLidarModel.lastFinalize {
            lines.append(String(
                format: "last finalize %.1f s · %d tri · %d kf", last.seconds, last.triangles, last.keyframes))
        }
        return lines.joined(separator: "\n")
    }

    /// The live mesh's buffer: `tri 312k / 400k`; past stride 1 the stride (`tri 140k / 400k ·2`);
    /// once it is full, how much is left out (`tri 400k / 400k ·4 FULL +212k`).
    static func triangles(_ counts: MetalFusionEngine.PreviewCounts, capacity: Int) -> String {
        var line = "tri \(thousands(counts.shown)) / \(thousands(capacity))"
        if counts.stride > 1 { line += " ·\(counts.stride)" }
        return counts.isFull ? line + " FULL +\(thousands(counts.dropped))" : line
    }

    private static func thousands(_ count: Int) -> String {
        count >= 1000 ? "\(count / 1000)k" : "\(count)"
    }
}
#endif
