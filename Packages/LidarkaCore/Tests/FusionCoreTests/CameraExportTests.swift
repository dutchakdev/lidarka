import Foundation
import Testing
@testable import FusionCore

@Suite("Camera export: Nerfstudio and COLMAP")
struct CameraExportTests {
    static let intrinsics = CameraIntrinsics(fx: 1500, fy: 1501, cx: 959.5, cy: 719.5, width: 1920, height: 1440)

    static func record(_ index: Int, pose: RigidTransform, keyframe: Bool = true) -> LidarFrameRecord {
        LidarFrameRecord(index: index, time: Double(index), pose: pose, intrinsics: intrinsics, depthOffset: 0,
                         keyframe: keyframe ? "images/" + LidarCaptureFormat.keyframeName(index) : nil)
    }

    @Test func nerfstudioGetsARKitPosesAsRows() throws {
        let pose = RigidTransform.lookAt(eye: SIMD3(0.5, 1.2, 0.8), target: SIMD3(0, 1, 0))
        let data = try CameraExport.nerfstudioTransforms(records: [Self.record(1, pose: pose), Self.record(2, pose: .identity, keyframe: false)], width: 1920, height: 1440)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["camera_model"] as? String == "PINHOLE")
        #expect(json["w"] as? Int == 1920)
        #expect((json["fl_x"] as? Double).map { abs($0 - 1500) < 1e-3 } == true)
        let frames = try #require(json["frames"] as? [[String: Any]])
        #expect(frames.count == 1)
        #expect(frames[0]["file_path"] as? String == "images/kf-000001.jpg")
        let matrix = try #require(frames[0]["transform_matrix"] as? [[Double]])
        #expect(matrix.count == 4)
        #expect(matrix[3] == [0, 0, 0, 1])
        // Column 3 is the camera position; column 2 points backwards (+z back).
        #expect(abs(matrix[0][3] - 0.5) < 1e-6 && abs(matrix[1][3] - 1.2) < 1e-6 && abs(matrix[2][3] - 0.8) < 1e-6)
        let back = SIMD3<Float>(Float(matrix[0][2]), Float(matrix[1][2]), Float(matrix[2][2]))
        #expect(dot(back, normalized(SIMD3(0.5, 0.2, 0.8))) > 0.999)
    }

    @Test func colmapFlipsToComputerVisionAxes() throws {
        let files = CameraExport.colmapText(records: [Self.record(1, pose: .identity)], width: 1920, height: 1440)
        #expect(files.map(\.name) == ["cameras.txt", "images.txt", "points3D.txt"])
        let cameras = files[0].contents.split(separator: "\n").filter { !$0.hasPrefix("#") }
        #expect(cameras == ["1 PINHOLE 1920 1440 1500 1501 959.5 719.5"])
        let images = files[1].contents.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("#") }
        // ARKit's identity camera looks down −z with +y up: in COLMAP that is a half turn about x.
        #expect(images.first == "1 0 1 0 0 0 0 0 1 kf-000001.jpg")
    }

    @Test func colmapTranslationIsWorldToCamera() throws {
        // A camera 2 m along +z looking at the origin: in COLMAP the origin is 2 m in front (+z).
        let pose = RigidTransform(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)), translation: SIMD3(0, 0, 2))
        let files = CameraExport.colmapText(records: [Self.record(1, pose: pose)], width: 1920, height: 1440)
        let line = try #require(files[1].contents.split(separator: "\n").first { !$0.hasPrefix("#") })
        let fields = line.split(separator: " ")
        #expect(fields[5...7] == ["0", "0", "2"])
    }

    @Test func quaternionsAreUnitWithNonNegativeW() {
        for yaw in stride(from: Float(-3), through: 3, by: 0.5) {
            let pose = KeyframesTests.pose(yaw: yaw)
            let q = CameraExport.quaternion(pose)
            #expect(abs(q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z - 1) < 1e-5)
            #expect(q.w >= 0)
            // A turn about y: (cos(θ/2), 0, sin(θ/2), 0) up to sign.
            #expect(abs(q.x) < 1e-5 && abs(q.z) < 1e-5)
            #expect(abs(abs(q.y) - abs(sinf(yaw / 2))) < 1e-4)
        }
    }

    @Test func numbersAreShortAndLocaleFree() {
        #expect(CameraExport.number(1.5) == "1.5")
        #expect(CameraExport.number(2) == "2")
        #expect(CameraExport.number(-0.0000001) == "-0.0000001")
        #expect(CameraExport.number(-0.00000001) == "0")
    }
}
