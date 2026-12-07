import Foundation
import MeshCore
import Testing
@testable import Lidarka

/// S20 «3D-друк» on the Simulator: the pipeline writes the closed copy to STL and 3MF, at full
/// detail and after the detail slider, and the sheet's line reads the result
/// (docs/dev/export-formats.md «Друк»; the geometry itself: MeshCore's PrintRepairTests).
@Suite("Export «3D-друк»: closed files for slicers", .timeLimit(.minutes(1)))
struct PrintExportTests {
    /// The demo vase cut 2 cm above its foot («Підлога»): an open ring through both walls.
    static let cutVase = DemoModel.vase().clipped(keeping: Plane(normal: [0, 1, 0], point: [0, 0.02, 0]))

    static func request(closes: Bool = true, targetTriangles: Int? = nil) -> ExportRequest {
        var options = ExportPreset.print3D.defaultOptions
        options.targetTriangleCount = targetTriangles
        return ExportRequest(
            formats: ExportPreset.print3D.formats, options: options, title: "Ваза", fileBaseName: "Ваза",
            closesForPrinting: closes)
    }

    /// The STL read back, and the 3MF's triangle count.
    static func written(_ request: ExportRequest, printModel: PrintRepair.Result? = nil) throws -> (stl: TriangleMesh, threeMFTriangles: Int) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "print-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try ExportPipeline.export(
            .mesh(cutVase), request: request, to: folder, zipMultiFile: true, printModel: printModel)
        #expect(urls.map(\.pathExtension) == ["3mf", "stl"])
        let stl = try STLReader.read(Data(contentsOf: try #require(urls.last)))
        let archive = try Data(contentsOf: try #require(urls.first))
        let entry = try #require(try ZipReader.entries(in: archive).first { $0.path == "3D/3dmodel.model" })
        let model = String(decoding: try ZipReader.contents(of: entry, in: archive), as: UTF8.self)
        return (stl, model.components(separatedBy: "<triangle ").count - 1)
    }

    static func expectClosed(_ mesh: TriangleMesh, sourceLocation: SourceLocation = #_sourceLocation) {
        let report = MeshTopology.check(mesh)
        #expect(report.boundaryEdges == 0, sourceLocation: sourceLocation)
        #expect(report.nonManifoldEdges == 0, sourceLocation: sourceLocation)
        #expect(report.signedVolume > 0, sourceLocation: sourceLocation)
        #expect(report.isPrintable, sourceLocation: sourceLocation)
    }

    @Test func thePrintFilesAreClosed() throws {
        #expect(MeshTopology.check(Self.cutVase).boundaryLoops == 2)
        let (stl, triangles) = try Self.written(Self.request())
        Self.expectClosed(stl)
        #expect(triangles == stl.triangleCount)
        #expect(stl.triangleCount > Self.cutVase.triangleCount)
    }

    @Test func withoutClosingTheCutStaysOpen() throws {
        let (stl, _) = try Self.written(Self.request(closes: false))
        #expect(MeshTopology.check(stl).boundaryLoops == 2)
    }

    @Test func theDetailSliderKeepsThePrintClosed() throws {
        let target = Self.cutVase.triangleCount / 4
        let (stl, triangles) = try Self.written(Self.request(targetTriangles: target))
        Self.expectClosed(stl)
        #expect(triangles == stl.triangleCount)
        #expect(stl.triangleCount < Self.cutVase.triangleCount / 2)
    }

    @Test func theSheetsCopyIsWhatIsWritten() throws {
        let closed = ExportPipeline.printable(Self.cutVase, targetTriangles: nil)
        let (stl, _) = try Self.written(Self.request(), printModel: closed)
        #expect(stl.triangleCount == closed.mesh.triangleCount)
        #expect(ExportModel.PrintCheck(closed) == .ready(closed: 2))
    }

    @Test func aWindowInTheWallStaysAndIsReported() throws {
        // Both walls open between 8 and 16 cm on one side: curved, too big to fill.
        var indices: [UInt32] = []
        let vase = DemoModel.vase()
        for t in 0..<vase.triangleCount {
            let (a, b, c) = vase.triangle(t)
            let centre = (a + b + c) / 3
            if centre.x > 0.04, centre.y > 0.08, centre.y < 0.16 { continue }
            indices += vase.indices[t * 3..<t * 3 + 3]
        }
        let open = try TriangleMesh(positions: vase.positions, indices: indices).compacted()
        let result = PrintRepair.close(open)
        #expect(ExportModel.PrintCheck(result) == .holes(2, atBottom: false))
        let cut = PrintRepair.close(Self.cutVase.clipped(keeping: Plane(normal: [0, -1, 0], point: [0, 0.2, 0])))
        #expect(ExportModel.PrintCheck(cut) == .ready(closed: 4))
    }
}
