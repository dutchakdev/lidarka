import CoreVideo
import Foundation
import FusionCore
import Metal
import MeshCore
import SwiftUI
import Testing
@testable import Lidarka

/// Quick LiDAR's camera in the tests: records the calls, sends the frames the test makes.
@MainActor
final class FakeQuickLidarSession: QuickLidarSessionDriving {
    private(set) var calls: [String] = []
    private var frames: (@Sendable (QuickLidarFrame) -> Void)?
    private var events: (@MainActor (QuickLidarSessionEvent) -> Void)?

    func start(frames: @escaping @Sendable (QuickLidarFrame) -> Void, events: @escaping @MainActor (QuickLidarSessionEvent) -> Void) {
        calls.append("start")
        self.frames = frames
        self.events = events
    }

    func pause() { calls.append("pause") }
    func resume() { calls.append("resume") }
    func stop() { calls.append("stop") }

    func cameraView(preview: QuickLidarPreview?) -> AnyView {
        AnyView(Color.black)
    }

    /// ARKit's classified mesh the fake hands over at «Стоп»; nil (the default) is a capture without
    /// one, as every user's.
    var sceneMesh: ClassifiedSceneMesh?

    var sceneMeshCounts: QuickLidarSceneMeshCounts? {
        sceneMesh.map { QuickLidarSceneMeshCounts(anchors: $0.anchors.count, retired: 0, faces: $0.faceCount) }
    }

    func sceneMeshSnapshot() -> QuickLidarSceneMeshSnapshot? {
        guard let sceneMesh, let counts = sceneMeshCounts else { return nil }
        calls.append("sceneMesh")
        return QuickLidarSceneMeshSnapshot(counts: counts) { sceneMesh }
    }

    func send(_ frame: QuickLidarFrame) {
        frames?(frame)
    }

    func send(_ event: QuickLidarSessionEvent) {
        events?(event)
    }
}

/// A 30 cm box on a floor, seen by an iPhone-like LiDAR and a small colour camera.
enum QuickLidarFixtures {
    static let hasMetal = MTLCreateSystemDefaultDevice() != nil

    static let scene = SyntheticScene([
        .box(min: SIMD3(-0.15, 0.85, -0.15), max: SIMD3(0.15, 1.15, 0.15)),
        .floor(height: 0.85),
    ])
    static let target = SIMD3<Float>(0, 1, 0)
    /// The colour camera, small so the tests stay quick.
    static let colour = CameraIntrinsics.lidarDepth.scaled(toWidth: 320, height: 240)

    /// The camera on a slow walk around the box: 3° and 0.2 s a frame (keyframes need slow motion).
    static func pose(_ index: Int) -> RigidTransform {
        let angle = Float(index) * 3 * .pi / 180
        let eye = target + SIMD3(0.7 * cosf(angle), 0.35, 0.7 * sinf(angle))
        return RigidTransform.lookAt(eye: eye, target: target)
    }

    static func frame(_ index: Int, tracking: QuickLidarTracking = .normal, withImage: Bool = true) -> QuickLidarFrame {
        let pose = pose(index)
        let depth = scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, timestamp: Double(index) * 0.2)
        let image = withImage ? pixelBuffer(scene.colorImage(intrinsics: colour, cameraToWorld: pose)) : nil
        return QuickLidarFrame(depth: depth, colorIntrinsics: colour, tracking: tracking, image: image.map(SendablePixelBuffer.init))
    }

    /// Looking straight up at nothing: no depth anywhere.
    static func skyFrame(time: Double) -> QuickLidarFrame {
        let pose = RigidTransform.lookAt(eye: SIMD3(2, 1, 2), target: SIMD3(2.001, 5, 2))
        let depth = scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, timestamp: time)
        return QuickLidarFrame(depth: depth, colorIntrinsics: colour, tracking: .normal, image: nil)
    }

    /// BGRA, like a camera buffer Core Image reads.
    static func pixelBuffer(_ image: RGBAImage) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA, attributes, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<image.height {
            for x in 0..<image.width {
                let c = image.texel(x, y)
                let p = base + y * stride + x * 4
                p[0] = c.z
                p[1] = c.y
                p[2] = c.x
                p[3] = 255
            }
        }
        return buffer
    }

    static func temporaryDirectory(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appending(path: "\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
    }
}

/// Waits for an asynchronous condition (the fusion queue publishes through the main actor).
@MainActor
func eventually(timeout: Duration = .seconds(30), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition() {
        if clock.now > deadline { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}
