import Foundation
import FusionCore
import ScanCore

/// «AI-обробка» (AI cleanup)'s copy: source `en`, `uk` in the String Catalog table `AI`
/// (App/AI/AI.xcstrings). docs/dev/ai-cleanup.md.
///
/// The lines are reachable only through a value of this type, and there is one only while
/// `ReleaseScope.aiProcessing` is on: a release without AI cleanup can't show a word of it (product
/// plan P7, App Review 2.3.1; `ReleaseScopeTextTests`). The lines that read differently with AI on
/// (what supporters get, the onboarding's «everything is free») are here too; `ScopedText` picks them.
///
/// Add a string here, to `all` and to the catalog: AIStringsTests fail otherwise.
struct AIText: Sendable {
    /// Each resource names the table literally, so Xcode's string extraction files it here too.
    static let table = "AI"

    /// Nil when this release has no AI cleanup.
    init?(scope: ReleaseScope = .current) {
        guard scope.aiProcessing else { return nil }
    }

    // The action, the supporters' switch
    var title: LocalizedStringResource { LocalizedStringResource("AI cleanup", table: "AI") }
    var whatItDoes: LocalizedStringResource {
        LocalizedStringResource(
            "AI cleanup recognises the scan and does what fits. An object: it cuts the object out, without the table, the room around it or hands. A room: it removes people and what moved, straightens the walls and floor and fills small holes. The result is a new model version; the original stays.",
            table: "AI")
    }
    /// Said once, in the sheet: where it runs.
    var onDevice: LocalizedStringResource {
        LocalizedStringResource("It runs on this device, offline. Nothing is uploaded.", table: "AI")
    }
    var toggleDetail: LocalizedStringResource {
        LocalizedStringResource("Cuts the object out of a scan or cleans up a room. In the viewer, on Quick LiDAR scans.", table: "AI")
    }

    // Early access (not a supporter)
    var earlyAccess: LocalizedStringResource { LocalizedStringResource("Early access for supporters", table: "AI") }
    var earlyAccessNote: LocalizedStringResource {
        LocalizedStringResource(
            "An experimental feature: supporters try it first, as a thank-you. Every core feature stays free.", table: "AI")
    }
    var aboutSupport: LocalizedStringResource { LocalizedStringResource("About support", table: "AI") }

    // Before it runs
    var start: LocalizedStringResource { LocalizedStringResource("Start", table: "AI") }
    var takesAWhile: LocalizedStringResource {
        LocalizedStringResource("This can take a few minutes; keep Lidarka open. You can cancel at any time.", table: "AI")
    }
    var reasonNotQuickLidar: LocalizedStringResource {
        LocalizedStringResource(
            "AI cleanup works on Quick LiDAR scans made in Lidarka: it needs their LiDAR depth and keyframes.", table: "AI")
    }
    var reasonNoRawData: LocalizedStringResource {
        LocalizedStringResource("This scan's raw data is deleted, and AI cleanup needs it.", table: "AI")
    }
    var reasonBusy: LocalizedStringResource {
        LocalizedStringResource("The scan is being processed. Try again when it's done.", table: "AI")
    }
    var reasonNoOriginal: LocalizedStringResource {
        LocalizedStringResource("The scan's own model is gone, and AI cleanup starts from it.", table: "AI")
    }

    // While it runs
    var preparing: LocalizedStringResource { LocalizedStringResource("Reading the scan…", table: "AI") }
    func looking(_ done: Int, of total: Int) -> LocalizedStringResource {
        LocalizedStringResource("Recognising the scan: frame \(done) of \(total)", table: "AI")
    }
    var cuttingOut: LocalizedStringResource { LocalizedStringResource("Cutting out the object…", table: "AI") }
    var cleaningUp: LocalizedStringResource { LocalizedStringResource("Cleaning up the space…", table: "AI") }
    var saving: LocalizedStringResource { LocalizedStringResource("Saving the new version…", table: "AI") }
    var cancelling: LocalizedStringResource { LocalizedStringResource("Cancelling…", table: "AI") }

    // What it did
    var cutOutTitle: LocalizedStringResource { LocalizedStringResource("Object cut out", table: "AI") }
    /// The share is formatted («72 %»).
    func cutOutMessage(_ share: String) -> LocalizedStringResource {
        LocalizedStringResource("Removed what was around the object: \(share) of the model.", table: "AI")
    }
    var cleanedTitle: LocalizedStringResource { LocalizedStringResource("Space cleaned up", table: "AI") }
    var peopleRemoved: LocalizedStringResource { LocalizedStringResource("People removed", table: "AI") }
    var movingThingsRemoved: LocalizedStringResource {
        LocalizedStringResource("What moved during the scan removed", table: "AI")
    }
    var surfacesStraightened: LocalizedStringResource {
        LocalizedStringResource("Walls and floor straightened", table: "AI")
    }
    func holesFilled(_ count: Int) -> LocalizedStringResource {
        LocalizedStringResource("Small holes filled: \(count)", table: "AI")
    }
    var looseBitsRemoved: LocalizedStringResource { LocalizedStringResource("Loose bits removed", table: "AI") }
    var savedAsNewVersion: LocalizedStringResource {
        LocalizedStringResource("Saved as a new model version. The original stays: Details › Model versions.", table: "AI")
    }
    var nothingToCleanTitle: LocalizedStringResource { LocalizedStringResource("Nothing to clean up", table: "AI") }
    var nothingToCleanMessage: LocalizedStringResource {
        LocalizedStringResource(
            "This room scan has no people, moving things or bumps to remove. The model stays as it was.", table: "AI")
    }
    var nothingFoundTitle: LocalizedStringResource { LocalizedStringResource("Nothing recognised", table: "AI") }
    var nothingFoundMessage: LocalizedStringResource {
        LocalizedStringResource(
            "Lidarka found neither one object to cut out nor a room's walls and floor. The model stays as it was.", table: "AI")
    }
    var failedTitle: LocalizedStringResource { LocalizedStringResource("AI cleanup didn't finish", table: "AI") }
    var failedMessage: LocalizedStringResource {
        LocalizedStringResource("The model is untouched. Try again.", table: "AI")
    }
    var saveFailedMessage: LocalizedStringResource {
        LocalizedStringResource(
            "Couldn't save the new version. The model is untouched. Check free space and try again.", table: "AI")
    }
    var cancelled: LocalizedStringResource {
        LocalizedStringResource("AI cleanup cancelled. The model is untouched.", table: "AI")
    }

    // Model versions (Details) and the viewer's subtitle
    var versionObject: LocalizedStringResource { LocalizedStringResource("AI: object cut out", table: "AI") }
    var versionSpace: LocalizedStringResource { LocalizedStringResource("AI: space cleaned up", table: "AI") }
    var subtitleObject: LocalizedStringResource { LocalizedStringResource("AI: object", table: "AI") }
    var subtitleSpace: LocalizedStringResource { LocalizedStringResource("AI: space", table: "AI") }

    // The lines that read differently with AI cleanup in the release (`ScopedText`)
    /// The Support screen's line under the pitch, for someone who hasn't supported yet.
    var supportersSee: LocalizedStringResource {
        LocalizedStringResource(
            "Supporters get early access to AI cleanup, see the roadmap and can suggest a feature.", table: "AI")
    }
    /// Onboarding card 2: AI cleanup is early access, so not everything is free; every core feature is.
    var onboardingFree: LocalizedStringResource {
        LocalizedStringResource("Every core feature works without paying, and Lidarka collects nothing.", table: "AI")
    }

    /// Every resource above, functions with sample arguments: the tests walk this list.
    var all: [LocalizedStringResource] {
        [
            title, whatItDoes, onDevice, toggleDetail, earlyAccess, earlyAccessNote, aboutSupport, start, takesAWhile,
            reasonNotQuickLidar, reasonNoRawData, reasonBusy, reasonNoOriginal, preparing, looking(12, of: 48), cuttingOut,
            cleaningUp, saving, cancelling, cutOutTitle, cutOutMessage("72 %"), cleanedTitle, peopleRemoved,
            movingThingsRemoved, surfacesStraightened, holesFilled(3), looseBitsRemoved, savedAsNewVersion,
            nothingToCleanTitle, nothingToCleanMessage, nothingFoundTitle, nothingFoundMessage, failedTitle, failedMessage,
            saveFailedMessage, cancelled, versionObject, versionSpace, subtitleObject, subtitleSpace, supportersSee,
            onboardingFree,
        ]
    }
}

extension AIText {
    /// Why the action can't run on this scan, in one line.
    func reason(_ reason: AICleanupAvailability.Reason) -> LocalizedStringResource {
        switch reason {
        case .notQuickLidar: reasonNotQuickLidar
        case .noRawData: reasonNoRawData
        case .busy: reasonBusy
        case .noOriginal: reasonNoOriginal
        }
    }

    /// What the run is doing now.
    func stage(_ stage: AICleanupStage) -> LocalizedStringResource {
        switch stage {
        case .preparing: preparing
        case .looking(let done, let total): looking(min(done + 1, total), of: total)
        case .cleaning(.object): cuttingOut
        case .cleaning(.space): cleaningUp
        case .saving: saving
        }
    }

    /// A version's name in «Версії моделі».
    func version(_ kind: ModelVersion.Kind) -> LocalizedStringResource? {
        switch kind {
        case .aiObject: versionObject
        case .aiSpace: versionSpace
        case .original, .edited: nil
        }
    }

    /// The viewer subtitle's part for an AI version.
    func subtitle(_ kind: ModelVersion.Kind) -> LocalizedStringResource? {
        switch kind {
        case .aiObject: subtitleObject
        case .aiSpace: subtitleSpace
        case .original, .edited: nil
        }
    }
}
