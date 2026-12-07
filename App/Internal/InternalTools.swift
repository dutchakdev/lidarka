import SwiftUI

/// Tools for the team, not for users: the component gallery and the capture lab. They ship in
/// Debug and in TestFlight builds (`LIDARKA_INTERNAL`, which scripts/ci/common.sh sets for every
/// build but an App Store one: `testflight.sh --appstore`, docs/dev/releasing.md) and are compiled
/// out of App Store builds. English only, `Text(verbatim:)`: not localized.
enum InternalTools {
    static var isEnabled: Bool {
        #if DEBUG || LIDARKA_INTERNAL
        true
        #else
        false
        #endif
    }

    /// The library's toolbar menu: off in the screenshot mode, so the pictures (App Store ones
    /// too) show the toolbar users get.
    static var showsMenu: Bool {
        #if DEBUG || LIDARKA_INTERNAL
        ScreenshotFixture.request == nil
        #else
        false
        #endif
    }
}

enum InternalTool: String, Hashable, Identifiable, CaseIterable {
    case components
    case objectCaptureLab
    case developerReport
    #if DEBUG || LIDARKA_INTERNAL
    /// Spike S-AI-2: «Вирізати предмет» (Vision masks) on a Quick LiDAR scan, saved as a new version.
    case objectCleanupLab
    /// Spike S-AI-3: the space cleanup (people, planes, holes, debris) on a Quick LiDAR room scan.
    case spaceCleanupLab
    #endif

    var id: Self { self }

    var title: String {
        switch self {
        case .components: "Components"
        case .objectCaptureLab: "Object Capture lab"
        case .developerReport: "Developer report"
        #if DEBUG || LIDARKA_INTERNAL
        case .objectCleanupLab: "AI cleanup lab"
        case .spaceCleanupLab: "AI space lab"
        #endif
        }
    }

    var symbol: String {
        switch self {
        case .components: "square.grid.2x2"
        case .objectCaptureLab: "flask"
        case .developerReport: "ladybug"
        #if DEBUG || LIDARKA_INTERNAL
        case .objectCleanupLab: "wand.and.stars"
        case .spaceCleanupLab: "house"
        #endif
        }
    }

    @MainActor @ViewBuilder
    var screen: some View {
        switch self {
        case .components: ComponentGalleryScreen()
        case .objectCaptureLab: ObjectCaptureLabScreen()
        case .developerReport: DeveloperReportScreen()
        #if DEBUG || LIDARKA_INTERNAL
        case .objectCleanupLab: ObjectCleanupLabScreen()
        case .spaceCleanupLab: SpaceCleanupLabScreen()
        #endif
        }
    }
}

/// A toolbar menu that opens an internal tool; absent from App Store builds and from screenshots.
struct InternalToolsMenu: ViewModifier {
    @State private var tool: InternalTool?

    @ViewBuilder
    func body(content: Content) -> some View {
        // Compiled out of App Store builds, its lines too (scripts/release/internal-scan.cjs looks
        // for them in the binary).
        #if DEBUG || LIDARKA_INTERNAL
        if InternalTools.showsMenu {
            content
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            ForEach(InternalTool.allCases) { item in
                                Button {
                                    tool = item
                                } label: {
                                    Label { Text(verbatim: item.title) } icon: { Image(systemName: item.symbol) }
                                }
                            }
                        } label: {
                            Image(systemName: "wrench.and.screwdriver")
                                .accessibilityLabel(Text(verbatim: "Internal tools"))
                        }
                    }
                }
                .navigationDestination(item: $tool) { $0.screen }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension View {
    func internalToolsMenu() -> some View { modifier(InternalToolsMenu()) }
}
