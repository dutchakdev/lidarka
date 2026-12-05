import Foundation
import Testing
@testable import MeshCore

/// The textured cube in every portable format, compared byte for byte with `Golden/`. Any change to
/// a writer's output shows up here; when it is intended, regenerate and review the diff:
///
///     docker run --rm -e LK_UPDATE_GOLDEN=1 … swift test --filter GoldenFileTests
///     (or on a Mac: LK_UPDATE_GOLDEN=1 swift test --package-path Packages/LidarkaCore --filter GoldenFileTests)
///
/// With LK_EXPORT_SAMPLES=<folder>, a textured sphere is also written there in every format, for
/// external validators (Khronos glTF-Validator, Pixar's usdchecker, `unzip -t`, slicers, Blender).
@Suite("Golden files: the cube in every format")
struct GoldenFileTests {
    static let cases: [(ExportFormat, ExportPreset)] = [
        (.obj, .gameEditor), (.glb, .gameEditor), (.stl, .print3D), (.threeMF, .print3D), (.ply, .pointCloud),
        (.usdz, .arWeb),
    ]

    private static var sourceFolder: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Golden", isDirectory: true)
    }

    @Test(arguments: cases)
    func matchesGolden(_ format: ExportFormat, _ preset: ExportPreset) throws {
        let files = try MeshExporter.export(try Fixtures.cube(), format: format, options: preset.defaultOptions, title: "Cube")
        if ProcessInfo.processInfo.environment["LK_UPDATE_GOLDEN"] == "1" {
            try FileManager.default.createDirectory(at: Self.sourceFolder, withIntermediateDirectories: true)
            for file in files { try file.data.write(to: Self.sourceFolder.appendingPathComponent(file.name)) }
            return
        }
        let folder = try #require(Bundle.module.url(forResource: "Golden", withExtension: nil))
        for file in files {
            let golden = try Data(contentsOf: folder.appendingPathComponent(file.name))
            #expect(file.data == golden, "\(file.name) differs from Golden/\(file.name)")
        }
    }

    @Test func goldenOBJReadsAsExpected() throws {
        // The golden text, so a reviewer sees what the writer produces.
        let folder = try #require(Bundle.module.url(forResource: "Golden", withExtension: nil))
        let obj = try String(contentsOf: folder.appendingPathComponent("cube.obj"), encoding: .utf8)
        #expect(obj.hasPrefix("# Lidarka OBJ\nmtllib cube.mtl\no cube\nv 0.05 -0.05 -0.05\n"))
        #expect(obj.contains("\nvt 0 0\n") && obj.contains("\nvn 1 0 0\n") && obj.contains("\nusemtl ceramic\nf 1/1/1 2/2/2 3/3/3\n"))
    }

    @Test func writeSamplesForExternalValidators() throws {
        guard let path = ProcessInfo.processInfo.environment["LK_EXPORT_SAMPLES"] else { return }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var sphere = try Fixtures.bumpySphere(rings: 60, segments: 120)
        sphere.material = MeshMaterial(name: "terracotta", baseColorTexture: try Fixtures.pngTexture())
        for (format, preset) in Self.cases {
            for (title, target) in [("sphere-full", nil), ("sphere-2000", 2000) as (String, Int?)] {
                var options = preset.defaultOptions
                options.targetTriangleCount = target
                for file in try MeshExporter.export(sphere, format: format, options: options, title: title) {
                    try file.data.write(to: folder.appendingPathComponent(file.name))
                }
            }
            for file in try MeshExporter.export(try Fixtures.cube(), format: format, options: preset.defaultOptions, title: "Cube") {
                try file.data.write(to: folder.appendingPathComponent(file.name))
            }
            // The demo vase: 31 000 triangles and a real (encoder-made) PNG texture.
            for file in try MeshExporter.export(DemoModel.vase(), format: format, options: preset.defaultOptions, title: "Demo vase") {
                try file.data.write(to: folder.appendingPathComponent(file.name))
            }
        }
    }
}
