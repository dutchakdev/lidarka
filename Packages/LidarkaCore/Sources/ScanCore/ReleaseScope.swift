import Foundation

/// What this release ships beyond the core: one switch per part that is designed (and partly built)
/// but not in 1.0, or in 1.0 only if it passes its gate. A switch that is off means the app never
/// mentions that part: no capability row, no onboarding line, no «in development» teaser (product
/// plan, P7 «Чесність»; App Review 2.3.1). The strings stay in the catalogs and the code stays in
/// place, so flipping a switch on in the commit that ships the part brings everything back as it was.
/// `AppTests/ReleaseScopeTextTests` fails when a line that names a switched-off part can reach the
/// screen.
public struct ReleaseScope: Equatable, Sendable {
    /// Room capture (RoomPlan with a parallel LiDAR mesh, product plan §4).
    public var roomMode: Bool
    /// The free Mac companion that reconstructs captures in full detail (product plan §7.4).
    public var macApp: Bool
    /// «AI-обробка» (AI cleanup): early access for supporters, on the device (product plan §6, «AI на
    /// пристрої»). In 1.0 only if the owner's iPhone gate passes (4 of 5 objects cut out cleanly in
    /// ≤ 10 s, 3 of 3 rooms cleaned): otherwise this one line goes to `false` and 1.0 ships without it.
    public var aiProcessing: Bool

    public init(roomMode: Bool, macApp: Bool, aiProcessing: Bool) {
        self.roomMode = roomMode
        self.macApp = macApp
        self.aiProcessing = aiProcessing
    }

    /// This build: neither rooms nor the Mac app are in 1.0; AI cleanup is, while its gate holds.
    public static let current = ReleaseScope(roomMode: false, macApp: false, aiProcessing: true)
        .screenshotVariant(ProcessInfo.processInfo.arguments)
    /// Every switch on: the scope the plan aims at (tests check the switched-on texts with it).
    public static let everything = ReleaseScope(roomMode: true, macApp: true, aiProcessing: true)

    /// The screenshot mode's argument for the 1.0 variant without AI cleanup: `-LKScreenshotAI no`.
    public static let screenshotAIFlag = "-LKScreenshotAI"

    /// This scope as a screenshot-mode launch asks for it (docs/dev/screenshots.md, «Два варіанти»):
    /// `-LKScreenshotFixture … -LKScreenshotAI no` switches AI cleanup off for that launch, so one
    /// screenshot run shoots the App Store set of both 1.0 variants from the same build. Debug builds
    /// only (the screenshot run's): a release build, TestFlight's included, reads no argument here,
    /// and outside the screenshot mode the flag changes nothing.
    public func screenshotVariant(_ arguments: [String]) -> ReleaseScope {
        #if DEBUG
        guard arguments.contains("-LKScreenshotFixture"), let flag = arguments.firstIndex(of: Self.screenshotAIFlag),
              arguments.indices.contains(flag + 1), arguments[flag + 1] == "no"
        else { return self }
        var scope = self
        scope.aiProcessing = false
        return scope
        #else
        return self
        #endif
    }

    /// The capture modes this release names anywhere (capability rows, onboarding), in their order.
    public var listedModes: [CaptureMode] {
        CaptureMode.allCases.filter { $0 != .room || roomMode }
    }
}
