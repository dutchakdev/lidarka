import Foundation
import ScanCore

/// The capture flow's copy: source `en`, `uk` from the design PDF, in the String Catalog table
/// `Capture` (App/Capture/Capture.xcstrings), apart from the library's catalog.
///
/// Add a string here, to `all` and to the catalog: CaptureStringsTests fail otherwise.
enum CaptureL10n {
    /// Each resource names the table literally, so Xcode's string extraction files it here too.
    static let table = "Capture"

    // Common
    static var close: LocalizedStringResource { LocalizedStringResource("Close", table: "Capture") }
    static var tips: LocalizedStringResource { LocalizedStringResource("Tips", table: "Capture") }
    static var continueAction: LocalizedStringResource { LocalizedStringResource("Continue", table: "Capture") }
    static var backToLibrary: LocalizedStringResource { LocalizedStringResource("Back to library", table: "Capture") }
    static var tryAgain: LocalizedStringResource { LocalizedStringResource("Try again", table: "Capture") }
    static var scanNamePrefix: LocalizedStringResource { LocalizedStringResource("Scan", table: "Capture") }
    static func framesCount(_ count: Int) -> LocalizedStringResource { LocalizedStringResource("\(count) frames", table: "Capture") }
    static func passesCount(_ count: Int) -> LocalizedStringResource { LocalizedStringResource("\(count) passes", table: "Capture") }

    // Modes (S06)
    static var modeObject: LocalizedStringResource { LocalizedStringResource("Object", table: "Capture") }
    static var modeArea: LocalizedStringResource { LocalizedStringResource("Area", table: "Capture") }
    static var modeObjectSummary: LocalizedStringResource { LocalizedStringResource("Things up to ~1 m — for printing and AR", table: "Capture") }
    static var modeAreaSummary: LocalizedStringResource { LocalizedStringResource("A piece of a surface: a wall, a trunk, a flower bed", table: "Capture") }
    static var captureModes: LocalizedStringResource { LocalizedStringResource("Capture modes", table: "Capture") }
    static var hide: LocalizedStringResource { LocalizedStringResource("Hide", table: "Capture") }
    static var auto: LocalizedStringResource { LocalizedStringResource("Auto", table: "Capture") }
    static var manual: LocalizedStringResource { LocalizedStringResource("Manual", table: "Capture") }
    static var automaticShots: LocalizedStringResource { LocalizedStringResource("Automatic shots", table: "Capture") }
    static var takeShot: LocalizedStringResource { LocalizedStringResource("Take a shot", table: "Capture") }
    static var preparingCamera: LocalizedStringResource { LocalizedStringResource("Preparing the camera", table: "Capture") }

    // Permission (S03)
    static var permissionTitle: LocalizedStringResource { LocalizedStringResource("Camera and LiDAR", table: "Capture") }
    static var permissionMessage: LocalizedStringResource { LocalizedStringResource("Needed to capture. Frames don't leave your device.", table: "Capture") }
    static var permissionNext: LocalizedStringResource { LocalizedStringResource("Next: the iOS permission prompt", table: "Capture") }

    // Unsupported, no room to start
    static var unsupportedTitle: LocalizedStringResource { LocalizedStringResource("Capture unavailable", table: "Capture") }
    static var unsupportedMessage: LocalizedStringResource {
        LocalizedStringResource("This device has no Object Capture: it needs an iPhone or iPad with LiDAR and an A14 chip or newer.", table: "Capture")
    }
    static var noRoomTitle: LocalizedStringResource { LocalizedStringResource("Not enough space", table: "Capture") }
    static func noRoomMessage(_ needed: String) -> LocalizedStringResource {
        LocalizedStringResource("Capture needs at least \(needed) free. Free up space and try again.", table: "Capture")
    }

    // Tips (S07)
    static var tipSurfaceTitle: LocalizedStringResource { LocalizedStringResource("Matte, contrasting surface", table: "Capture") }
    static var tipSurfaceMessage: LocalizedStringResource {
        LocalizedStringResource("Put the object on a matte surface that differs from it. Gloss and glass get in the way.", table: "Capture")
    }
    static var tipLightTitle: LocalizedStringResource { LocalizedStringResource("Even, soft light", table: "Capture") }
    static var tipLightMessage: LocalizedStringResource {
        LocalizedStringResource("No harsh shadows or glare. A cloudy day by a window is ideal.", table: "Capture")
    }
    static var tipMotionTitle: LocalizedStringResource { LocalizedStringResource("Walk around slowly", table: "Capture") }
    static var tipMotionMessage: LocalizedStringResource {
        LocalizedStringResource("The object stays put, you move in a circle. Keep it in the frame.", table: "Capture")
    }
    static var tipFlipTitle: LocalizedStringResource { LocalizedStringResource("Flip it for the bottom", table: "Capture") }
    static var tipFlipMessage: LocalizedStringResource {
        LocalizedStringResource("After the first lap, lay the object on its side: the model gets a closed bottom.", table: "Capture")
    }
    static func tipPosition(_ index: Int, of count: Int) -> LocalizedStringResource {
        LocalizedStringResource("Tip \(index) of \(count)", table: "Capture")
    }
    static var gotIt: LocalizedStringResource { LocalizedStringResource("Got it", table: "Capture") }
    static var dontShowAgain: LocalizedStringResource { LocalizedStringResource("Don't show again", table: "Capture") }

    // Chips (S08, S09)
    static var issueTrackingLost: LocalizedStringResource { LocalizedStringResource("Go back to where you stopped", table: "Capture") }
    static var issueMoreLight: LocalizedStringResource { LocalizedStringResource("More light", table: "Capture") }
    static var issueSlowDown: LocalizedStringResource { LocalizedStringResource("Slow down", table: "Capture") }
    static var issueMoveBack: LocalizedStringResource { LocalizedStringResource("Move back", table: "Capture") }
    static var issueMoveCloser: LocalizedStringResource { LocalizedStringResource("Move closer", table: "Capture") }
    static var issueOutOfFrame: LocalizedStringResource { LocalizedStringResource("Aim at the object", table: "Capture") }
    static var issuePointAtObject: LocalizedStringResource { LocalizedStringResource("Point at the object", table: "Capture") }
    static var issueEnoughShots: LocalizedStringResource { LocalizedStringResource("Enough shots", table: "Capture") }
    static var hintAdjustBox: LocalizedStringResource { LocalizedStringResource("Adjust the box", table: "Capture") }
    static var hintLayOnSide: LocalizedStringResource { LocalizedStringResource("Lay it on its side and aim", table: "Capture") }
    /// The figure is interpolated so the per cent sign is escaped in the key.
    static var hintAreaOverlap: LocalizedStringResource { LocalizedStringResource("Several angles, ~\(70)% overlap", table: "Capture") }
    static var noBoxItsAnArea: LocalizedStringResource { LocalizedStringResource("No box — it's an area", table: "Capture") }
    static var startCapture: LocalizedStringResource { LocalizedStringResource("Start capture", table: "Capture") }

    // Lasting hints and stalled shots (S08, S09; `CaptureGuidance`)
    static var guideMoveBack: LocalizedStringResource { LocalizedStringResource("Move back to 30–50 cm", table: "Capture") }
    static var guideAimBox: LocalizedStringResource { LocalizedStringResource("Aim the box at the object", table: "Capture") }
    static var whyTrackingLost: LocalizedStringResource {
        LocalizedStringResource("Aim at what you shot last and hold still for a moment.", table: "Capture")
    }
    static var whyTooDark: LocalizedStringResource {
        LocalizedStringResource("Too dark to take shots: turn on a lamp or move to a window.", table: "Capture")
    }
    static var whyLowLight: LocalizedStringResource {
        LocalizedStringResource("In dim light the model comes out worse: turn on a lamp or move to a window.", table: "Capture")
    }
    static var whyTooClose: LocalizedStringResource { LocalizedStringResource("Too close: the camera can't see the whole object.", table: "Capture") }
    static var whyTooFar: LocalizedStringResource {
        LocalizedStringResource("Too far: the object should fill most of the frame.", table: "Capture")
    }
    static var whyMovingTooFast: LocalizedStringResource { LocalizedStringResource("Shots blur: move smoothly, a step at a time.", table: "Capture") }
    static var whyOutOfFrame: LocalizedStringResource {
        LocalizedStringResource("Keep the object in the middle of the frame as you walk.", table: "Capture")
    }
    static var whyObjectNotDetected: LocalizedStringResource {
        LocalizedStringResource("Shots are taken only while the camera sees the object.", table: "Capture")
    }
    static var noShotsTitle: LocalizedStringResource { LocalizedStringResource("No shots are being taken", table: "Capture") }
    static var noShotsWalkAround: LocalizedStringResource {
        LocalizedStringResource("Walk slowly around the object: each shot needs a new angle.", table: "Capture")
    }

    // HUD and pause (S09)
    static var pause: LocalizedStringResource { LocalizedStringResource("Pause", table: "Capture") }
    static var finish: LocalizedStringResource { LocalizedStringResource("Finish", table: "Capture") }
    static func shotsLeft(_ count: Int) -> LocalizedStringResource { LocalizedStringResource("\(count) left before the limit", table: "Capture") }
    static func framesAtLimit(_ count: Int) -> LocalizedStringResource { LocalizedStringResource("\(count) frames — the limit", table: "Capture") }
    static func pausedPass(_ pass: Int, of total: Int) -> LocalizedStringResource {
        LocalizedStringResource("Paused · pass \(pass) of \(total)", table: "Capture")
    }
    static var paused: LocalizedStringResource { LocalizedStringResource("Paused", table: "Capture") }
    static func framesSaved(_ count: Int) -> LocalizedStringResource { LocalizedStringResource("\(count) frames saved", table: "Capture") }
    static var endPass: LocalizedStringResource { LocalizedStringResource("End pass", table: "Capture") }
    static var cancelCapture: LocalizedStringResource { LocalizedStringResource("Cancel capture", table: "Capture") }
    static var finishCapture: LocalizedStringResource { LocalizedStringResource("Finish capture", table: "Capture") }
    static var wait: LocalizedStringResource { LocalizedStringResource("Wait", table: "Capture") }
    static var cancelQuestion: LocalizedStringResource { LocalizedStringResource("Cancel the capture?", table: "Capture") }
    static func framesWillBeDeleted(_ count: Int) -> LocalizedStringResource {
        LocalizedStringResource("\(count) frames will be deleted.", table: "Capture")
    }
    static var deleteCapture: LocalizedStringResource { LocalizedStringResource("Delete capture", table: "Capture") }
    static var keepCapturing: LocalizedStringResource { LocalizedStringResource("Keep capturing", table: "Capture") }
    static var storageFullTitle: LocalizedStringResource { LocalizedStringResource("Out of space", table: "Capture") }
    static func storageFullMessage(_ frames: Int) -> LocalizedStringResource {
        LocalizedStringResource("Capture stopped so nothing gets lost. \(frames) frames saved.", table: "Capture")
    }

    // Between passes (S10)
    static func passDone(_ pass: Int) -> LocalizedStringResource { LocalizedStringResource("Pass \(pass) done", table: "Capture") }
    static var lapDoneWhatNext: LocalizedStringResource { LocalizedStringResource("Lap done! What next?", table: "Capture") }
    static var whatNext: LocalizedStringResource { LocalizedStringResource("What next?", table: "Capture") }
    static var allLapsDone: LocalizedStringResource { LocalizedStringResource("All laps done", table: "Capture") }
    static var levelsWhy: LocalizedStringResource {
        LocalizedStringResource("A quick model is enough for a test. Each lap makes it more accurate.", table: "Capture")
    }
    static var doneQuickModel: LocalizedStringResource { LocalizedStringResource("Done — quick model", table: "Capture") }
    static var doneFullModel: LocalizedStringResource { LocalizedStringResource("Done — full model", table: "Capture") }
    static var gapOpenBottom: LocalizedStringResource { LocalizedStringResource("No bottom: it stays open", table: "Capture") }
    static var gapLessDetail: LocalizedStringResource { LocalizedStringResource("Less detail", table: "Capture") }
    static var gapNone: LocalizedStringResource { LocalizedStringResource("All three laps are in", table: "Capture") }
    static var anotherLap: LocalizedStringResource { LocalizedStringResource("Another lap — more accurate model", table: "Capture") }
    static var lapFlipForBottom: LocalizedStringResource { LocalizedStringResource("Lay it on its side: the model gets a bottom", table: "Capture") }
    static var lapFlipOtherSide: LocalizedStringResource { LocalizedStringResource("Lay it on another side: more detail", table: "Capture") }
    static var lapHigherNoTexture: LocalizedStringResource {
        LocalizedStringResource("A lap from higher up: too little texture to flip", table: "Capture")
    }
    static var otherLapHigher: LocalizedStringResource { LocalizedStringResource("Can't be flipped? Do a lap from higher up", table: "Capture") }
    static var otherLapFlip: LocalizedStringResource { LocalizedStringResource("Flip it anyway", table: "Capture") }

    // Review (S11)
    static var reviewTitle: LocalizedStringResource { LocalizedStringResource("Capture review", table: "Capture") }
    static var back: LocalizedStringResource { LocalizedStringResource("Back", table: "Capture") }
    static var pointCloud: LocalizedStringResource { LocalizedStringResource("Point cloud", table: "Capture") }
    static var fewFrames: LocalizedStringResource { LocalizedStringResource("Few frames: the model may come out incomplete", table: "Capture") }
    static var onePassOpenBottom: LocalizedStringResource { LocalizedStringResource("One pass: the bottom stays open", table: "Capture") }
    static var keptAfterInterruption: LocalizedStringResource {
        LocalizedStringResource("Saved after an interruption: we'll process what was captured", table: "Capture")
    }
    static var onDevice: LocalizedStringResource { LocalizedStringResource("On device", table: "Capture") }
    static var onDeviceDetail: LocalizedStringResource { LocalizedStringResource("~3–5 min · up to 50k triangles", table: "Capture") }
    static var later: LocalizedStringResource { LocalizedStringResource("Later", table: "Capture") }
    static var laterDetail: LocalizedStringResource { LocalizedStringResource("We'll keep the raw data", table: "Capture") }
    static var nameLabel: LocalizedStringResource { LocalizedStringResource("name", table: "Capture") }
    static var scanName: LocalizedStringResource { LocalizedStringResource("Scan name", table: "Capture") }
    static var addShots: LocalizedStringResource { LocalizedStringResource("Add shots", table: "Capture") }
    static var process: LocalizedStringResource { LocalizedStringResource("Process", table: "Capture") }
    static var save: LocalizedStringResource { LocalizedStringResource("Save", table: "Capture") }
    static var savingCapture: LocalizedStringResource { LocalizedStringResource("Saving the capture…", table: "Capture") }

    // Session failure (S29)
    static var interruptedTitle: LocalizedStringResource { LocalizedStringResource("Capture interrupted", table: "Capture") }
    static var cameraStoppedTitle: LocalizedStringResource { LocalizedStringResource("Camera stopped", table: "Capture") }
    static var trackingLostTitle: LocalizedStringResource { LocalizedStringResource("Tracking lost", table: "Capture") }
    static func failureKeptFrames(_ frames: Int) -> LocalizedStringResource {
        LocalizedStringResource("\(frames) frames saved. You can process what was captured.", table: "Capture")
    }
    static var failureNoFrames: LocalizedStringResource { LocalizedStringResource("Nothing was captured yet. Try again in a moment.", table: "Capture") }
    static var saveWhatWasCaptured: LocalizedStringResource { LocalizedStringResource("Save what was captured", table: "Capture") }

    // Quick LiDAR (S12)
    static var modeQuickLidar: LocalizedStringResource { LocalizedStringResource("Quick LiDAR", table: "Capture") }
    static var modeQuickLidarSummary: LocalizedStringResource { LocalizedStringResource("Rooms, furniture, people, cars — a live mesh", table: "Capture") }
    static var detail: LocalizedStringResource { LocalizedStringResource("Detail", table: "Capture") }
    static var detailNormal: LocalizedStringResource { LocalizedStringResource("Normal", table: "Capture") }
    static var detailHigh: LocalizedStringResource { LocalizedStringResource("High", table: "Capture") }
    static var detailLockedHint: LocalizedStringResource { LocalizedStringResource("Chosen before recording", table: "Capture") }
    static var limitArea: LocalizedStringResource { LocalizedStringResource("Limit", table: "Capture") }
    static var limitAreaHint: LocalizedStringResource {
        LocalizedStringResource("Keeps the scan inside a 2 m box around what you aim at", table: "Capture")
    }
    static func distanceGood(_ metres: String) -> LocalizedStringResource { LocalizedStringResource("\(metres) m · good", table: "Capture") }
    static func distanceTooClose(_ metres: String) -> LocalizedStringResource { LocalizedStringResource("\(metres) m · move back", table: "Capture") }
    static func distanceTooFar(_ metres: String) -> LocalizedStringResource { LocalizedStringResource("\(metres) m · move closer", table: "Capture") }
    static var distanceUnknown: LocalizedStringResource { LocalizedStringResource("No depth here", table: "Capture") }
    static func sceneExtent(_ x: String, _ y: String, _ z: String) -> LocalizedStringResource {
        LocalizedStringResource("\(x) × \(y) × \(z) m", table: "Capture")
    }
    static var sceneSize: LocalizedStringResource { LocalizedStringResource("Scene size", table: "Capture") }
    static var coverage: LocalizedStringResource { LocalizedStringResource("Coverage", table: "Capture") }
    static var coverageGood: LocalizedStringResource { LocalizedStringResource("captured", table: "Capture") }
    static var coveragePartial: LocalizedStringResource { LocalizedStringResource("partly", table: "Capture") }
    static var coverageNone: LocalizedStringResource { LocalizedStringResource("missing", table: "Capture") }
    static var issueSceneLimit: LocalizedStringResource { LocalizedStringResource("Scene limit reached", table: "Capture") }
    static var issueAimAtSurface: LocalizedStringResource { LocalizedStringResource("Aim at a surface", table: "Capture") }
    /// Quick LiDAR: the pose jumped, fusion holds until it settles.
    static var issueHoldStill: LocalizedStringResource { LocalizedStringResource("Hold still…", table: "Capture") }
    static var buildingModel: LocalizedStringResource { LocalizedStringResource("Building the model…", table: "Capture") }
    static var modelNotBuiltTitle: LocalizedStringResource { LocalizedStringResource("Model not built", table: "Capture") }
    static var modelNotBuiltMessage: LocalizedStringResource {
        LocalizedStringResource("The raw data is saved. Process it again from the library.", table: "Capture")
    }
    static var recordingWillBeDeleted: LocalizedStringResource {
        LocalizedStringResource("The recording and its data will be deleted.", table: "Capture")
    }
    static var quickLidarTips: LocalizedStringResource { LocalizedStringResource("Quick LiDAR tips", table: "Capture") }
    static var tipRangeTitle: LocalizedStringResource { LocalizedStringResource("0.3–3 m from the surface", table: "Capture") }
    static var tipRangeMessage: LocalizedStringResource {
        LocalizedStringResource("The LiDAR sees best at this distance. The chip at the top left shows it.", table: "Capture")
    }
    static var tipSweepTitle: LocalizedStringResource { LocalizedStringResource("Move slowly, sweep every side", table: "Capture") }
    static var tipSweepMessage: LocalizedStringResource {
        LocalizedStringResource("Walk around and look at each surface from more than one angle.", table: "Capture")
    }
    static var tipCoverageTitle: LocalizedStringResource { LocalizedStringResource("Fill in the grey", table: "Capture") }
    static var tipCoverageMessage: LocalizedStringResource {
        LocalizedStringResource("White is captured. Grey and hatched places need another look.", table: "Capture")
    }
    static var tipMirrorsTitle: LocalizedStringResource { LocalizedStringResource("Mirrors and glass", table: "Capture") }
    static var tipMirrorsMessage: LocalizedStringResource {
        LocalizedStringResource("They add a room behind the wall. Lidarka removes flat mirrors itself; for glass or odd glare, use Limit or crop after the scan.", table: "Capture")
    }

    // VoiceOver
    static func progressAnnouncement(_ percent: Int) -> LocalizedStringResource { LocalizedStringResource("Progress \(percent)%", table: "Capture") }
    static var capturePaused: LocalizedStringResource { LocalizedStringResource("Capture paused", table: "Capture") }
    static var captureResumed: LocalizedStringResource { LocalizedStringResource("Capture resumed", table: "Capture") }

    /// Every resource above, functions with sample arguments: the tests walk this list.
    static var all: [LocalizedStringResource] {
        [
            close, tips, continueAction, backToLibrary, tryAgain, scanNamePrefix, framesCount(84), passesCount(3),
            modeObject, modeArea, modeObjectSummary, modeAreaSummary, captureModes, hide, auto, manual,
            automaticShots, takeShot, preparingCamera,
            permissionTitle, permissionMessage, permissionNext,
            unsupportedTitle, unsupportedMessage, noRoomTitle, noRoomMessage("300 MB"),
            tipSurfaceTitle, tipSurfaceMessage, tipLightTitle, tipLightMessage, tipMotionTitle, tipMotionMessage,
            tipFlipTitle, tipFlipMessage, tipPosition(2, of: 4), gotIt, dontShowAgain,
            issueTrackingLost, issueMoreLight, issueSlowDown, issueMoveBack, issueMoveCloser, issueOutOfFrame,
            issuePointAtObject, issueEnoughShots, hintAdjustBox, hintLayOnSide, hintAreaOverlap, noBoxItsAnArea,
            startCapture,
            guideMoveBack, guideAimBox, whyTrackingLost, whyTooDark, whyLowLight, whyTooClose, whyTooFar,
            whyMovingTooFast, whyOutOfFrame, whyObjectNotDetected, noShotsTitle, noShotsWalkAround,
            pause, finish, shotsLeft(30), framesAtLimit(200), pausedPass(1, of: 3), paused, framesSaved(84), endPass,
            cancelCapture, finishCapture,
            wait, cancelQuestion, framesWillBeDeleted(84), deleteCapture, keepCapturing, storageFullTitle,
            storageFullMessage(84),
            passDone(1), lapDoneWhatNext, whatNext, allLapsDone, levelsWhy, doneQuickModel, doneFullModel,
            gapOpenBottom, gapLessDetail, gapNone, anotherLap, lapFlipForBottom, lapFlipOtherSide, lapHigherNoTexture,
            otherLapHigher, otherLapFlip,
            reviewTitle, back, pointCloud, fewFrames, onePassOpenBottom, keptAfterInterruption, onDevice,
            onDeviceDetail, later, laterDetail, nameLabel, scanName, addShots, process, save, savingCapture,
            interruptedTitle, cameraStoppedTitle, trackingLostTitle, failureKeptFrames(84), failureNoFrames,
            saveWhatWasCaptured,
            progressAnnouncement(50), capturePaused, captureResumed,
            modeQuickLidar, modeQuickLidarSummary, detail, detailNormal, detailHigh, detailLockedHint, limitArea,
            limitAreaHint, distanceGood("1.8"), distanceTooClose("0.2"), distanceTooFar("3.4"), distanceUnknown,
            sceneExtent("4.2", "3.1", "2.6"), sceneSize, coverage, coverageGood, coveragePartial, coverageNone,
            issueSceneLimit, issueAimAtSurface, issueHoldStill, buildingModel, modelNotBuiltTitle, modelNotBuiltMessage,
            recordingWillBeDeleted, quickLidarTips, tipRangeTitle, tipRangeMessage, tipSweepTitle, tipSweepMessage,
            tipCoverageTitle, tipCoverageMessage, tipMirrorsTitle, tipMirrorsMessage,
        ]
    }
}

extension CaptureL10n {
    static func title(of mode: CaptureMode) -> LocalizedStringResource {
        switch mode {
        case .area: modeArea
        case .quickLidar: modeQuickLidar
        // Photos are never captured here (`CaptureModes`).
        case .object, .room, .photos: modeObject
        }
    }

    static func summary(of mode: CaptureMode) -> LocalizedStringResource {
        switch mode {
        case .area: modeAreaSummary
        case .quickLidar: modeQuickLidarSummary
        case .object, .room, .photos: modeObjectSummary
        }
    }

    static func title(of issue: CaptureIssue) -> LocalizedStringResource {
        switch issue {
        case .trackingLost: issueTrackingLost
        case .tooDark, .lowLight: issueMoreLight
        case .movingTooFast: issueSlowDown
        case .tooClose: issueMoveBack
        case .tooFar: issueMoveCloser
        case .outOfFrame: issueOutOfFrame
        case .objectNotDetected: issuePointAtObject
        case .shotLimitReached: issueEnoughShots
        }
    }

    /// A lasting hint's headline; when shots stall, «Кадри не знімаються».
    static func title(of guidance: CaptureGuidance) -> LocalizedStringResource {
        guard !guidance.isStalled, let issue = guidance.issue else { return noShotsTitle }
        return action(for: issue)
    }

    /// Under the headline: why it matters; when shots stall, what to do about it.
    static func message(of guidance: CaptureGuidance) -> LocalizedStringResource {
        guard let issue = guidance.issue else { return noShotsWalkAround }
        return guidance.isStalled ? action(for: issue) : reason(for: issue)
    }

    /// What to do, in a few words: the chip's wording, more precise where a chip has no room.
    static func action(for issue: CaptureIssue) -> LocalizedStringResource {
        switch issue {
        case .tooClose: guideMoveBack
        case .objectNotDetected: guideAimBox
        default: title(of: issue)
        }
    }

    static func reason(for issue: CaptureIssue) -> LocalizedStringResource {
        switch issue {
        case .trackingLost: whyTrackingLost
        case .tooDark: whyTooDark
        case .lowLight: whyLowLight
        case .tooClose: whyTooClose
        case .tooFar: whyTooFar
        case .movingTooFast: whyMovingTooFast
        case .outOfFrame: whyOutOfFrame
        case .objectNotDetected, .shotLimitReached: whyObjectNotDetected
        }
    }

    /// The HUD's shot counter on screen.
    static func text(of counter: CaptureShotCounter) -> LocalizedStringResource {
        switch counter {
        case .count(let shots): framesCount(shots)
        case .nearLimit(_, let remaining): shotsLeft(remaining)
        case .atLimit(let shots): framesAtLimit(shots)
        }
    }

    /// The counter for VoiceOver: near the limit, the count as well as what is left.
    static func accessibilityText(of counter: CaptureShotCounter) -> String {
        switch counter {
        case .nearLimit(let shots, let remaining):
            String(localized: framesCount(shots)) + ", " + String(localized: shotsLeft(remaining))
        case .count, .atLimit:
            String(localized: text(of: counter))
        }
    }
}
