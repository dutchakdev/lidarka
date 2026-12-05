import Foundation

/// How a keyframe is turned to be seen upright. Keyframes keep the sensor's landscape orientation
/// (the one the intrinsics describe) however the device was held; the library card's thumbnail is
/// turned so that the world's up is the picture's top. The cases are EXIF orientations
/// (`CGImagePropertyOrientation`'s raw values).
///
/// The up comes from the keyframe's pose, not from the interface orientation: ARKit's world +Y is
/// against gravity and the camera's +x / +y are the image's right / top. So the thumbnail is right
/// on an iPad in any orientation, with rotation lock on, on an iPhone held sideways under its
/// portrait-only interface, and when the device turns mid-scan. Nothing extra is stored: every
/// capture's `frames.jsonl` already has the poses.
public enum KeyframeOrientation: UInt32, CaseIterable, Sendable {
    /// The world's up is the image's top: the sensor's own landscape (`UIInterfaceOrientation.landscapeRight`).
    case up = 1
    /// Up is the image's bottom: turned half a turn (`.landscapeLeft`).
    case down = 3
    /// Up is the image's left: turned a quarter clockwise (`.portrait`).
    case right = 6
    /// Up is the image's right: turned a quarter counter-clockwise (`.portraitUpsideDown`).
    case left = 8

    /// What a capture whose poses say nothing gets: the iPhone's portrait (the only interface
    /// orientation it has, and the thumbnail's rule before the poses were used).
    public static let portrait = KeyframeOrientation.right

    /// The camera looks within this angle of straight down or up: which edge is the top is not clear.
    public static let ambiguousTilt: Float = 25 * .pi / 180

    /// The pose's orientation; nil when the camera looks within `ambiguousTilt` of straight down or up.
    public init?(cameraToWorld pose: RigidTransform) {
        // The world's up in the camera's axes: +x is the image's right, +y its top.
        let right = pose.columns.0.y, top = pose.columns.1.y
        guard right * right + top * top >= Self.minimumInPlaneUp * Self.minimumInPlaneUp else { return nil }
        if abs(top) >= abs(right) {
            self = top > 0 ? .up : .down
        } else {
            self = right > 0 ? .left : .right
        }
    }

    /// The thumbnail's orientation for keyframe `index` of `poses` (capture order): its own; looking
    /// straight down, the nearest keyframe's that has one, earlier first (the device keeps the way it
    /// was held, as iOS keeps the last orientation while it lies flat); else `portrait`.
    public static func thumbnail(poses: [RigidTransform], index: Int) -> KeyframeOrientation {
        guard poses.indices.contains(index) else { return portrait }
        if let own = KeyframeOrientation(cameraToWorld: poses[index]) { return own }
        for distance in 1..<max(poses.count, 1) {
            for neighbour in [index - distance, index + distance] where poses.indices.contains(neighbour) {
                if let orientation = KeyframeOrientation(cameraToWorld: poses[neighbour]) { return orientation }
            }
        }
        return portrait
    }

    /// The world's up projected on the image plane is at least this long (the sine of the camera's
    /// angle from vertical).
    static let minimumInPlaneUp: Float = sinf(ambiguousTilt)
}
