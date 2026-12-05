import Foundation
import Testing
@testable import ScanCore

@Suite("Capture feedback: one chip, by priority")
struct CaptureFeedbackTests {
    static let t0 = Date(timeIntervalSince1970: 1_796_486_400)

    @Test func darkOutranksTooFastOutranksDistanceOutranksOutOfFrame() {
        #expect(CaptureIssue.tooDark < .movingTooFast)
        #expect(CaptureIssue.movingTooFast < .tooClose)
        #expect(CaptureIssue.tooClose < .outOfFrame)
        #expect(CaptureIssue.tooFar < .outOfFrame)
        #expect(CaptureIssue.trackingLost < .tooDark)
        #expect(CaptureIssue.outOfFrame < .lowLight)
        let all = Set(CaptureIssue.allCases)
        #expect(CaptureFeedback.primary(of: all, stage: .capturing) == .trackingLost)
        #expect(CaptureFeedback.primary(of: [.movingTooFast, .tooDark, .tooFar], stage: .capturing) == .tooDark)
        #expect(CaptureFeedback.primary(of: [.outOfFrame, .tooFar], stage: .capturing) == .tooFar)
        #expect(CaptureFeedback.primary(of: [], stage: .capturing) == nil)
    }

    @Test func issuesApplyToTheirStage() {
        #expect(CaptureFeedback.primary(of: [.objectNotDetected, .lowLight], stage: .capturing) == .lowLight)
        #expect(CaptureFeedback.primary(of: [.objectNotDetected, .shotLimitReached], stage: .detecting) == .objectNotDetected)
        #expect(CaptureFeedback.primary(of: [.trackingLost, .shotLimitReached], stage: .aiming) == nil)
        #expect(CaptureFeedback.primary(of: [.shotLimitReached], stage: .capturing) == .shotLimitReached)
    }

    @Test func severities() {
        #expect(CaptureIssue.trackingLost.severity == .blocking)
        #expect(CaptureIssue.tooDark.severity == .blocking)
        #expect(CaptureIssue.movingTooFast.severity == .warning)
        #expect(CaptureIssue.lowLight.severity == .warning)
        #expect(CaptureIssue.objectNotDetected.severity == .info)
        #expect(CaptureIssue.shotLimitReached.severity == .info)
    }

    @Test func aNewProblemIsAnnouncedWithAWarningHaptic() {
        var filter = CaptureFeedbackFilter()
        let change = filter.update(.movingTooFast, at: Self.t0)
        #expect(change == .init(announced: .movingTooFast, changed: true, haptic: .warning))
        #expect(filter.shown == .movingTooFast)
        #expect(filter.update(.movingTooFast, at: Self.t0 + 5) == .init())
    }

    @Test func aBlockingProblemGetsTheErrorHapticAndAnInfoNone() {
        var filter = CaptureFeedbackFilter()
        #expect(filter.update(.tooDark, at: Self.t0).haptic == .error)
        var other = CaptureFeedbackFilter()
        let info = other.update(.objectNotDetected, at: Self.t0)
        #expect(info.haptic == nil)
        #expect(info.announced == .objectNotDetected)
    }

    @Test func aChipStaysAtLeastASecondUnlessSomethingMoreImportantArrives() {
        var filter = CaptureFeedbackFilter()
        _ = filter.update(.tooFar, at: Self.t0)
        // Gone after 0.3 s: held, recheck at 1 s.
        let held = filter.update(nil, at: Self.t0 + 0.3)
        #expect(held == .init(recheckAt: Self.t0 + 1))
        #expect(filter.shown == .tooFar)
        // A less important one waits as well.
        #expect(filter.update(.outOfFrame, at: Self.t0 + 0.5).recheckAt == Self.t0 + 1)
        // A more important one replaces it at once.
        let urgent = filter.update(.movingTooFast, at: Self.t0 + 0.6)
        #expect(urgent.announced == .movingTooFast)
        #expect(filter.shown == .movingTooFast)
        // After the hold, it may go.
        let cleared = filter.update(nil, at: Self.t0 + 1.7)
        #expect(cleared == .init(changed: true))
        #expect(filter.shown == nil)
    }

    @Test func warningHapticsAreAtMostOncePerTwoSeconds() {
        var filter = CaptureFeedbackFilter()
        #expect(filter.update(.tooFar, at: Self.t0).haptic == .warning)
        #expect(filter.update(.movingTooFast, at: Self.t0 + 0.5).haptic == nil)
        #expect(filter.update(.tooDark, at: Self.t0 + 1.9).haptic == nil)
        _ = filter.update(nil, at: Self.t0 + 3)
        #expect(filter.update(.tooClose, at: Self.t0 + 3.1).haptic == .warning)
    }

    @Test func resetForgetsTheChip() {
        var filter = CaptureFeedbackFilter()
        _ = filter.update(.tooFar, at: Self.t0)
        filter.reset()
        #expect(filter.shown == nil)
        #expect(filter.update(.tooFar, at: Self.t0 + 0.1).announced == .tooFar)
    }
}

@Suite("Capture modes offered by the switcher")
struct CaptureModeMenuTests {
    static func capabilities(lidar: Bool = true, objectCapture: Bool = true) -> DeviceCapabilities {
        DeviceCapabilities(
            hasLiDAR: lidar, supportsObjectCapture: objectCapture, supportsRoomPlan: true,
            supportsNativeSplatRendering: true)
    }

    @Test func objectQuickLidarAreaAndOnlyWhenProcessedHere() {
        #expect(CaptureModeMenu.implemented == [.object, .quickLidar, .area])
        #expect(CaptureModeMenu.modes(for: Self.capabilities()) == [.object, .quickLidar, .area])
        // iPad Pro 2020: capture-only (Mac) modes are not offered until the companion exists;
        // Quick LiDAR is its fallback (product plan §5).
        #expect(CaptureModeMenu.modes(for: Self.capabilities(objectCapture: false)) == [.quickLidar])
        #expect(CaptureModeMenu.modes(for: Self.capabilities(lidar: false, objectCapture: false)) == [])
    }

    @Test func remembersTheLastModeWhenItIsOffered() {
        #expect(CaptureModeMenu.initial(remembered: "area", in: [.object, .area]) == .area)
        #expect(CaptureModeMenu.initial(remembered: "room", in: [.object, .area]) == .object)
        #expect(CaptureModeMenu.initial(remembered: nil, in: [.object, .area]) == .object)
        #expect(CaptureModeMenu.initial(remembered: "object", in: []) == nil)
    }
}
