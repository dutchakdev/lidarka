import CoreGraphics
import Foundation
import FusionCore
import MeshCore
import Testing
@testable import LidarkaAI

/// Spike S-AI-2 with the real model: the synthetic tabletop rendered as keyframe pictures (a phone
/// held upright, so the keyframes are sideways), Vision's foreground instances and person
/// segmentation on them, then «Вирізати предмет» on the fused scan. Prints the numbers for the spike's
/// document (`swift test` on the build Mac). The scheme runs it in the Simulator too, where Vision's
/// models do not run: there it stops at Vision's error.
@Suite("Vision → «Вирізати предмет» on the synthetic tabletop")
struct ObjectCleanupVisionTests {
    static let picture = CameraIntrinsics.wideColor.scaled(toWidth: 640, height: 480)
    static let maskCamera = CameraIntrinsics.wideColor.scaled(toWidth: 256, height: 192)

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    /// Intersection over union of two binary masks.
    static func iou(_ a: [Bool], _ b: [Bool]) -> Float {
        var both = 0, either = 0
        for (x, y) in zip(a, b) {
            if x && y { both += 1 }
            if x || y { either += 1 }
        }
        return either > 0 ? Float(both) / Float(either) : 1
    }

    /// The instance that matches `truth` best, and how well.
    static func bestInstance(_ mask: ObjectMask, truth: [Bool]) -> (label: UInt8, iou: Float) {
        var best: (UInt8, Float) = (0, 0)
        for label in mask.instanceAreas.keys {
            let score = iou(mask.instances.map { $0 == label }, truth)
            if score > best.1 { best = (label, score) }
        }
        return best
    }

    static func percent(_ value: Float) -> String { String(format: "%.1f %%", value * 100) }
    static func milliseconds(_ value: Double) -> String { String(format: "%.0f ms", value * 1000) }

    @Test func turningUprightMatchesTheCore() throws {
        // Coloured 8 × 8 blocks in three corners of a 64 × 48 picture: CG's turn puts them where the
        // core's (tested on Linux) does.
        var picture = RGBAImage(width: 64, height: 48, fill: SIMD3(128, 128, 128))
        for y in 0..<8 {
            for x in 0..<8 {
                picture.setTexel(x, y, SIMD3(255, 0, 0))
                picture.setTexel(63 - x, y, SIMD3(0, 255, 0))
                picture.setTexel(x, 47 - y, SIMD3(0, 0, 255))
            }
        }
        let image = try #require(KeyframePictures.cgImage(picture))
        for orientation in KeyframeOrientation.allCases {
            let turned = try #require(KeyframePictures.turnedUpright(image, orientation: orientation).flatMap(KeyframePictures.rgbaImage))
            let expected = picture.turnedUpright(orientation)
            #expect(turned.width == expected.width && turned.height == expected.height, "\(orientation)")
            // Block centres agree.
            for (x, y) in [(4, 4), (expected.width - 5, 4), (4, expected.height - 5), (expected.width - 5, expected.height - 5)] {
                let i = (y * expected.width + x) * 4
                let a = Array(turned.pixels[i..<(i + 3)]), b = Array(expected.pixels[i..<(i + 3)])
                #expect(zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= 8 }, "\(orientation) at \(x),\(y): \(a) vs \(b)")
            }
        }
    }

    @Test func visionFindsTheVaseAndTheCleanupKeepsIt() throws {
        let scene = SyntheticTabletop(.init(book: true, hand: false))
        let poses = SyntheticTabletop.orbit(around: scene.objectCenter, radius: 0.55, heights: [0.12, 0.3, 0.5], perRing: 8, portrait: true)
        var results: [ObjectSegmenter.Rotation: (vase: [Float], foreground: [Float], instances: [Int], timing: ObjectSegmenter.Timing)] = [:]
        var uprightMasks: [ObjectMask] = []
        var visionSize = (0, 0)
        let clock = ContinuousClock()
        var renderSeconds = 0.0
        for pose in poses {
            let start = clock.now
            let rendered = scene.colorImage(intrinsics: Self.picture, cameraToWorld: pose)
            renderSeconds += ObjectSegmenter.seconds(start.duration(to: clock.now))
            let image = try #require(KeyframePictures.cgImage(rendered))
            let orientation = try #require(KeyframeOrientation(cameraToWorld: pose))
            let truth = scene.mask(intrinsics: Self.maskCamera, cameraToWorld: pose, labels: [.object: 1, .book: 2], people: [])
            let vase = truth.instances.map { $0 == 1 }
            let foreground = truth.instances.map { $0 != 0 }
            for rotation in ObjectSegmenter.Rotation.allCases {
                let segmenter = ObjectSegmenter(options: .init(rotation: rotation, people: rotation == .upright))
                let segmentation: ObjectSegmenter.Segmentation
                do {
                    segmentation = try segmenter.segment(image, orientation: orientation, maskWidth: 256, maskHeight: 192)
                } catch {
                    #if targetEnvironment(simulator)
                    // Vision's models do not run in the Simulator (Xcode 27.2: the foreground request
                    // fails with Code=9 «Could not create inference context» on the default and the GPU
                    // device; person segmentation with «E5RT is not supported», and on the CPU or GPU
                    // device too). `swift test` on the Mac and the devices run them (S-AI-2).
                    return
                    #else
                    Issue.record("Vision failed: \(error)")
                    return
                    #endif
                }
                var entry = results[rotation] ?? ([], [], [], ObjectSegmenter.Timing())
                entry.vase.append(Self.bestInstance(segmentation.mask, truth: vase).iou)
                entry.foreground.append(Self.iou(segmentation.mask.instances.map { $0 != 0 }, foreground))
                entry.instances.append(segmentation.instances)
                entry.timing = entry.timing + segmentation.timing
                results[rotation] = entry
                if rotation == .upright {
                    uprightMasks.append(segmentation.mask)
                    if segmentation.visionWidth > 0 { visionSize = (segmentation.visionWidth, segmentation.visionHeight) }
                }
            }
        }
        var lines = ["S-AI-2 Vision (\(Self.isSimulator ? "Simulator" : "Mac")), \(poses.count) keyframes 640×480 held upright, Vision mask \(visionSize.0)×\(visionSize.1), render \(Self.milliseconds(renderSeconds / Double(poses.count)))/frame:"]
        for rotation in ObjectSegmenter.Rotation.allCases {
            guard let entry = results[rotation] else { continue }
            let n = Float(entry.vase.count)
            let sortedVase = entry.vase.sorted()
            let instances = Dictionary(grouping: entry.instances, by: { $0 }).mapValues(\.count).sorted { $0.key < $1.key }
            lines.append("  \(rotation.rawValue): vase IoU mean \(Self.percent(entry.vase.reduce(0, +) / n)), min \(Self.percent(sortedVase.first ?? 0)), foreground IoU \(Self.percent(entry.foreground.reduce(0, +) / n)); instances \(instances); turn \(Self.milliseconds(entry.timing.turn / Double(n))), foreground \(Self.milliseconds(entry.timing.foreground / Double(n))), people \(Self.milliseconds(entry.timing.people / Double(n))) per frame")
        }

        // The cleanup with Vision's masks on the scene fused at 1 cm and simplified, as on the phone.
        let volume = TSDFVolume(parameters: FusionParameters(voxelSize: 0.01))
        for pose in poses {
            volume.integrate(scene.depthFrame(cameraToWorld: pose))
        }
        let fused = QuickLidarReconstruction.geometry(from: volume.field, options: .init(targetTriangles: 60_000)).mesh
        let truth = scene.nearestParts(to: (0..<fused.triangleCount).map { t in
            let (a, b, c) = fused.triangle(t)
            return (a + b + c) / 3
        })
        let views = zip(poses, uprightMasks).map { pose, mask in
            ObjectCleanupView(cameraToWorld: pose, intrinsics: .wideColor, mask: mask, depth: scene.depthFrame(cameraToWorld: pose))
        }
        func kept(_ parts: Set<SyntheticTabletop.Part>, _ keep: [Bool]) -> Float {
            var total: Float = 0, kept: Float = 0
            for t in 0..<fused.triangleCount where parts.contains(truth[t]) {
                let (a, b, c) = fused.triangle(t)
                let u = b - a, v = c - a
                let crossed = SIMD3(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
                let area = (crossed * crossed).sum().squareRoot() / 2
                total += area
                if keep[t] { kept += area }
            }
            return total > 0 ? kept / total : 0
        }
        let rest: Set<SyntheticTabletop.Part> = [.book, .table, .room]
        let automatic = ObjectCleanup.clean(fused, views: views)
        let tapped = ObjectCleanup.clean(fused, views: views, target: .point(SIMD3(0.25, scene.tableHeight + 0.035, 0.06)))
        lines.append("  cleanup (fused, \(fused.triangleCount) triangles, \(String(format: "%.2f s", automatic.report.totalSeconds))): vase kept \(Self.percent(kept([.object], automatic.keep))), book \(Self.percent(kept([.book], automatic.keep))), table \(Self.percent(kept([.table], automatic.keep))), room \(Self.percent(kept([.room], automatic.keep))); views used \(automatic.report.viewsUsed)/\(views.count), support \(automatic.report.supportRemoved)")
        lines.append("  tap on the book: book kept \(Self.percent(kept([.book], tapped.keep))), vase \(Self.percent(kept([.object], tapped.keep))), rest \(Self.percent(kept([.table, .room], tapped.keep)))")
        print(lines.joined(separator: "\n"))

        let upright = try #require(results[.upright])
        #expect(upright.vase.reduce(0, +) / Float(upright.vase.count) > 0.8)
        #expect(kept([.object], automatic.keep) > 0.9)
        #expect(kept(rest, automatic.keep) < 0.02)
    }
}
