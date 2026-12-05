import Foundation
import Testing
@testable import MeshCore

@Suite("Export size estimates")
struct ExportSizeEstimatorTests {
    /// A typical on-device scan, scaled down: ~40 000 triangles, normals, UVs with a seam, a
    /// 1.5 MB texture, 24 cm across.
    static let scan = Result { try Fixtures.bumpySphere(rings: 100, segments: 200, textureBytes: 1_500_000) }

    private static func actualBytes(_ mesh: TriangleMesh, _ format: ExportFormat, _ options: ExportOptions) throws -> Int {
        try MeshExporter.export(mesh, format: format, options: options, title: "Керамічна ваза").reduce(0) { $0 + $1.data.count }
    }

    static let optionSets: [ExportOptions] = [
        ExportOptions(unit: .millimeters, upAxis: .z, centerAtOrigin: true),
        ExportOptions(unit: .meters, upAxis: .y, centerAtOrigin: false),
        ExportOptions(unit: .centimeters, upAxis: .y, centerAtOrigin: true),
        ExportOptions(unit: .inches, upAxis: .z, centerAtOrigin: false),
    ]

    @Test(arguments: [ExportFormat.stl, .ply, .glb, .obj, .threeMF, .usdz])
    func fullDetailWithinTenPercent(_ format: ExportFormat) throws {
        let mesh = try Self.scan.get()
        let statistics = MeshStatistics(mesh)
        for options in Self.optionSets {
            let estimate = ExportSizeEstimator.bytes(for: statistics, format: format, options: options, title: "Керамічна ваза")
            let actual = try Self.actualBytes(mesh, format, options)
            let error = abs(Double(estimate) / Double(actual) - 1)
            #expect(error < 0.10, "\(format) \(options.unit) \(options.upAxis) centre \(options.centerAtOrigin): estimate \(estimate), actual \(actual)")
        }
    }

    @Test(arguments: [ExportFormat.stl, .ply, .glb, .obj, .threeMF, .usdz])
    func detailSliderWithinTenPercent(_ format: ExportFormat) throws {
        let mesh = try Self.scan.get()
        let statistics = MeshStatistics(mesh)
        for target in [20_000, 5_000] {
            let options = ExportOptions(unit: .millimeters, upAxis: .z, targetTriangleCount: target)
            let estimate = ExportSizeEstimator.bytes(for: statistics, format: format, options: options, title: "Керамічна ваза")
            let actual = try Self.actualBytes(mesh, format, options)
            let error = abs(Double(estimate) / Double(actual) - 1)
            #expect(error < 0.10, "\(format) at \(target) ▲: estimate \(estimate), actual \(actual)")
        }
    }

    @Test func binaryLayoutsAreExact() throws {
        let cube = try Fixtures.cube(textured: false)
        let statistics = MeshStatistics(cube)
        let options = ExportOptions()
        #expect(try ExportSizeEstimator.bytes(for: statistics, format: .stl, options: options) == Self.actualBytes(cube, .stl, options))
        #expect(try ExportSizeEstimator.bytes(for: statistics, format: .ply, options: options) == Self.actualBytes(cube, .ply, options))
    }

    @Test func pointCloudIsExact() throws {
        let cloud = try PointCloud(positions: Array(repeating: [0, 0, 0], count: 1000), colors: Array(repeating: [1, 2, 3], count: 1000))
        let options = ExportPreset.pointCloud.defaultOptions
        let actual = try MeshExporter.export(cloud, format: .ply, options: options, title: "c")[0].data.count
        #expect(ExportSizeEstimator.pointCloudBytes(count: 1000, hasNormals: false, hasColors: true, options: options) == actual)
    }

    @Test func smallerTexturesShrinkTheEstimate() throws {
        let statistics = MeshStatistics(try Self.scan.get())  // a "4096 px" texture
        let original = ExportSizeEstimator.bytes(for: statistics, format: .glb, options: ExportOptions(textureSize: .original))
        let twoK = ExportSizeEstimator.bytes(for: statistics, format: .glb, options: ExportOptions(textureSize: .twoK))
        #expect(original - twoK == 1_500_000 - 375_000)
        // STL carries no texture: the setting changes nothing.
        #expect(ExportSizeEstimator.bytes(for: statistics, format: .stl, options: ExportOptions(textureSize: .oneK))
            == ExportSizeEstimator.bytes(for: statistics, format: .stl, options: ExportOptions()))
    }

    @Test func slidingDownScalesVertices() {
        let statistics = MeshStatistics(triangleCount: 1000, vertexCount: 520, hasNormals: true, hasUVs: true)
        #expect(statistics.simplified(toTriangles: 250).vertexCount == 130)
        #expect(statistics.simplified(toTriangles: 5000) == statistics)
    }
}
