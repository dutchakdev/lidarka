import Foundation
import Testing
@testable import FusionCore
@testable import MeshCore

/// «Вирізати предмет» must not take the room along in its texture: the atlas of a cut-out keeps only
/// what its own triangles read, and every exported format carries that atlas and nothing else.
@Suite("AI cleanup: a cut-out's texture holds no room")
struct CutOutTextureTests {
    static let object = SIMD3<UInt8>(200, 40, 30)
    static let room = SIMD3<UInt8>(30, 40, 200)
    static let roomOnTheObjectsSide = SIMD3<UInt8>(20, 190, 40)
    static let size = 64

    /// A scan's atlas: the object's chart in the top left quarter, the room on the right and in the
    /// bottom left quarter (the same side as the object, out of its triangles' reach).
    static func atlas() -> RGBAImage {
        var image = RGBAImage(width: size, height: size, fill: room)
        for y in 0..<size {
            for x in 0..<(size / 2) {
                image.setTexel(x, y, y < size / 2 ? object : roomOnTheObjectsSide)
            }
        }
        return image
    }

    /// The object: two triangles inside the top left quarter (UVs: v up, so the top is v > 0.5).
    static func cutOut(texture: MeshTexture? = nil) throws -> TriangleMesh {
        try TriangleMesh(
            positions: [SIMD3(0, 0, 0), SIMD3(0.1, 0, 0), SIMD3(0.1, 0.1, 0), SIMD3(0, 0.1, 0)],
            indices: [0, 1, 2, 0, 2, 3],
            uvs: [SIMD2(0.1, 0.6), SIMD2(0.4, 0.6), SIMD2(0.4, 0.9), SIMD2(0.1, 0.9)],
            material: texture.map { MeshMaterial(name: "scan", baseColorTexture: $0) })
    }

    static func isRoom(_ colour: SIMD3<UInt8>) -> Bool {
        colour == room || colour == roomOnTheObjectsSide
    }

    static func colours(_ image: RGBAImage) -> [SIMD3<UInt8>] {
        (0..<(image.width * image.height)).map { image.texel($0 % image.width, $0 / image.width) }
    }

    @Test func onlyTheKeptTrianglesTexelsStay() throws {
        let mesh = try Self.cutOut()
        let result = CutOutTexture.apply(uvs: try #require(mesh.uvs), indices: mesh.indices, atlas: Self.atlas())
        let colours = Self.colours(result.atlas)
        #expect(!colours.contains(where: Self.isRoom))
        #expect(colours.contains(Self.object))
        #expect(Set(colours).isSubset(of: [Self.object, CutOutTexture.Options().fill]))
        #expect(result.keptTexels > 0 && result.gutterTexels > 0)

        // Cropped to the object's part, and the UVs still land on the object.
        #expect(result.cropped)
        #expect(result.atlas.width < Self.size / 2 && result.atlas.height < Self.size / 2)
        for t in 0..<mesh.triangleCount {
            let corners = (0..<3).map { result.uvs[Int(mesh.indices[3 * t + $0])] }
            let centre = (corners[0] + corners[1] + corners[2]) / 3
            #expect(result.atlas.color(atUV: centre) == Self.object)
            for corner in corners {
                #expect((0...1).contains(corner.x) && (0...1).contains(corner.y))
            }
        }
    }

    /// The edge texels a renderer's bilinear filter reads are the object's own, as in the source.
    @Test func theTrianglesEdgesKeepTheirColours() throws {
        var source = Self.atlas()
        // A one-texel stripe of «object» detail just inside the chart's edge (u = 0.1 → x = 6.4).
        for y in 0..<(Self.size / 2) { source.setTexel(6, y, SIMD3(255, 255, 0)) }
        let mesh = try Self.cutOut()
        let result = CutOutTexture.apply(uvs: try #require(mesh.uvs), indices: mesh.indices, atlas: source)
        #expect(Self.colours(result.atlas).contains(SIMD3(255, 255, 0)))
        #expect(!Self.colours(result.atlas).contains(where: Self.isRoom))
    }

    /// UVs that wrap around (repeat) are not cropped, and still keep nothing else.
    @Test func wrappingUVsAreBlankedButNotCropped() throws {
        let uvs: [SIMD2<Float>] = [SIMD2(1.1, 0.6), SIMD2(1.4, 0.6), SIMD2(1.4, 0.9)]
        let result = CutOutTexture.apply(uvs: uvs, indices: [0, 1, 2], atlas: Self.atlas())
        #expect(!result.cropped)
        #expect(result.uvs == uvs)
        #expect(!Self.colours(result.atlas).contains(where: Self.isRoom))
        #expect(Self.colours(result.atlas).contains(Self.object))
    }

    /// The whole way out: the cut-out's model written as USDZ, OBJ and GLB carries the object's
    /// pixels and no pixel of the room. The same mesh with the scan's atlas would carry the room.
    @Test(arguments: [ExportFormat.usdz, .obj, .glb])
    func exportsCarryNoRoom(_ format: ExportFormat) throws {
        let atlas = Self.atlas()
        let before = try Self.cutOut(texture: try MeshTexture(encoded: PNGEncoder.encode(atlas)))
        let leaked = try PNGTestDecoder.decode(try Self.exportedTexture(of: before, as: format))
        #expect(Self.colours(leaked).contains(where: Self.isRoom), "the test would not see a leak")

        let result = CutOutTexture.apply(uvs: try #require(before.uvs), indices: before.indices, atlas: atlas)
        let after = try TriangleMesh(
            positions: before.positions, indices: before.indices, uvs: result.uvs,
            material: MeshMaterial(name: "scan", baseColorTexture: try MeshTexture(encoded: PNGEncoder.encode(result.atlas))))
        let exported = try PNGTestDecoder.decode(try Self.exportedTexture(of: after, as: format))
        #expect(exported.width == result.atlas.width && exported.height == result.atlas.height)
        #expect(!Self.colours(exported).contains(where: Self.isRoom))
        #expect(Self.colours(exported).contains(Self.object))
    }

    /// The texture file inside what the exporter writes.
    static func exportedTexture(of mesh: TriangleMesh, as format: ExportFormat) throws -> Data {
        let files = try MeshExporter.export(mesh, format: format, options: ExportOptions(), title: "Cup")
        switch format {
        case .obj:
            return try #require(files.first { $0.name.hasSuffix(".png") }).data
        case .glb:
            let read = try GLBReader.read(try #require(files.first).data)
            return try #require(read.material?.baseColorTexture?.data)
        case .usdz:
            let archive = try #require(files.first).data
            let entry = try #require(try ZipReader.entries(in: archive).first { $0.path.hasSuffix(".png") })
            return try ZipReader.contents(of: entry, in: archive)
        default:
            throw PNGTestDecoder.Failure.unsupported
        }
    }
}

@Suite("AI cleanup: what a run did, in facts")
struct AICleanupSummaryTests {
    @Test func aCutOutSaysHowMuchWentAroundIt() {
        var report = ObjectCleanup.Report()
        report.outcome = .kept
        report.keptTriangles = 900
        report.keptArea = 0.25
        report.removedArea = 0.75
        let summary = AICleanupSummary(object: report)
        #expect(summary.route == .object && summary.outcome == .cutOut && summary.savesModel)
        #expect(summary.removedShare == 0.75)
        report.outcome = .votedOut
        report.keptTriangles = 0
        #expect(AICleanupSummary(object: report).outcome == .nothingFound)
        #expect(!AICleanupSummary(object: report).savesModel)
    }

    @Test func aCleanedSpaceListsWhatChanged() {
        var report = SpaceCleanup.Report()
        report.outcome = .cleaned
        report.personTriangles = 120
        report.snappedVertices = 4_000
        report.holesFilled = 3
        let summary = AICleanupSummary(space: report)
        #expect(summary.route == .space && summary.outcome == .cleaned && summary.savesModel)
        #expect(summary.peopleRemoved && summary.surfacesStraightened)
        #expect(!summary.movingThingsRemoved && !summary.looseBitsRemoved)
        #expect(summary.holesFilled == 3)

        report.outcome = .unchanged
        #expect(AICleanupSummary(space: report).outcome == .nothingToClean)
        #expect(!AICleanupSummary(space: report).peopleRemoved, "nothing claimed for a run that saved nothing")
        report.outcome = .noStructure
        #expect(AICleanupSummary(space: report).outcome == .nothingFound)
        #expect(!AICleanupSummary(space: report).savesModel)
    }
}

/// Reads what `PNGEncoder` writes (stored deflate in zlib, filter 0 on every row, RGB or RGBA): enough
/// to look at the pixels a writer put in a file.
enum PNGTestDecoder {
    enum Failure: Error {
        case notPNG, unsupported
    }

    static func decode(_ data: Data) throws -> RGBAImage {
        let bytes = [UInt8](data)
        guard bytes.count > 8, bytes[0..<8].elementsEqual(PNGEncoder.signature) else { throw Failure.notPNG }
        var offset = 8
        var width = 0, height = 0, colourType = 0
        var idat = [UInt8]()
        func be32(_ at: Int) -> Int { Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3]) }
        while offset + 8 <= bytes.count {
            let length = be32(offset)
            let type = String(decoding: bytes[(offset + 4)..<(offset + 8)], as: UTF8.self)
            let body = Array(bytes[(offset + 8)..<(offset + 8 + length)])
            switch type {
            case "IHDR":
                width = Int(body[0]) << 24 | Int(body[1]) << 16 | Int(body[2]) << 8 | Int(body[3])
                height = Int(body[4]) << 24 | Int(body[5]) << 16 | Int(body[6]) << 8 | Int(body[7])
                colourType = Int(body[9])
            case "IDAT":
                idat += body
            default:
                break
            }
            offset += 12 + length
        }
        guard colourType == 2 || colourType == 6, idat.count > 6 else { throw Failure.unsupported }
        let raw = [UInt8](try Inflate.decompress(Data(idat[2..<(idat.count - 4)])))
        let channels = colourType == 2 ? 3 : 4
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let row = y * (width * channels + 1)
            guard raw[row] == 0 else { throw Failure.unsupported }
            for x in 0..<width {
                for c in 0..<channels {
                    pixels[(y * width + x) * 4 + c] = raw[row + 1 + x * channels + c]
                }
            }
        }
        return RGBAImage(width: width, height: height, pixels: pixels)!
    }
}
