// swift-tools-version: 6.2
//
// LidarkaUI — the design system in SwiftUI: token mapping (colours, type, metrics), components and
// the component gallery (docs/dev/design-system.md). iOS only: it bridges to UIKit for
// light/dark-dynamic colours. Built and tested with the app on the build Mac:
//   bash scripts/remote-xcode/remote-xcode.sh run test
// The token values themselves live in Packages/LidarkaCore (DesignTokens) and are tested on Linux.
import PackageDescription

let package = Package(
    name: "LidarkaUI",
    defaultLocalization: "en",
    platforms: [.iOS("26.0")],
    products: [
        .library(name: "LidarkaUI", targets: ["LidarkaUI"]),
    ],
    dependencies: [
        .package(path: "../LidarkaCore"),
    ],
    targets: [
        .target(
            name: "LidarkaUI",
            dependencies: [.product(name: "DesignTokens", package: "LidarkaCore")],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "LidarkaUITests", dependencies: ["LidarkaUI"]),
    ]
)
