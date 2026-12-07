import Foundation
import MeshCore

/// Quick LiDAR's texture plan from a capture: which keyframes the finalize scores and with what
/// options. The app's finalize (`QuickLidarModelWriter`) and `lidarka-replay` both plan through
/// here, so a replay on Linux shows the texture the phone made.
public enum QuickLidarTexturing {
    /// The capture's keyframes the plan scores: all of them, or `QuickLidarPolicy.maxScoredKeyframes`
    /// evenly spread when there are more. The plan itself chooses which to use
    /// (`QuickLidarPolicy.maxTextureKeyframes`, for coverage).
    /// Keyframes of frames held after a pose jump (`held`, by default `QuickLidarReplay.heldRecords`)
    /// are left out, as the fusion left them out: their poses may be off. A version 2 capture has
    /// none (the live capture takes no keyframe while it holds); a version 1 capture may.
    public static func keyframes(from reader: LidarCaptureReader?, skipping held: Set<Int>? = nil) -> [(keyframe: TextureKeyframe, image: URL)] {
        guard let reader else { return [] }
        return (try? reader.textureKeyframes(limit: QuickLidarPolicy.maxScoredKeyframes, skipping: held ?? QuickLidarReplay.heldRecords(reader))) ?? []
    }

    /// The atlas options for a scan's detail.
    public static func options(_ detail: QuickLidarDetail) -> TextureAtlas.Options {
        TextureAtlas.Options(atlasSize: QuickLidarPolicy.atlasSize(detail), maxKeyframes: QuickLidarPolicy.maxTextureKeyframes(detail))
    }
}
