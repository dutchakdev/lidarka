import Foundation
import MeshCore
import Testing
@testable import FusionCore

/// Spike S-AI-2b: «AI-обробка» routes a scan to «Вирізати предмет» (object) or to the space cleanup
/// (S-AI-3). Object scans of every size go to object (`ObjectCleanupSizeTests` checks each subject's
/// own scan); room scans, a pan from a few steps back and a pass by go to space.
@Suite("AI processing: object or space", .tags(.heavy), .heavyRuns)
struct AIProcessingKindTests {
    typealias Sizes = ObjectCleanupSizeTests

    enum RoomScan: String, CaseIterable, Sendable {
        /// One turn in the middle of the room with the vase on the cabinet.
        case turnByTheVase = "turn by the vase"
        /// One turn in the room with the sofa against the wall.
        case turnByTheSofa = "turn by the sofa"
        /// Across the room, panning over the walls, the sofa's room.
        case walkPastTheSofa = "walk past the sofa"
        /// The same in the chair's room.
        case walkPastTheChair = "walk past the chair"

        var scene: SyntheticTabletop {
            switch self {
            case .turnByTheVase: SyntheticTabletop()
            case .turnByTheSofa, .walkPastTheSofa: SyntheticTabletop(.init(subject: .sofa))
            case .walkPastTheChair: SyntheticTabletop(.init(subject: .chair))
            }
        }

        var poses: [RigidTransform] {
            switch self {
            case .turnByTheVase: SyntheticTabletop.roomSweep(eye: SIMD3(0.9, 1.45, 1.1), count: 48)
            case .turnByTheSofa: SyntheticTabletop.roomSweep(eye: SIMD3(0.3, 1.4, 0.9), count: 48)
            case .walkPastTheSofa, .walkPastTheChair:
                SyntheticTabletop.roomWalk(from: SIMD3(1.6, 1.4, 1.6), to: SIMD3(-1.3, 1.4, 1.2), fromYaw: 0.2, toYaw: -.pi - 0.4, count: 48)
            }
        }
    }

    @Test(arguments: RoomScan.allCases)
    func roomScansGoToSpace(_ scan: RoomScan) {
        let m = Sizes.measure(scan.scene, poses: scan.poses, labels: Sizes.roomLabels)
        print("S-AI-2b room scan, \(scan.rawValue): \(m.line)\n  " + m.decision.lines.joined(separator: "\n  "))
        #expect(m.decision.kind == .space)
        #expect(m.decision.checks.map(\.rule) == [.oneSubject] && m.decision.checks[0].passed == false)
        #expect(m.decision.evidence.subjectShare < 0.45)
        #expect(m.result.report.keptTriangles == 0)
    }

    @Test(arguments: [SyntheticTabletop.Subject.sofa, .chair])
    func aPanFromAFewStepsBackIsASpace(_ subject: SyntheticTabletop.Subject) {
        // 2.4 m in front of it, a few steps sideways while panning across the wall: the subject is in
        // view and in the middle all along, but only ever from the front.
        let scene = SyntheticTabletop(.init(subject: subject))
        let m = Sizes.measure(scene, poses: scene.wallPan(count: 36), labels: Sizes.roomLabels)
        print("S-AI-2b pan in front of the \(subject.rawValue): \(m.line)\n  " + m.decision.lines.joined(separator: "\n  "))
        #expect(m.decision.kind == .space)
        #expect(m.decision.checks.filter { !$0.passed }.map(\.rule) == [.walkedAround])
        #expect(m.decision.evidence.viewSpread < 20)
    }

    @Test func aPassByTheVaseIsASpace() {
        // The sweep past the cabinet (`ObjectCleanupSubjectTests`): the cleanup finds the vase, but
        // from directions 17° apart.
        let scene = SyntheticTabletop()
        let poses = SyntheticTabletop.sweep(
            from: SIMD3(-0.65, 1.05, 1.2), to: SIMD3(-0.25, 1.05, 1.2), looking: SIMD3(0, -tanf(12 * .pi / 180), -1), count: 24)
        let m = Sizes.measure(scene, poses: poses)
        print("S-AI-2b pass by the vase: \(m.line)")
        #expect(m.result.report.outcome == .kept)
        #expect(m.decision.kind == .space)
        #expect(m.decision.checks.filter { !$0.passed }.map(\.rule) == [.walkedAround])
    }

    @Test func theRulesAndTheOverride() {
        var evidence = AIProcessingKind.Evidence()
        evidence.keyframes = 36
        evidence.subjectFound = true
        evidence.subjectShare = 1
        evidence.lookedAtShare = 0.9
        evidence.viewSpread = 120
        evidence.insideShare = 0
        let object = AIProcessingKind.decide(evidence)
        #expect(object.kind == .object && object.automatic == .object && !object.manual)
        #expect(object.checks.map(\.rule) == AIProcessingKind.Rule.allCases && object.checks.allSatisfy(\.passed))
        #expect(object.lines.first == "route: object (automatic)")

        // Each rule alone sends it to space.
        var failing = evidence
        failing.lookedAtShare = 0.4
        #expect(AIProcessingKind.decide(failing).kind == .space)
        failing = evidence
        failing.viewSpread = 25
        #expect(AIProcessingKind.decide(failing).kind == .space)
        failing = evidence
        failing.insideShare = 0.8
        #expect(AIProcessingKind.decide(failing).kind == .space)

        // No subject: the only check, and the others are not looked at.
        failing = AIProcessingKind.Evidence()
        failing.subjectShare = 0.3
        let space = AIProcessingKind.decide(failing)
        #expect(space.kind == .space && space.checks.count == 1)
        #expect(space.lines[1] == "  ✗ one subject: found in 30 % of keyframes (needs 50 %)")

        // The lab's manual choice wins and says what the rules said.
        let manual = AIProcessingKind.decide(failing, override: .object)
        #expect(manual.kind == .object && manual.automatic == .space && manual.manual)
        #expect(manual.lines.first == "route: object (manual; automatic: space)")

        #expect(AIProcessingKind.SizeClass(diagonal: 0.15) == .small)
        #expect(AIProcessingKind.SizeClass(diagonal: 0.3) == .medium)
        #expect(AIProcessingKind.SizeClass(diagonal: 1.1) == .large)
    }

    @Test func theCameraPath() {
        let orbit = SyntheticTabletop.orbit(around: SIMD3(0, 0.9, 0), radius: 0.6, heights: [0.2], perRing: 12)
        let around = AIProcessingKind.path(orbit)
        #expect(abs(around.spread - 0.6) < 0.01)
        #expect(around.headingSpan > 320)
        let turn = AIProcessingKind.path(SyntheticTabletop.roomSweep(eye: SIMD3(0, 1.4, 0), count: 24))
        #expect(turn.spread < 0.001 && turn.headingSpan > 340)
        let pass = AIProcessingKind.path(SyntheticTabletop.sweep(from: .zero, to: SIMD3(1, 0, 0), looking: SIMD3(0, 0, -1), count: 8))
        #expect(pass.headingSpan < 1)
    }

    @Test func aLabRunKeepsItsRoute() throws {
        var evidence = AIProcessingKind.Evidence()
        evidence.subjectShare = 0.25
        let decision = AIProcessingKind.decide(evidence, override: .object)
        let run = ObjectCleanupLabRun(
            created: Date(timeIntervalSince1970: 1_796_566_323), build: .init(version: "0.10.0", build: "1", commit: "abc1234", device: "iPhone18,2", system: "26.2"),
            model: .init(path: "models/on-device.usdz", pipeline: "lidar-tsdf-1", triangles: 1, vertices: 3, readSeconds: 0),
            target: .automatic(focus: nil), cleanup: .init(), segmenter: .init(rotation: "upright", people: true, maxSide: 1024),
            maskWidth: 256, maskHeight: 192, maxDisagreement: 0.03, keyframes: 0,
            vision: .init(width: 0, height: 0, emptyKeyframes: 0, decodeSeconds: 0, turnSeconds: 0, foregroundSeconds: 0, peopleSeconds: 0),
            depthAgreement: nil, cleanupSeconds: 0, totalSeconds: 0, report: nil, views: [], lines: [], saved: nil, route: decision)
        let data = try run.encoded()
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"automatic\" : \"space\"") && json.contains("\"rule\" : \"one_subject\""))
        #expect(try ObjectCleanupLabRun.decode(data).route?.value == decision)

        // A run saved before S-AI-2b has no route, and its new options keep their defaults.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "route")
        var cleanup = try #require(object["cleanup"] as? [String: Any])
        cleanup.removeValue(forKey: "piece_reach")
        object["cleanup"] = cleanup
        let old = try ObjectCleanupLabRun.decode(JSONSerialization.data(withJSONObject: object))
        #expect(old.route == nil)
        #expect(old.cleanup.pieceReach == 0.02)
    }
}
