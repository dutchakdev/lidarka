import CoreGraphics
import Foundation
import MeshCore
import PDFKit
import ScanCore
import Testing
import UIKit
@testable import Lidarka

/// «План» (docs/dev/viewer-export.md): from a scan in a library to the files, on the Simulator.
@MainActor
@Suite("Plan: the screen's model and its files", .timeLimit(.minutes(1)))
struct PlanTests {
    /// A library with one scan whose model is `mesh`.
    @MainActor
    struct Harness {
        let root: URL
        let viewer: ViewerModel

        init(_ mesh: TriangleMesh, scale: ModelScale? = nil) async throws {
            root = FileManager.default.temporaryDirectory.appending(path: "plan-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
            let file = FileManager.default.temporaryDirectory.appending(path: "plan-model-\(UUID().uuidString).usdz")
            try USDZWriter.archive(mesh, name: "Room", baseName: "room").write(to: file)
            let size = try #require(mesh.bounds?.size)
            let manifest = ScanManifest(
                name: "Вітальня", createdAt: Date(), mode: .quickLidar, device: CaptureHarness.device, status: .ready,
                models: [ModelEntry(
                    path: "models/on-device.usdz", quality: .onDevice, pipelineVersion: "1", createdAt: Date(),
                    dimensionsMillimetres: ModelImporter.dimensions(size), scale: scale)])
            let library = ScanLibrary(root: root)
            _ = try library.addScan(manifest, files: [BundleFile(source: file, path: "models/on-device.usdz")])
            viewer = ViewerModel(id: manifest.id, library: library)
            await viewer.load()
            #expect(viewer.phase == .ready)
        }

        func clean() {
            viewer.close()
            try? FileManager.default.removeItem(at: root)
        }
    }

    /// Walls 10 cm thick round 4 × 3 m, 2.5 m high, no ceiling: the inner face is a closed line.
    static func room() throws -> TriangleMesh {
        var positions: [SIMD3<Float>] = [], indices: [UInt32] = []
        /// An upright tube with a rectangular section.
        func walls(_ low: SIMD2<Float>, _ high: SIMD2<Float>, inwards: Bool) {
            let corners = [low, SIMD2(high.x, low.y), high, SIMD2(low.x, high.y)]
            let base = UInt32(positions.count)
            for corner in corners {
                positions.append(SIMD3(corner.x, 0, corner.y))
                positions.append(SIMD3(corner.x, 2.5, corner.y))
            }
            for side in 0..<4 {
                let a = base + UInt32(side * 2), b = base + UInt32((side + 1) % 4 * 2)
                let quad = [a, a + 1, b + 1, a, b + 1, b]
                indices += inwards ? quad.reversed() : quad
            }
        }
        walls([-0.1, -0.1], [4.1, 3.1], inwards: false)
        walls([0, 0], [4, 3], inwards: true)
        return try TriangleMesh(positions: positions, indices: indices)
    }

    @Test func aRoomOpensCutAtTheStoreyWithItsArea() async throws {
        let harness = try await Harness(Self.room())
        defer { harness.clean() }
        let model = PlanModel(viewer: harness.viewer)
        await model.load()
        await model.waitUntilDrawn()
        #expect(model.phase == .ready)
        #expect(model.side == .top && model.cut == PlanMaker.storeyCut)
        let plan = try #require(model.plan)
        let drawing = model.drawing(plan, units: .millimetres)
        #expect(drawing.dimensions?.width.hasPrefix("4") == true && drawing.dimensions?.width != drawing.dimensions?.height)
        #expect(abs((plan.room?.area ?? 0) - 12) < 0.05)
        #expect(drawing.area?.contains("12") == true)

        // Another side has a cut of its own; coming back finds this one.
        model.side = .front
        await model.waitUntilDrawn()
        #expect(model.cut == nil && model.plan?.side == .front)
        #expect(model.drawing(try #require(model.plan), units: .millimetres).area == nil)
        model.setCut(true)
        #expect(abs((model.cut ?? 0) - model.depth / 2) < 1e-4)
        model.side = .top
        #expect(model.cut == PlanMaker.storeyCut)
    }

    /// «Експортувати» right after a change: the file waits for the drawing its title speaks of.
    @Test func theFileShowsTheLatestCut() async throws {
        let harness = try await Harness(Self.room())
        defer { harness.clean() }
        let model = PlanModel(viewer: harness.viewer)
        await model.load()
        await model.waitUntilDrawn()
        model.side = .front
        model.format = .pdf
        let url = try await model.export(units: .centimetres)
        #expect(url.lastPathComponent.hasSuffix("-plan-front.pdf") && model.plan?.side == .front && !model.isDrawing)
        model.cleanUp()
    }

    @Test func everyFormatWritesItsFile() async throws {
        let harness = try await Harness(Self.room())
        defer { harness.clean() }
        let model = PlanModel(viewer: harness.viewer)
        await model.load()
        await model.waitUntilDrawn()

        model.format = .pdf
        let pdf = try await model.export(units: .centimetres)
        let page = try #require(PDFDocument(url: pdf)?.page(at: 0))
        let box = page.bounds(for: .mediaBox)
        #expect(abs(min(box.width, box.height) - 595.3) < 1 && abs(max(box.width, box.height) - 841.9) < 1)
        let text = try #require(page.string)
        #expect(text.contains("Вітальня") && text.contains("1:25") && text.contains("Lidarka"), "\(text)")

        model.format = .png
        let png = try #require(UIImage(contentsOfFile: try await model.export(units: .centimetres).path(percentEncoded: false)))
        #expect((png.cgImage?.width ?? 0) >= 3_000)

        model.format = .dxf
        let dxf = String(decoding: try Data(contentsOf: try await model.export(units: .centimetres)), as: UTF8.self)
        #expect(dxf.contains("SECTION") && !dxf.contains("SIZE NOT SET"))
        #expect(pdf.lastPathComponent == "\(ExportFileName.make(from: "Вітальня"))-plan-top.pdf")
        model.cleanUp()
        #expect(!FileManager.default.fileExists(atPath: pdf.path(percentEncoded: false)))
    }

    /// A model from photos: no number anywhere until its size is set.
    @Test func withoutARealSizeThePlanStatesNone() async throws {
        let harness = try await Harness(Self.room(), scale: .unknown)
        defer { harness.clean() }
        #expect(!harness.viewer.facts.hasRealSize && harness.viewer.facts.dimensionsMillimetres == nil)
        let model = PlanModel(viewer: harness.viewer)
        await model.load()
        await model.waitUntilDrawn()
        // Nothing says that 2.5 units are a storey.
        #expect(model.cut == nil)
        model.setCut(true)
        await model.waitUntilDrawn()
        #expect(model.cutText(try #require(model.cut), units: .millimetres).contains("%"))
        let drawing = model.drawing(try #require(model.plan), units: .millimetres)
        #expect(drawing.dimensions == nil && drawing.area == nil)
        model.format = .pdf
        let text = try #require(PDFDocument(url: try await model.export(units: .millimetres))?.page(at: 0)?.string)
        #expect(!text.contains("1:"))
        model.format = .dxf
        let dxf = String(decoding: try Data(contentsOf: try await model.export(units: .millimetres)), as: UTF8.self)
        #expect(dxf.contains("SIZE NOT SET"))
        model.cleanUp()
    }

    @Test func lengthsAndAreasReadAsOnADrawing() {
        #expect(PlanFormat.length(meters: 4.2, units: .millimetres).contains("4") && !PlanFormat.length(meters: 4.2, units: .millimetres).contains("4200"))
        #expect(PlanFormat.length(meters: 0.144, units: .millimetres).hasPrefix("144"))
        #expect(PlanFormat.length(meters: 0.144, units: .metres).contains("14"))
        #expect(PlanFormat.length(meters: 2.54, units: .inches).hasPrefix("100"))
        #expect(PlanFormat.area(squareMeters: 0.4, units: .metres) == nil)
        #expect(PlanFormat.area(squareMeters: 13.02, units: .metres)?.hasPrefix("13") == true)
        #expect(PlanFormat.area(squareMeters: 10, units: .inches)?.hasPrefix("107") == true)
    }

    /// A drawing says «4.72 m», not «4.72 meters».
    @Test func unitsAreSymbols() {
        let units: [UnitsSetting] = [.millimetres, .centimetres, .metres, .inches]
        #expect(units.map { $0.symbol(in: Locale(identifier: "en_US")) } == ["mm", "cm", "m", "in"])
        #expect(units.prefix(3).map { $0.symbol(in: Locale(identifier: "uk_UA")) } == ["мм", "см", "м"])
    }

    // MARK: The editor's new tools

    @Test func twoPointsAndATapeGiveTheRealSize() async throws {
        let harness = try await Harness(Self.room(), scale: .unknown)
        defer { harness.clean() }
        let item = try #require(harness.viewer.item)
        let edit = EditModel(item: item, library: harness.viewer.library, tool: .scale)
        await edit.load(from: harness.viewer)
        #expect(edit.phase == .ready && edit.pointLimit == 2 && !edit.hasRealSize)
        #expect(edit.measure(1, of: 2, units: .millimetres).contains("50"))

        edit.mark([0, 1, 0])
        #expect(edit.pointDistance == nil)
        edit.mark([4, 1, 0])
        #expect(abs((edit.pointDistance ?? 0) - 4_000) < 0.5)
        // A third tap moves the nearer point.
        edit.mark([3.9, 1, 0])
        #expect(edit.points.count == 2 && abs((edit.pointDistance ?? 0) - 3_900) < 0.5)

        await edit.scalePoints(toMillimetres: 7_800)
        #expect(edit.hasRealSize && edit.points.isEmpty)
        #expect(abs(edit.bounds.size.x - 8.4) < 0.01)
        await edit.undo()
        #expect(!edit.hasRealSize && abs(edit.bounds.size.x - 4.2) < 0.01)
        await edit.redo()
        #expect(try await edit.save())

        await harness.viewer.load()
        #expect(harness.viewer.model?.scale == .reference && harness.viewer.facts.hasRealSize)
        #expect(abs((harness.viewer.facts.dimensionsMillimetres?.x ?? 0) - 8_400) < 10)
    }

    @Test func threePointsOrAQuarterTurnStandTheModelUp() async throws {
        let tilted = try Self.room().rotated(by: Rotation(axis: [1, 0, 0], angle: 0.5), about: .zero)
        let harness = try await Harness(tilted, scale: .unknown)
        defer { harness.clean() }
        let item = try #require(harness.viewer.item)
        let edit = EditModel(item: item, library: harness.viewer.library, tool: .align)
        await edit.load(from: harness.viewer)
        let tilt = Rotation(axis: [1, 0, 0], angle: 0.5)
        for corner in [SIMD3<Float>(0, 0, 0), [4, 0, 0], [4, 0, 3]] { edit.mark(tilt.act(corner)) }
        #expect(edit.points.count == 3)
        await edit.levelToPoints()
        #expect(abs(edit.bounds.size.y - 2.5) < 0.01, "\(edit.bounds.size)")
        // Turning says nothing about the size.
        #expect(!edit.hasRealSize)
        await edit.quarterTurn(about: .x)
        #expect(abs(edit.bounds.size.z - 2.5) < 0.01)

        for x: Float in [0, 1, 2] { edit.mark([x, 0, 0]) }
        await edit.levelToPoints()
        #expect(edit.refusal == .pointsOnALine && edit.points.isEmpty)
    }
}
