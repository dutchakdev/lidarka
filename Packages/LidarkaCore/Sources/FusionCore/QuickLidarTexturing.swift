import Foundation
import MeshCore

/// Quick LiDAR's texture plan from a capture: which keyframes the finalize scores and with what
/// options. The app's finalize (`QuickLidarModelWriter`) and `lidarka-replay` both plan through
/// here, so a replay on Linux shows the texture the phone made.
public enum QuickLidarTexturing {
    /// The capture's texture keyframes, at most `QuickLidarPolicy.maxTextureKeyframes`, evenly spread.
    public static func keyframes(from reader: LidarCaptureReader?) -> [(keyframe: TextureKeyframe, image: URL)] {
        guard let all = try? reader?.textureKeyframes(), !all.isEmpty
        else { return [] }
        let limit = QuickLidarPolicy.maxTextureKeyframes
        guard all.count > limit else { return all }
        return (0..<limit).map { all[$0 * all.count / limit] }
    }

    /// The atlas options for a scan's detail.
    public static func options(_ detail: QuickLidarDetail) -> TextureAtlas.Options {
        TextureAtlas.Options(atlasSize: QuickLidarPolicy.atlasSize(detail))
    }
}
