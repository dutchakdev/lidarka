import Foundation

/// The copy components own (source `en`; `uk` in Resources/Localizable.xcstrings, from the design PDF
/// where it has the text). Screens pass their own strings into components as `Text`.
///
/// Add a string here, to `all` and to the catalog: LocalizationTests fail otherwise.
enum L10n {
    // Common
    static var loading: LocalizedStringResource { string("Loading") }
    static var close: LocalizedStringResource { string("Close") }
    static var moreInfo: LocalizedStringResource { string("More info") }
    static var progress: LocalizedStringResource { string("Progress") }
    static func percent(_ value: Int) -> LocalizedStringResource { string("\(value)%") }

    // ScanButton (sheets 3, 5)
    static var scan: LocalizedStringResource { string("Scan") }
    static var importModels: LocalizedStringResource { string("Import") }

    // StatusBadge (sheets 3, 5)
    static func processing(_ percent: Int) -> LocalizedStringResource { string("Processing \(percent)%") }
    static var queued: LocalizedStringResource { string("Queued") }
    static var maximumOnMac: LocalizedStringResource { string("Maximum · Mac") }
    static var rawOnly: LocalizedStringResource { string("Raw data only") }
    static var failed: LocalizedStringResource { string("Error") }
    static var imported: LocalizedStringResource { string("Imported") }
    static var demo: LocalizedStringResource { string("Demo") }

    // StorageMeter (sheets 6, 16)
    static var models: LocalizedStringResource { string("Models") }
    static var rawData: LocalizedStringResource { string("Raw data") }
    static var cache: LocalizedStringResource { string("Cache") }

    // ProgressStages (sheet 12)
    static var stageFrames: LocalizedStringResource { string("Frames") }
    static var stageReconstruction: LocalizedStringResource { string("Reconstruction") }
    static var stageTextures: LocalizedStringResource { string("Textures") }
    static var stageSaving: LocalizedStringResource { string("Saving") }
    static func stage(_ index: Int, of count: Int) -> LocalizedStringResource {
        string("Stage \(index) of \(count)")
    }
    static func minutesLeft(_ minutes: Int) -> LocalizedStringResource { string("~\(minutes) min") }
    static var underAMinute: LocalizedStringResource { string("<1 min") }

    // DeviceCapabilityRow (sheet 1)
    static var available: LocalizedStringResource { string("Available") }
    static var partial: LocalizedStringResource { string("Partial") }
    static var unavailable: LocalizedStringResource { string("Unavailable") }

    // AccuracyBadge (sheets 6, 13)
    static var accuracy: LocalizedStringResource { string("Accuracy") }
    static func plusMinusMillimeters(_ value: String) -> LocalizedStringResource { string("±\(value) mm") }
    static var methodLiDAR: LocalizedStringResource { string("LiDAR") }
    static var methodCalibration: LocalizedStringResource { string("Calibration") }
    static var methodMac: LocalizedStringResource { string("Mac") }
    static var methodLiDARAndMac: LocalizedStringResource { string("LiDAR + Mac") }
    static var matchesLiDAR: LocalizedStringResource { string("Matches LiDAR") }
    static var methodMedian: LocalizedStringResource { string("median") }

    // HUDCounter (sheets 8, 11, 19)
    static func pass(_ current: Int, of total: Int) -> LocalizedStringResource {
        string("Pass \(current) of \(total)")
    }
    static func frames(_ captured: Int, of target: Int) -> LocalizedStringResource {
        string("Frames: \(captured) of \(target)")
    }
    static var recording: LocalizedStringResource { string("Recording") }

    // ShutterButton (sheets 7, 11)
    static var startCapture: LocalizedStringResource { string("Start capture") }
    static var stopCapture: LocalizedStringResource { string("Stop capture") }
    static var processingShort: LocalizedStringResource { string("Processing") }

    // InterruptKind (sheets 2, 9, 17; cooling without a timer: docs/05-design-review.md, fix 1)
    static var callTitle: LocalizedStringResource { string("Call") }
    static var callMessage: LocalizedStringResource { string("We'll bring you back to the same spot.") }
    static var continueAction: LocalizedStringResource { string("Continue") }
    static var warmTitle: LocalizedStringResource { string("Device is hot") }
    static var warmMessage: LocalizedStringResource { string("Preview quality is reduced.") }
    static var gotIt: LocalizedStringResource { string("Got it") }
    static var coolDownTitle: LocalizedStringResource { string("Let the device cool down") }
    static var coolDownMessage: LocalizedStringResource {
        string("Your capture is saved. We'll continue once the device cools down.")
    }
    static func batteryTitle(_ percent: Int) -> LocalizedStringResource { string("Battery \(percent)%") }
    static var batteryMessage: LocalizedStringResource { string("Finish the pass or plug in.") }
    static var finish: LocalizedStringResource { string("Finish") }
    static var storageTitle: LocalizedStringResource { string("Low storage") }
    static func storageMessage(_ free: String) -> LocalizedStringResource {
        string("\(free) free — capture will stop soon.")
    }
    static var freeUp: LocalizedStringResource { string("Free up") }
    static var interruptedTitle: LocalizedStringResource { string("Processing interrupted") }
    static var interruptedMessage: LocalizedStringResource { string("We'll resume from the last stage.") }
    static var resume: LocalizedStringResource { string("Resume") }
    static var corruptedTitle: LocalizedStringResource { string("Model file is damaged") }
    static var corruptedMessage: LocalizedStringResource { string("Raw data is intact.") }
    static var reprocess: LocalizedStringResource { string("Reprocess") }
    static var trackingTitle: LocalizedStringResource { string("Tracking lost") }
    static var trackingMessage: LocalizedStringResource { string("Go back to where you stopped.") }
    static var cameraBusyTitle: LocalizedStringResource { string("Camera in use") }
    static var cameraBusyMessage: LocalizedStringResource {
        string("Another app is using the camera. Close it and capture continues from the same spot.")
    }
    static var tryAgain: LocalizedStringResource { string("Try again") }
    static var cameraDeniedTitle: LocalizedStringResource { string("No camera access") }
    static var cameraDeniedMessage: LocalizedStringResource {
        string("Turn on Camera for Lidarka in iOS Settings. The library and export work without it.")
    }
    static var openSettings: LocalizedStringResource { string("Open Settings") }
    static var toLibrary: LocalizedStringResource { string("Go to library") }

    /// Every resource above, functions with sample arguments: the tests walk this list.
    static var all: [LocalizedStringResource] {
        [
            loading, close, moreInfo, progress, percent(42),
            scan, importModels,
            processing(42), queued, maximumOnMac, rawOnly, failed, imported, demo,
            models, rawData, cache,
            stageFrames, stageReconstruction, stageTextures, stageSaving, stage(2, of: 4), minutesLeft(3), underAMinute,
            available, partial, unavailable,
            accuracy, plusMinusMillimeters("2"), methodLiDAR, methodCalibration, methodMac, methodLiDARAndMac,
            matchesLiDAR, methodMedian,
            pass(1, of: 3), frames(84, of: 200), recording,
            startCapture, stopCapture, processingShort,
            callTitle, callMessage, continueAction, warmTitle, warmMessage, gotIt, coolDownTitle, coolDownMessage,
            batteryTitle(9), batteryMessage, finish, storageTitle, storageMessage("480 MB"), freeUp,
            interruptedTitle, interruptedMessage, resume, corruptedTitle, corruptedMessage, reprocess,
            trackingTitle, trackingMessage, cameraBusyTitle, cameraBusyMessage, tryAgain,
            cameraDeniedTitle, cameraDeniedMessage, openSettings, toLibrary,
        ]
    }
}
