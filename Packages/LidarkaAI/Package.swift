// swift-tools-version: 6.2
//
// LidarkaAI — on-device AI glue for the model tools (docs/02-product-plan.md, «AI-інструменти»):
// Apple's built-in models (Vision), no downloads, nothing leaves the device. Apple platforms only;
// the algorithms it feeds live in Packages/LidarkaCore and are tested on Linux.
//   swift test --package-path Packages/LidarkaAI      # on a Mac (scripts/ci/test.sh does it)
// Spike S-AI-2 «Вирізати предмет»: docs/spikes/s-ai-2-object-cleanup.md.
import PackageDescription

let package = Package(
    name: "LidarkaAI",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "LidarkaAI", targets: ["LidarkaAI"]),
    ],
    dependencies: [
        .package(path: "../LidarkaCore"),
    ],
    targets: [
        .target(
            name: "LidarkaAI",
            dependencies: [
                .product(name: "FusionCore", package: "LidarkaCore"),
                .product(name: "MeshCore", package: "LidarkaCore"),
            ]
        ),
        .testTarget(
            name: "LidarkaAITests",
            dependencies: [
                "LidarkaAI",
                .product(name: "FusionCore", package: "LidarkaCore"),
                .product(name: "MeshCore", package: "LidarkaCore"),
            ]
        ),
    ]
)
