// swift-tools-version: 6.2
//
// LidarkaCore — the portable core. Its targets depend only on Foundation (and, later, C/C++
// libraries), so they build and test on Linux as well as on Apple platforms:
//   swift test --package-path Packages/LidarkaCore          # on a Mac
//   scripts/swift-linux.sh test                              # on the Linux dev host (Docker)
// Apple-framework code (ARKit, RealityKit, Metal, USD) never goes here.
import PackageDescription

let package = Package(
    name: "LidarkaCore",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "ScanCore", targets: ["ScanCore"]),
        .library(name: "MeshCore", targets: ["MeshCore"]),
    ],
    targets: [
        .target(name: "ScanCore"),
        .target(name: "MeshCore"),
        .testTarget(name: "ScanCoreTests", dependencies: ["ScanCore"]),
        .testTarget(name: "MeshCoreTests", dependencies: ["MeshCore"]),
    ]
)
