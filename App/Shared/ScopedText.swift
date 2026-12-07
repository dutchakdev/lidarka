import Foundation
import ScanCore

/// Every user-facing line that names a part of the product `ReleaseScope` can switch off: room
/// capture and the Mac app. This file is the only place such lines live, and each reaches the
/// screen only through its switch, so a release without the part never promises it (product plan,
/// P7; App Review 2.3.1). `ReleaseScopeTextTests` scans the string catalogs and the code for lines
/// that mention the Mac app, a floor plan or «in development» anywhere else.
///
/// AI cleanup (`ReleaseScope.aiProcessing`) has a feature of its own, so its lines live with it, in
/// `AIText` (App/AI), which exists only with the switch on; the lines here that read differently
/// with it take theirs from there.
///
/// The switched-off lines are kept word for word (and translated), so flipping a switch brings them
/// back. They were written before the part existed: when one ships, revise its copy in the same
/// commit (a Mac row that still says «in development» would be wrong then).
enum ScopedText {
    // MARK: Rooms (`ReleaseScope.roomMode`)

    /// Onboarding card 1 «Скануй що завгодно», its third line.
    static func onboardingRooms(in scope: ReleaseScope = .current) -> LocalizedStringResource? {
        guard scope.roomMode else { return nil }
        return "Rooms with a floor plan"
    }

    // MARK: The Mac app (`ReleaseScope.macApp`)

    /// The «Максимум на Mac» row under the scan modes (onboarding card 3, Settings › Можливості
    /// пристрою): its title and explanation.
    static func macRow(in scope: ReleaseScope = .current) -> (title: LocalizedStringResource, explanation: LocalizedStringResource)? {
        guard scope.macApp else { return nil }
        return (title: "Maximum on Mac", explanation: "The free Mac app is in development.")
    }

    /// `ModeAvailability.captureOnly`, which only `ReleaseScope.macApp` produces.
    static let captureOnlyTitle: LocalizedStringResource = "Capture here, process on Mac"
    static let captureOnlyExplanation: LocalizedStringResource =
        "Capture here; processing needs the Mac app, which is in development."

    /// The LiDAR tier (LiDAR without Object Capture, iPad Pro 2020): what it does in this release.
    static func lidarTierSummary(in scope: ReleaseScope = .current) -> LocalizedStringResource {
        scope.macApp
            ? "Quick LiDAR here; objects are captured here and processed on your Mac."
            : "Quick LiDAR here; Object and Area need a newer chip."
    }

    /// The accuracy badge's ⓘ in the scan's details (S05).
    static func accuracyExplanation(in scope: ReleaseScope = .current) -> LocalizedStringResource {
        scope.macApp
            ? "The expected error of the model's size, from the LiDAR depth and the reconstruction. A Mac run in full detail narrows it."
            : "The expected error of the model's size, from the LiDAR depth and the reconstruction."
    }

    // MARK: AI cleanup (`ReleaseScope.aiProcessing`)

    /// The Support screen's line under the pitch (and the roadmap's, for someone not supporting):
    /// with AI cleanup, supporters get early access to it.
    static func supportersSee(in scope: ReleaseScope = .current) -> LocalizedStringResource {
        AIText(scope: scope)?.supportersSee ?? SupportL10n.supportersSee
    }

    /// Onboarding card 2's line: with AI cleanup as early access, «every core feature» is free, not
    /// «everything».
    static func onboardingFree(in scope: ReleaseScope = .current) -> LocalizedStringResource {
        AIText(scope: scope)?.onboardingFree ?? "Everything works without paying, and Lidarka collects nothing."
    }
}
