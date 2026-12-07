import Foundation
import MeshCore

/// Quick LiDAR's texture plan from a capture: which keyframes the finalize scores and with what
/// options. The app's finalize (`QuickLidarModelWriter`) and `lidarka-replay` both plan through
/// here, so a replay on Linux shows the texture the phone made.
public enum QuickLidarTexturing {
    /// The capture's keyframes the plan scores: all of them, or `QuickLidarPolicy.maxScoredKeyframes`
    /// evenly spread when there are more. The plan itself chooses which to use
    /// (`QuickLidarPolicy.maxTextureKeyframes`, for coverage).
    public static func keyframes(from reader: LidarCaptureReader?) -> [(keyframe: TextureKeyframe, image: URL)] {
        (try? reader?.textureKeyframes(limit: QuickLidarPolicy.maxScoredKeyframes)) ?? []
    }

    /// The atlas options for a scan's detail.
    public static func options(_ detail: QuickLidarDetail) -> TextureAtlas.Options {
        TextureAtlas.Options(atlasSize: QuickLidarPolicy.atlasSize(detail), maxKeyframes: QuickLidarPolicy.maxTextureKeyframes(detail))
    }
}
