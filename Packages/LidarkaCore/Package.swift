// swift-tools-version: 6.2
//
// LidarkaCore — the portable core. Its targets depend only on Foundation and vendored, permissively
// licensed C/C++ code, so they build and test on Linux as well as on Apple platforms:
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
        // Quick LiDAR's portable half: TSDF fusion (the CPU reference the Metal kernels are tested
        // against), voxel-block hashing, marching cubes, mesh cleanup, keyframes, the texture atlas
        // and the raw capture format. docs/dev/quick-lidar.md.
        .library(name: "FusionCore", targets: ["FusionCore"]),
        // Design tokens as data (sRGB colours per theme, spacing, radii, WCAG contrast). The SwiftUI
        // mapping lives in Packages/LidarkaUI; docs/dev/design-system.md lists every value's source.
        .library(name: "DesignTokens", targets: ["DesignTokens"]),
    ],
    targets: [
        .target(name: "ScanCore"),
        // meshoptimizer 1.3 (MIT, github.com/zeux/meshoptimizer), vendored verbatim in
        // Sources/CMeshOptimizer/src. Swift imports its C interface (no Swift–C++ interop, so
        // importers of MeshCore need no interop settings). Only the files MeshSimplifier calls are
        // compiled; add one here when Swift starts using its functions. Provenance: VENDORED.md.
        .target(
            name: "CMeshOptimizer",
            exclude: ["LICENSE.md", "VENDORED.md"],
            sources: [
                "src/allocator.cpp",
                "src/indexgenerator.cpp",
                "src/simplifier.cpp",
                "src/vcacheoptimizer.cpp",
                "src/vfetchoptimizer.cpp",
            ],
            publicHeadersPath: "src"
        ),
        .target(name: "MeshCore", dependencies: ["CMeshOptimizer"]),
        .target(name: "FusionCore", dependencies: ["MeshCore"]),
        .target(name: "DesignTokens"),
        // A developer tool, not part of the app: fuses a Quick LiDAR capture from a report with the CPU
        // reference and prints the mesh's numbers (scripts/diag/replay.sh, docs/dev/diagnostics.md).
        .executableTarget(name: "lidarka-replay", dependencies: ["FusionCore", "MeshCore"]),
        // Spike S-AI-1, developer tools only: fuses a capture from raw LiDAR, from keyframe depth refined
        // by tools/ml/refine.py, or both, and measures the meshes (docs/spikes/s-ai-1-depth-refinement.md).
        .target(name: "LidarkaMLEval", dependencies: ["FusionCore", "MeshCore"]),
        .executableTarget(name: "lidarka-ml-eval", dependencies: ["LidarkaMLEval", "FusionCore", "MeshCore"]),
        // Spike S-AI-2, a developer tool: «Вирізати предмет» (ObjectCleanup) on a capture and a mesh, with
        // masks from files or a stand-in, timed (docs/spikes/s-ai-2-object-cleanup.md).
        .executableTarget(name: "lidarka-cleanup", dependencies: ["FusionCore", "MeshCore"]),
        .testTarget(name: "ScanCoreTests", dependencies: ["ScanCore"]),
        // Golden/: the cube in every portable format (see GoldenFileTests).
        .testTarget(name: "MeshCoreTests", dependencies: ["MeshCore"], resources: [.copy("Golden")]),
        .testTarget(name: "DesignTokensTests", dependencies: ["DesignTokens"]),
        .testTarget(name: "FusionCoreTests", dependencies: ["FusionCore", "MeshCore"]),
        .testTarget(name: "LidarkaMLEvalTests", dependencies: ["LidarkaMLEval", "FusionCore", "MeshCore"]),
    ]
)
