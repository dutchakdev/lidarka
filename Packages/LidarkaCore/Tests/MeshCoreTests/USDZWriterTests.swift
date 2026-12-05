import Foundation
import Testing
@testable import MeshCore

/// The package layout and the layer's text are checked here. The USD itself was validated with
/// Pixar's tools (the ARKit `ComplianceChecker` behind `usdchecker --arkit` and every UsdValidation
/// validator: 0 errors, 0 warnings for the cube, the textured spheres and the demo vase); see
/// docs/dev/export-formats.md «Перевірка».
@Suite("USDZ writer")
struct USDZWriterTests {
    @Test func texturedCubePackage() throws {
        let data = try USDZWriter.archive(try Fixtures.cube(), name: "Cube", baseName: "Cube")
        let zip = try ParsedZip(data)  // stored entries, CRCs checked
        #expect(zip.entries.map(\.name) == ["cube.usda", "cube-texture.png"])
        #expect(zip["cube-texture.png"] == Fixtures.png)
        for (name, offset) in try Self.dataOffsets(data) {
            #expect(offset % 64 == 0, "\(name) starts at \(offset)")
        }
    }

    @Test func texturedCubeLayer() throws {
        let cube = try Fixtures.cube()
        let usda = try Self.layer(cube, title: "Cube")
        #expect(usda.hasPrefix("#usda 1.0\n(\n    defaultPrim = \"cube\"\n    doc = \"Cube\"\n    metersPerUnit = 1\n    upAxis = \"Y\"\n)\n"))
        for expected in [
            "def Xform \"cube\" (\n    kind = \"component\"\n)",
            "def Mesh \"Mesh\" (\n        prepend apiSchemas = [\"MaterialBindingAPI\"]\n    )",
            "uniform bool doubleSided = 0",
            "float3[] extent = [(-0.05,0,-0.05),(0.05,0.1,0.05)]",
            "rel material:binding = </cube/Materials/ceramic>",
            "uniform token subdivisionScheme = \"none\"",
            "def Scope \"Materials\"",
            "def Material \"ceramic\"",
            "token outputs:surface.connect = </cube/Materials/ceramic/PreviewSurface.outputs:surface>",
            "uniform token info:id = \"UsdPreviewSurface\"",
            "color3f inputs:diffuseColor.connect = </cube/Materials/ceramic/Texture.outputs:rgb>",
            "uniform token info:id = \"UsdUVTexture\"",
            "asset inputs:file = @layer-texture.png@",  // named after the base name
            "float2 inputs:st.connect = </cube/Materials/ceramic/STReader.outputs:result>",
            "token inputs:sourceColorSpace = \"sRGB\"",
            "uniform token info:id = \"UsdPrimvarReader_float2\"",
            "string inputs:varname = \"st\"",
        ] {
            #expect(usda.contains(expected), "missing: \(expected)")
        }
        // The arrays read back as the mesh.
        #expect(try Self.numbers(usda, "int[] faceVertexCounts") == Array(repeating: 3, count: 12))
        #expect(try Self.numbers(usda, "int[] faceVertexIndices").map { UInt32($0) } == cube.indices)
        let points = try Self.vectors(usda, "point3f[] points", 3)
        #expect(points.count == 24)
        for (read, written) in zip(points, cube.positions) {
            #expect(abs(read[0] - Double(written.x)) < 1e-6 && abs(read[1] - Double(written.y)) < 1e-6 && abs(read[2] - Double(written.z)) < 1e-6)
        }
        #expect(try Self.vectors(usda, "normal3f[] normals", 3).map { $0.map(Float.init) } == cube.normals!.map { [$0.x, $0.y, $0.z] })
        #expect(try Self.vectors(usda, "texCoord2f[] primvars:st", 2).map { $0.map(Float.init) } == cube.uvs!.map { [$0.x, $0.y] })
        #expect(usda.components(separatedBy: "interpolation = \"vertex\"").count == 3)  // normals and st
        // Balanced braces: the text nests as USD expects.
        #expect(usda.filter { $0 == "{" }.count == usda.filter { $0 == "}" }.count)
    }

    @Test func untexturedMeshIsGrey() throws {
        let cube = try Fixtures.cube(textured: false)
        let data = try USDZWriter.archive(cube, name: "Cube", baseName: "cube")
        let zip = try ParsedZip(data)
        #expect(zip.entries.map(\.name) == ["cube.usda"])
        let usda = try #require(zip["cube.usda"]).text
        #expect(usda.contains("color3f inputs:diffuseColor = (0.75, 0.75, 0.75)"))
        #expect(usda.contains("def Material \"material\""))  // no material: the name is made up
        for absent in ["UsdUVTexture", "primvars:st", "normals", "asset inputs:file"] {
            #expect(!usda.contains(absent), "unexpected: \(absent)")
        }
    }

    @Test func textureNeedsUVs() throws {
        // A material with a texture but no UVs: nothing to map it with, so no image in the package.
        let textured = try Fixtures.cube()
        let mesh = TriangleMesh(unchecked: textured.positions, indices: textured.indices, normals: textured.normals, uvs: nil, material: textured.material)
        let zip = try ParsedZip(try USDZWriter.archive(mesh, name: "x", baseName: "x"))
        #expect(zip.entries.map(\.name) == ["x.usda"])
        #expect(!(try #require(zip["x.usda"]).text.contains("UsdUVTexture")))
    }

    @Test func namesAreSanitised() throws {
        let cube = try Fixtures.cube(textured: false)
        let usda = try Self.layer(cube, title: "3D «Ваза» \"нова\"\nрядок\\\u{7}")
        #expect(usda.contains("defaultPrim = \"_3d_vaza_nova_riadok\""))
        #expect(usda.contains("doc = \"3D «Ваза» \\\"нова\\\"\\nрядок\\\\\""))
        #expect(USDZWriter.identifier("") == "scan" && USDZWriter.identifier("Ceramic-Glaze 2") == "ceramic_glaze_2")
    }

    @Test func deterministicAndThroughTheExporter() throws {
        let sphere = try Fixtures.bumpySphere(rings: 10, segments: 20)
        let first = try USDZWriter.archive(sphere, name: "Керамічна ваза", baseName: "Керамічна ваза")
        #expect(try USDZWriter.archive(sphere, name: "Керамічна ваза", baseName: "Керамічна ваза") == first)
        let files = try MeshExporter.export(sphere, format: .usdz, options: ExportPreset.arWeb.defaultOptions, title: "Керамічна ваза")
        #expect(files.map(\.name) == ["keramichna-vaza.usdz"])
        #expect(try ParsedZip(files[0].data).entries.map(\.name) == ["keramichna-vaza.usda"])
        #expect(throws: ExportError.emptyMesh) {
            try USDZWriter.archive(try TriangleMesh(positions: [], indices: []), name: "x", baseName: "x")
        }
    }

    @Test(arguments: [1, 4, 63, 64, 65, 200])
    func alignmentHoldsForAnyNameLength(_ length: Int) throws {
        let files = [
            ExportFile(name: String(repeating: "a", count: length) + ".usda", data: Data("#usda 1.0\n".utf8)),
            ExportFile(name: String(repeating: "b", count: length % 7 + 1) + ".png", data: Data(repeating: 7, count: length * 3)),
            ExportFile(name: "c.jpg", data: Data()),
        ]
        let data = try ZipArchive.stored(files, alignment: USDZWriter.alignment)
        #expect(try ParsedZip(data).entries.map(\.data) == files.map(\.data))
        for (name, offset) in try Self.dataOffsets(data) {
            #expect(offset % 64 == 0, "\(name) starts at \(offset)")
        }
        // Without alignment: no padding at all (the 3MF golden file pins the bytes).
        let plain = try ZipArchive.stored(files)
        #expect(try Self.dataOffsets(plain).map(\.offset) == [30 + files[0].name.utf8.count,
                                                              60 + files[0].name.utf8.count + files[0].data.count + files[1].name.utf8.count,
                                                              90 + files[0].name.utf8.count + files[0].data.count + files[1].name.utf8.count + files[1].data.count + 5])
    }

    // MARK: Helpers

    static func layer(_ mesh: TriangleMesh, title: String) throws -> String {
        let zip = try ParsedZip(try USDZWriter.archive(mesh, name: title, baseName: "layer"))
        return try #require(zip["layer.usda"]).text
    }

    /// Where each entry's data starts, from the local headers; checks the padding is a well-formed
    /// extra field (ID 0x1986, as OpenUSD writes).
    static func dataOffsets(_ data: Data) throws -> [(name: String, offset: Int)] {
        var result: [(String, Int)] = []
        var offset = 0
        while data.count >= offset + 4, data.uint32(at: offset) == 0x0403_4B50 {
            let size = Int(data.uint32(at: offset + 18))
            let nameLength = Int(data.uint16(at: offset + 26)), extraLength = Int(data.uint16(at: offset + 28))
            if extraLength > 0 {
                #expect(data.uint16(at: offset + 30 + nameLength) == 0x1986)
                #expect(Int(data.uint16(at: offset + 32 + nameLength)) == extraLength - 4)
            }
            let start = offset + 30 + nameLength + extraLength
            result.append((data.bytes(offset + 30, nameLength).text, start))
            offset = start + size
        }
        return result
    }

    /// The bracketed array after `attribute = `, as numbers.
    static func numbers(_ usda: String, _ attribute: String) throws -> [Double] {
        try array(usda, attribute).split(whereSeparator: { "(),".contains($0) }).map { try #require(Double($0)) }
    }

    /// The bracketed array of tuples after `attribute = `.
    static func vectors(_ usda: String, _ attribute: String, _ size: Int) throws -> [[Double]] {
        let flat = try numbers(usda, attribute)
        #expect(flat.count % size == 0)
        return stride(from: 0, to: flat.count, by: size).map { Array(flat[$0..<$0 + size]) }
    }

    private static func array(_ usda: String, _ attribute: String) throws -> Substring {
        let start = try #require(usda.range(of: attribute + " = ["))
        let end = try #require(usda[start.upperBound...].firstIndex(of: "]"))
        return usda[start.upperBound..<end]
    }
}
