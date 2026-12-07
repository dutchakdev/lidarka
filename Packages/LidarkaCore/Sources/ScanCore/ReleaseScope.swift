/// What this release ships beyond the core: one switch per part that is designed (and partly built)
/// but not in 1.0. A switch that is off means the app never mentions that part: no capability row,
/// no onboarding line, no «in development» teaser (product plan, P7 «Чесність»; App Review 2.3.1).
/// The strings stay in the catalogs and the code stays in place, so flipping a switch on in the
/// commit that ships the part brings everything back as it was. `AppTests/ReleaseScopeTextTests`
/// fails when a line that names a switched-off part can reach the screen.
public struct ReleaseScope: Equatable, Sendable {
    /// Room capture (RoomPlan with a parallel LiDAR mesh, product plan §4).
    public var roomMode: Bool
    /// The free Mac companion that reconstructs captures in full detail (product plan §7.4).
    public var macApp: Bool

    public init(roomMode: Bool, macApp: Bool) {
        self.roomMode = roomMode
        self.macApp = macApp
    }

    /// This build: neither rooms nor the Mac app are in 1.0.
    public static let current = ReleaseScope(roomMode: false, macApp: false)
    /// Every switch on: the scope the plan aims at (tests check the switched-on texts with it).
    public static let everything = ReleaseScope(roomMode: true, macApp: true)

    /// The capture modes this release names anywhere (capability rows, onboarding), in their order.
    public var listedModes: [CaptureMode] {
        CaptureMode.allCases.filter { $0 != .room || roomMode }
    }
}
