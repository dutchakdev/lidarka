import Foundation
import Testing
@testable import FusionCore

@Suite("Keyframe orientation: the thumbnail's up from the pose")
struct KeyframeOrientationTests {
    /// The device turned clockwise (as its user sees it) by `roll` from the sensor's landscape,
    /// tilted down by `pitch`, facing `yaw` around the world's up.
    static func pose(roll: Float, pitch: Float = 0, yaw: Float = 0) -> RigidTransform {
        let (cr, sr) = (cosf(roll), sinf(roll))
        let rolled = RigidTransform(columns: (SIMD3(cr, -sr, 0), SIMD3(sr, cr, 0), SIMD3(0, 0, 1)), translation: .zero)
        let (cp, sp) = (cosf(pitch), sinf(pitch))
        let tilted = RigidTransform(columns: (SIMD3(1, 0, 0), SIMD3(0, cp, -sp), SIMD3(0, sp, cp)), translation: .zero)
        let (cy, sy) = (cosf(yaw), sinf(yaw))
        let turned = RigidTransform(columns: (SIMD3(cy, 0, -sy), SIMD3(0, 1, 0), SIMD3(sy, 0, cy)), translation: SIMD3(0.3, 1.2, -0.5))
        return turned.composed(with: tilted.composed(with: rolled))
    }

    static let degree = Float.pi / 180

    /// Interface orientation → the device's roll from the sensor's landscape → EXIF orientation.
    static let interfaceOrientations: [(name: String, roll: Float, expected: KeyframeOrientation)] = [
        ("landscapeRight", 0, .up),
        ("portrait", 90 * degree, .right),
        ("landscapeLeft", 180 * degree, .down),
        ("portraitUpsideDown", 270 * degree, .left),
    ]

    @Test func theRawValuesAreEXIFOrientations() {
        #expect(KeyframeOrientation.up.rawValue == 1)
        #expect(KeyframeOrientation.down.rawValue == 3)
        #expect(KeyframeOrientation.right.rawValue == 6)
        #expect(KeyframeOrientation.left.rawValue == 8)
        #expect(KeyframeOrientation.portrait == .right)
    }

    @Test(arguments: interfaceOrientations.indices)
    func eachWayTheDeviceIsHeldTurnsTheKeyframeUpright(_ i: Int) {
        let (name, roll, expected) = Self.interfaceOrientations[i]
        // Level, looking down at a table, any heading, a hand that is not quite straight.
        for pitch: Float in [0, 30 * Self.degree, 60 * Self.degree, -20 * Self.degree] {
            for yaw: Float in [0, 1, 2.5, -2] {
                for wobble: Float in [-30 * Self.degree, 0, 30 * Self.degree] {
                    let pose = Self.pose(roll: roll + wobble, pitch: pitch, yaw: yaw)
                    #expect(KeyframeOrientation(cameraToWorld: pose) == expected, "\(name) pitch \(pitch) yaw \(yaw) wobble \(wobble)")
                }
            }
        }
    }

    @Test func lookingStraightDownOrUpSaysNothing() {
        for roll: Float in [0, 90 * Self.degree, 180 * Self.degree] {
            #expect(KeyframeOrientation(cameraToWorld: Self.pose(roll: roll, pitch: 90 * Self.degree)) == nil)
            #expect(KeyframeOrientation(cameraToWorld: Self.pose(roll: roll, pitch: 70 * Self.degree)) == nil)
            #expect(KeyframeOrientation(cameraToWorld: Self.pose(roll: roll, pitch: -80 * Self.degree)) == nil)
            #expect(KeyframeOrientation(cameraToWorld: Self.pose(roll: roll, pitch: 60 * Self.degree)) != nil)
        }
    }

    @Test func theThumbnailTakesItsOwnKeyframesOrientation() {
        let poses = [Self.pose(roll: 0), Self.pose(roll: 0), Self.pose(roll: 90 * Self.degree), Self.pose(roll: 180 * Self.degree)]
        #expect(KeyframeOrientation.thumbnail(poses: poses, index: 3) == .down)
        #expect(KeyframeOrientation.thumbnail(poses: poses, index: 2) == .right)
        #expect(KeyframeOrientation.thumbnail(poses: poses, index: 0) == .up)
    }

    @Test func lookingStraightDownTheNearestKeyframeDecidesEarlierFirst() {
        let down = 88 * Self.degree
        let poses = [
            Self.pose(roll: 0), Self.pose(roll: 270 * Self.degree), Self.pose(roll: 0, pitch: down),
            Self.pose(roll: 0, pitch: down), Self.pose(roll: 180 * Self.degree), Self.pose(roll: 90 * Self.degree),
        ]
        // Index 3: two away is index 1 (earlier) and 5 (later), but index 4 is one away.
        #expect(KeyframeOrientation.thumbnail(poses: poses, index: 3) == .down)
        // Index 2: one away both ways, index 1 is earlier.
        #expect(KeyframeOrientation.thumbnail(poses: poses, index: 2) == .left)
    }

    @Test func withoutAnythingToGoOnTheThumbnailIsPortrait() {
        let flat = [Self.pose(roll: 0, pitch: 89 * Self.degree), Self.pose(roll: 0, pitch: -89 * Self.degree)]
        #expect(KeyframeOrientation.thumbnail(poses: flat, index: 1) == .portrait)
        #expect(KeyframeOrientation.thumbnail(poses: [], index: 0) == .portrait)
        #expect(KeyframeOrientation.thumbnail(poses: [Self.pose(roll: 0)], index: 4) == .portrait)
        #expect(KeyframeOrientation.thumbnail(poses: [Self.pose(roll: 0, pitch: 89 * Self.degree)], index: 0) == .portrait)
    }

    @Test func aLookAtCameraIsLandscape() {
        // The synthetic scenes' cameras (and the app tests' fake one) keep the world's up: landscape.
        let pose = RigidTransform.lookAt(eye: SIMD3(0.7, 1.35, 0), target: SIMD3(0, 1, 0))
        #expect(KeyframeOrientation(cameraToWorld: pose) == .up)
    }
}
