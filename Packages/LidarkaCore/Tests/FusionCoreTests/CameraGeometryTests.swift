import Foundation
import Testing
@testable import FusionCore

@Suite("Camera geometry: rigid transforms, ARKit axes, intrinsics")
struct CameraGeometryTests {
    static func close(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ tolerance: Float = 1e-5) -> Bool {
        length(a - b) <= tolerance
    }

    @Test func inverseUndoesTheTransform() {
        let pose = RigidTransform.lookAt(eye: SIMD3(0.4, 1.2, -0.7), target: SIMD3(0, 0.3, 0.2))
        let point = SIMD3<Float>(0.3, -0.2, 1.1)
        #expect(Self.close(pose.inverse.apply(pose.apply(point)), point))
        #expect(Self.close(pose.composed(with: pose.inverse).apply(point), point))
    }

    @Test func columnMajorRoundTripsLikeSimdFloat4x4() throws {
        let pose = RigidTransform.lookAt(eye: SIMD3(1, 2, 3), target: .zero)
        let values = pose.columnMajor
        #expect(values.count == 16)
        #expect(values[12] == 1 && values[13] == 2 && values[14] == 3 && values[15] == 1)
        let back = try #require(RigidTransform(columnMajor: values))
        #expect(back == pose)
        #expect(RigidTransform(columnMajor: [1, 2]) == nil)
        #expect(pose.rows[0][3] == 1 && pose.rows[1][3] == 2 && pose.rows[2][3] == 3)
    }

    @Test func lookAtFacesTheTargetAlongMinusZ() {
        let pose = RigidTransform.lookAt(eye: SIMD3(0, 0, 2), target: .zero)
        #expect(Self.close(pose.forward, SIMD3(0, 0, -1)))
        #expect(Self.close(pose.columns.1, SIMD3(0, 1, 0)))
        // The target is straight ahead: camera space (0, 0, −2).
        #expect(Self.close(pose.inverse.apply(.zero), SIMD3(0, 0, -2)))
    }

    @Test func projectAndUnprojectAgree() throws {
        let k = CameraIntrinsics.lidarDepth
        let point = k.unproject(u: 40, v: 150, depth: 1.7)
        let projected = try #require(k.project(point))
        #expect(abs(projected.pixel.x - 40) < 1e-4)
        #expect(abs(projected.pixel.y - 150) < 1e-4)
        #expect(abs(projected.depth - 1.7) < 1e-6)
        // Up in camera space is up in the image (smaller v).
        let above = try #require(k.project(SIMD3(0, 0.1, -1)))
        #expect(above.pixel.y < k.cy)
        #expect(k.project(SIMD3(0, 0, 1)) == nil)
    }

    @Test func scalingKeepsPixelCentresAligned() {
        let color = CameraIntrinsics.wideColor
        #expect(color.width == 1920 && color.height == 1440)
        let depth = color.scaled(toWidth: 256, height: 192)
        #expect(abs(depth.cx - CameraIntrinsics.lidarDepth.cx) < 1e-3)
        #expect(abs(depth.fx - CameraIntrinsics.lidarDepth.fx) < 1e-3)
        // The same ray lands on corresponding continuous coordinates at both resolutions.
        let ray = SIMD3<Float>(0.21, -0.13, -1)
        let a = color.project(ray)!.pixel + 0.5
        let b = depth.project(ray)!.pixel + 0.5
        #expect(abs(a.x / 1920 - b.x / 256) < 1e-5)
        #expect(abs(a.y / 1440 - b.y / 192) < 1e-5)
    }

    @Test func nearestPixelRoundsHalfUp() {
        #expect(nearestPixel(SIMD2(2.49, 3.5)) == SIMD2(2, 4))
        #expect(nearestPixel(SIMD2(-0.5, -0.51)) == SIMD2(0, -1))
    }

    @Test func rotationAngleMeasuresTurn() {
        let a = RigidTransform.lookAt(eye: .zero, target: SIMD3(0, 0, -1))
        let b = RigidTransform.lookAt(eye: .zero, target: SIMD3(1, 0, -1))
        #expect(abs(a.rotationAngle(to: b) - .pi / 4) < 1e-4)
        #expect(a.rotationAngle(to: a) < 1e-3)
    }
}
