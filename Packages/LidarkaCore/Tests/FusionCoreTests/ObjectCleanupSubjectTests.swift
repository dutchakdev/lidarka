import Foundation
import MeshCore
import Testing
@testable import FusionCore

/// Spike S-AI-2, the lab's self-diagnosis: where the target came from, why keyframes did not vote,
/// the masks' consensus when the focus misses, «no single subject» for a room, the run bundle the lab
/// saves and its replay, the masks' contact sheet.
@Suite("Object cleanup: the subject, skip reasons and the lab's run", .tags(.heavy), .heavyRuns)
struct ObjectCleanupSubjectTests {
    typealias Base = ObjectCleanupTests

    static func perfect(_ scene: SyntheticTabletop, poses: [RigidTransform], labels: [SyntheticTabletop.Part: UInt8]? = nil) -> [ObjectCleanupView] {
        poses.map { pose in
            let mask = labels.map { scene.mask(intrinsics: Base.maskCamera, cameraToWorld: pose, labels: $0) }
                ?? scene.mask(intrinsics: Base.maskCamera, cameraToWorld: pose)
            return ObjectCleanupView(cameraToWorld: pose, intrinsics: .wideColor, mask: mask)
        }
    }

    static func share(_ parts: Set<SyntheticTabletop.Part>, _ scene: SyntheticTabletop, _ result: ObjectCleanup.Result) -> Float {
        Base.keptShare(parts, of: scene.parts, keep: result.keep, mesh: scene.mesh)
    }

    // MARK: Provenance and skip reasons

    @Test func theFocusAndEverySkipAreAccountedFor() {
        // The orbit: the cameras' axes meet in the vase. Four keyframes where Vision found nothing.
        let scene = SyntheticTabletop()
        let poses = Base.poses(scene)
        var views = Self.perfect(scene, poses: poses)
        for i in [2, 11, 23, 30] {
            views[i].mask = ObjectMask(width: 256, height: 192, instances: [UInt8](repeating: 0, count: 256 * 192))!
        }
        let result = ObjectCleanup.clean(scene.mesh, views: views)
        let report = result.report
        print("S-AI-2 provenance:\n  " + report.summaryLines.joined(separator: "\n  "))
        #expect(report.focusSource == .cameraRays)
        #expect(report.targetSource == .cameraRays)
        #expect(report.focus.map { length($0 - scene.objectCenter) < 0.01 } == true)
        #expect(report.viewsWithInstances == 32)
        #expect(report.focusViewsUsed == 32 && report.viewsUsed == 32)
        #expect(report.subjectViewsNeeded == 18)
        #expect(report.focusSkips.noInstance == 4 && report.focusSkips.total == 4)
        #expect(report.skips == report.focusSkips)
        #expect(report.consensus == nil)
        #expect(report.outcome == .kept)
        #expect(Self.share([.object], scene, result) > 0.98)
        // Per view: the focus projects near the picture's middle, the skipped ones say why.
        #expect(result.views.count == 36)
        for (i, view) in result.views.enumerated() {
            #expect(view.focusPixel.map { abs($0.x - 127.5) < 8 && abs($0.y - 95.5) < 8 } == true, "\(i)")
            #expect(view.skip == ([2, 11, 23, 30].contains(i) ? .noInstance : nil), "\(i)")
            #expect(view.label == (view.skip == nil ? 1 : 0))
            #expect(view.seen > 0)
        }
    }

    @Test func aTapSaysWhyAKeyframeDidNotVote() {
        let scene = SyntheticTabletop()
        let views = Self.perfect(scene, poses: Base.poses(scene))
        let tap = SIMD3<Float>(0.25, scene.tableHeight + 0.035, 0.06)
        let report = ObjectCleanup.clean(scene.mesh, views: views, target: .point(tap)).report
        #expect(report.targetSource == .point && report.focusSource == .none)
        #expect(report.target == tap)
        #expect(report.skips.total == report.viewsSkipped)
        #expect(report.skips.noFocus == 0 && report.skips.noInstanceNearFocus == 0)
        #expect(report.outcome == .kept)
    }

    @Test func masksWithNothingInThemSaySo() {
        let scene = SyntheticTabletop()
        let empty = ObjectMask(width: 256, height: 192, instances: [UInt8](repeating: 0, count: 256 * 192))!
        let views = Base.poses(scene).map { ObjectCleanupView(cameraToWorld: $0, intrinsics: .wideColor, mask: empty) }
        let result = ObjectCleanup.clean(scene.mesh, views: views)
        #expect(result.report.outcome == .noInstances)
        #expect(result.report.focusSkips.noInstance == 36)
        #expect(result.report.keptTriangles == 0 && result.mesh.triangleCount == 0)
        #expect(result.report.summaryLines.last == "outcome: " + ObjectCleanup.Outcome.noInstances.explanation)
    }

    // MARK: The consensus

    @Test func aFocusOnTheWallFallsBackToTheConsensus() {
        // The orbit again, but the focus lands high on the wall behind the vase (a centre hit that
        // went wrong): it projects outside every picture or behind the camera. The masks agree on
        // the vase (and the book): the consensus keeps the vase, the piece nearest to the focus.
        let scene = SyntheticTabletop()
        let views = Self.perfect(scene, poses: Base.poses(scene))
        let wall = SIMD3<Float>(-0.5, 1.9, -1.6)
        let result = ObjectCleanup.clean(scene.mesh, views: views, target: .automatic(focus: wall))
        let report = result.report
        print("S-AI-2 focus on the wall:\n  " + report.summaryLines.joined(separator: "\n  "))
        #expect(report.focusSource == .givenFocus)
        #expect(report.focusViewsUsed < report.subjectViewsNeeded)
        #expect(report.focusSkips.focusOutsideImage + report.focusSkips.noFocus == 36)
        #expect(report.targetSource == .consensus)
        let consensus = report.consensus
        #expect(consensus?.accepted == true)
        #expect(consensus.map { $0.coverage > 0.9 && $0.qualified >= 1 } == true)
        #expect(report.target.map { length($0 - scene.objectCenter) < 0.06 } == true)
        #expect(report.outcome == .kept)
        #expect(Self.share([.object], scene, result) > 0.98)
        #expect(Self.share(Base.everythingButTheVase, scene, result) < 0.002)
        #expect(result.views.allSatisfy { $0.focusSkip != nil && $0.focusLabel == 0 })
    }

    @Test func aSweepWhoseRaysMeetNowhereStillKeepsTheVase() {
        // Walking past the cabinet 1.2 m away, the phone pointed straight ahead and slightly down,
        // the vase on the right of every picture: the axes are parallel (no camera-ray focus), the
        // centre hit lands on the table left of the vase and finds the vase in few keyframes. The
        // consensus takes the vase.
        let scene = SyntheticTabletop()
        let poses = SyntheticTabletop.sweep(
            from: SIMD3(-0.65, 1.05, 1.2), to: SIMD3(-0.25, 1.05, 1.2), looking: SIMD3(0, -tanf(12 * .pi / 180), -1), count: 24)
        let views = Self.perfect(scene, poses: poses)
        #expect(ObjectCleanup.focus(of: poses) == nil)
        let result = ObjectCleanup.clean(scene.mesh, views: views)
        let report = result.report
        let vase = Self.share([.object], scene, result)
        let rest = Self.share(Base.everythingButTheVase, scene, result)
        // A sweep from one side never sees the vase's far side: of what it saw, it keeps all.
        let seen = (0..<scene.mesh.triangleCount).filter { scene.parts[$0] == .object && result.ratio[$0] >= 0 }
        let seenKept = Float(seen.filter { result.keep[$0] }.count) / Float(max(1, seen.count))
        print("S-AI-2 sweep past the vase: vase kept \(Base.percent(vase)) (of what the sweep saw \(Base.percent(seenKept))), rest kept \(Base.percent(rest))\n  " + report.summaryLines.joined(separator: "\n  "))
        #expect(report.focusSource == .centreHit)
        #expect(report.focusViewsUsed < report.subjectViewsNeeded)
        #expect(report.targetSource == .consensus)
        #expect(report.target.map { length($0 - scene.objectCenter) < 0.08 } == true)
        #expect(report.outcome == .kept)
        #expect(seenKept > 0.97)
        #expect(vase > 0.6)
        #expect(rest < 0.005)
    }

    @Test func aRoomSweepHasNoSingleSubject() {
        // A room scan: the phone turns once around in the middle of the room. The cabinet, the vase
        // and the book (each its own instance, the cabinet too, as Vision does with furniture) are in
        // view for a part of the turn only: nothing is the scan's subject, and nothing is kept.
        let scene = SyntheticTabletop()
        let poses = SyntheticTabletop.roomSweep(eye: SIMD3(0.9, 1.45, 1.1), count: 48)
        let views = Self.perfect(scene, poses: poses, labels: [.object: 1, .book: 2, .table: 3])
        let result = ObjectCleanup.clean(scene.mesh, views: views)
        let report = result.report
        print("S-AI-2 room sweep:\n  " + report.summaryLines.joined(separator: "\n  "))
        #expect(report.viewsWithInstances > 0 && report.viewsWithInstances < 24)
        #expect(report.targetSource == .none)
        #expect(report.consensus.map { !$0.accepted && $0.coverage < 0.5 && $0.qualified == 0 } == true)
        #expect(report.outcome == .noSingleSubject)
        #expect(report.keptTriangles == 0)
        #expect(report.summaryLines.contains("outcome: no single subject: this tool is for scans of one object; use «Обмежити» or (later) tap a target"))
    }

    // MARK: Masks and keyframes

    @Test func aSquareVisionMaskOfAnUprightPictureLandsOnTheKeyframe() throws {
        // What the lab does with a phone held upright: the keyframe (sensor landscape) is turned
        // upright, Vision answers on its own square grid over the whole picture, the mask is turned
        // back and resampled to 256 × 192. It must sit on the keyframe's own projection.
        // The vase off the picture's centre (in its upper left once upright), so a wrong turn shows.
        let scene = SyntheticTabletop()
        let look = RigidTransform.lookAt(eye: scene.objectCenter + SIMD3(0.45, 0.3, 0.35), target: scene.objectCenter + SIMD3(0.1, -0.05, 0.08))
        let pose = RigidTransform(columns: (-look.columns.1, look.columns.0, look.columns.2), translation: look.translation)
        let orientation = try #require(KeyframeOrientation(cameraToWorld: pose))
        #expect(orientation == .right)
        let sensor = scene.mask(intrinsics: CameraIntrinsics.wideColor.scaled(toWidth: 1024, height: 768), cameraToWorld: pose)
        let truth = scene.mask(intrinsics: Base.maskCamera, cameraToWorld: pose)
        func iou(turnedBackAs back: KeyframeOrientation) throws -> Float {
            let size = orientation.uprightSize(width: sensor.width, height: sensor.height)
            let upright = try #require(ObjectMask(
                width: size.width, height: size.height,
                instances: orientation.toUpright(sensor.instances, width: sensor.width, height: sensor.height)))
            let vision = upright.resampled(toWidth: 512, height: 512)
            let mask = ObjectMask(upright: vision, orientation: back).resampled(toWidth: 256, height: 192)
            var both = 0, either = 0
            for (a, b) in zip(mask.instances, truth.instances) {
                if a == 1 && b == 1 { both += 1 }
                if a == 1 || b == 1 { either += 1 }
            }
            return Float(both) / Float(max(1, either))
        }
        let right = try iou(turnedBackAs: .right), wrong = try iou(turnedBackAs: .left)
        print("S-AI-2 square Vision grid, portrait keyframe: vase IoU \(Base.percent(right)) (turned back the wrong way: \(Base.percent(wrong)))")
        #expect(right > 0.9)
        #expect(wrong < 0.3)
    }

    // MARK: The lab's run

    @Test func aLabRunIsSavedAndReplaysTheSame() throws {
        // A synthetic capture written as the phone writes one, a cleanup with masks from the scene,
        // the run saved into capture/ai-lab/, read back and replayed: the same report.
        let scene = SyntheticTabletop()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ai-lab-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let capture = root.appendingPathComponent("capture", isDirectory: true)
        let poses = SyntheticTabletop.orbit(around: scene.objectCenter, radius: 0.55, heights: [0.2, 0.45], perRing: 6)
        try scene.writeCapture(poses: poses, to: capture)
        let reader = try LidarCaptureReader(captureDirectory: capture)
        let keyframes = try reader.textureKeyframes()
        #expect(keyframes.count == poses.count)
        let small = CameraIntrinsics.wideColor.scaled(toWidth: 128, height: 96)
        let views = keyframes.enumerated().map { i, entry in
            var mask = scene.mask(intrinsics: small, cameraToWorld: entry.keyframe.cameraToWorld)
            if i == 3 { mask = ObjectMask(width: 128, height: 96, instances: [UInt8](repeating: 0, count: 128 * 96), people: mask.people)! }
            return ObjectCleanupView(cameraToWorld: entry.keyframe.cameraToWorld, intrinsics: entry.keyframe.intrinsics, mask: mask, depth: entry.keyframe.depth)
        }
        let options = ObjectCleanup.Options(seedShare: 0.75)
        let result = ObjectCleanup.clean(scene.mesh, views: views, target: .automatic(focus: nil), options: options)
        let date = Date(timeIntervalSince1970: 1_796_566_323)  // 2026-12-06T14:12:03Z
        let run = ObjectCleanupLabRun(
            created: date, build: .init(version: "0.9.1", build: "1", commit: "abc1234", device: "iPhone18,2", system: "26.2"),
            model: .init(path: "models/on-device.usdz", pipeline: "lidar-tsdf-1", triangles: scene.mesh.triangleCount, vertices: scene.mesh.vertexCount, readSeconds: 0.4),
            target: .automatic(focus: nil), cleanup: options,
            segmenter: .init(rotation: "upright", people: true, maxSide: 1024), maskWidth: 128, maskHeight: 96, maxDisagreement: 0.03,
            keyframes: keyframes.count,
            vision: .init(width: 512, height: 512, emptyKeyframes: 1, decodeSeconds: 1, turnSeconds: 0.1, foregroundSeconds: 1, peopleSeconds: 0.5),
            depthAgreement: 0.001, cleanupSeconds: result.report.totalSeconds, totalSeconds: 5, report: result.report,
            views: zip(keyframes, result.views).enumerated().map { i, pair in
                ObjectCleanupLabRun.View(
                    index: i, keyframe: "images/" + pair.0.image.lastPathComponent, orientation: KeyframeOrientation.up.rawValue,
                    visionInstances: views[i].mask.instanceCount, people: views[i].mask.people != nil, diagnosis: pair.1)
            },
            lines: ["a line"], saved: nil)
        let folder = try ObjectCleanupLabRun.write(run, masks: views.map(\.mask), mesh: scene.mesh, captureDirectory: capture, date: date)
        #expect(folder.lastPathComponent == "20261206T141203Z")
        #expect(folder.deletingLastPathComponent().lastPathComponent == "ai-lab")
        let second = try ObjectCleanupLabRun.write(run, masks: views.map(\.mask), mesh: scene.mesh, captureDirectory: capture, date: date)
        #expect(second.lastPathComponent == "20261206T141203Z-2")
        let masksBytes = try Data(contentsOf: folder.appendingPathComponent("masks.bin")).count
        #expect(masksBytes == poses.count * 128 * 96 * 2)
        let json = try String(contentsOf: folder.appendingPathComponent("run.json"), encoding: .utf8)
        #expect(json.contains("\"focus_source\" : \"camera_rays\"") && json.contains("\"seed_share\" : 0.75"))

        let loaded = try ObjectCleanupLabRun.read(folder)
        #expect(loaded.run.target.target == .automatic(focus: nil))
        #expect(loaded.run.cleanup.seedShare == 0.75)
        #expect(loaded.masks == views.map(\.mask))
        #expect(loaded.mesh.positions == scene.mesh.positions && loaded.mesh.indices == scene.mesh.indices)
        let saved = try #require(loaded.run.report.value)
        #expect(saved.keptTriangles == result.report.keptTriangles && saved.skips == result.report.skips)
        #expect(loaded.run.views.map(\.diagnosis) == result.views)

        let replayViews = try ObjectCleanupLabRun.views(of: loaded, capture: reader)
        let replay = ObjectCleanup.clean(loaded.mesh, views: replayViews, target: try #require(loaded.run.target.target), options: loaded.run.cleanup)
        #expect(replay.keep == result.keep)
        #expect(replay.views == result.views)
        var a = replay.report, b = result.report
        (a.votingSeconds, a.totalSeconds, b.votingSeconds, b.totalSeconds) = (0, 0, 0, 0)
        #expect(a == b)
        #expect(result.report.focusSkips.noInstance == 1)
    }

    @Test func optionsMissingFromAnOlderRunKeepTheirDefaults() throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        var object = try #require(try JSONSerialization.jsonObject(with: encoder.encode(ObjectCleanup.Options(keepRatio: 0.6))) as? [String: Any])
        #expect(object["min_subject_share"] as? Double == 0.5)
        object.removeValue(forKey: "min_subject_share")
        object.removeValue(forKey: "seed_share")
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let options = try decoder.decode(ObjectCleanup.Options.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(options.keepRatio == 0.6)
        #expect(options.minSubjectShare == 0.5 && options.seedShare == 0.7)
        for target in [ObjectCleanup.Target.automatic(focus: nil), .automatic(focus: SIMD3(1, 2, 3)), .limitBox(center: SIMD3(0, 1, 0)), .point(SIMD3(4, 5, 6))] {
            #expect(ObjectCleanupLabRun.TargetSpec(target).target == target)
        }
    }

    @Test func theContactSheetMarksTheFocusAndTheSkips() throws {
        let scene = SyntheticTabletop()
        let poses = Array(Base.poses(scene).prefix(3))
        var views = Self.perfect(scene, poses: poses)
        views[1].mask = ObjectMask(width: 256, height: 192, instances: [UInt8](repeating: 0, count: 256 * 192))!
        let result = ObjectCleanup.clean(scene.mesh, views: views, target: .automatic(focus: scene.objectCenter))
        let sheet = ObjectCleanupContactSheet.render(views: views, diagnoses: result.views, mesh: scene.mesh, columns: 2)
        let gap = ObjectCleanupContactSheet.gap
        #expect(sheet.width == gap + 2 * (256 + gap) && sheet.height == gap + 2 * (192 + gap))
        let focus = try #require(result.views[0].focusPixel)
        let mark = nearestPixel(focus)
        // The focus cross is yellow; a used keyframe's border is green, the empty one's grey.
        #expect(sheet.texel(gap + mark.x + 4, gap + mark.y) == SIMD3(255, 230, 0))
        #expect(sheet.texel(gap + 128, gap + 191) == SIMD3(60, 200, 90))
        #expect(sheet.texel(gap + 256 + gap + 128, gap + 191) == SIMD3(90, 90, 90))
        // The index in the corner: white on black.
        #expect(sheet.texel(gap + 3, gap + 3) == SIMD3(255, 255, 255))
        #expect(!PNGEncoder.encode(sheet).isEmpty)
    }
}
