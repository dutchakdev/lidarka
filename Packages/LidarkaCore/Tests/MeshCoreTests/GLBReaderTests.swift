import Foundation
import Testing
@testable import MeshCore

@Suite("GLB reader")
struct GLBReaderTests {
    // MARK: Our writer

    @Test func texturedRoundTrip() throws {
        let cube = try Fixtures.cube()
        let mesh = try GLBReader.read(GLBWriter.binary(cube, name: "Керамічна ваза"))
        #expect(mesh.positions == cube.positions)
        #expect(mesh.indices == cube.indices)
        #expect(mesh.normals == cube.normals)
        let uvs = try #require(mesh.uvs), expected = try #require(cube.uvs)
        #expect(zip(uvs, expected).allSatisfy { abs($0.x - $1.x) < 1e-6 && abs($0.y - $1.y) < 1e-6 })
        #expect(mesh.material?.name == "ceramic")
        #expect(mesh.material?.baseColorTexture?.data == Fixtures.png)
        #expect(mesh.material?.baseColorTexture?.pixelWidth == 4)
    }

    @Test func untexturedRoundTrip() throws {
        let cube = try Fixtures.cube(textured: false)
        let mesh = try GLBReader.read(GLBWriter.binary(cube, name: "cube"))
        #expect(mesh == cube)
    }

    @Test func largerRoundTrip() throws {
        let sphere = try Fixtures.bumpySphere(rings: 60, segments: 120)
        let mesh = try GLBReader.read(GLBWriter.binary(sphere, name: "sphere"))
        #expect(mesh.positions == sphere.positions && mesh.indices == sphere.indices && mesh.normals == sphere.normals)
    }

    // MARK: Real-world layouts

    /// One triangle, interleaved POSITION + NORMAL + normalized UInt16 TEXCOORD_0 (stride 28),
    /// UInt16 indices; nodes: root (translate x+1, scale 2) → child (90° about Z) → mesh, a second
    /// root with the same mesh untransformed, and a node outside the scene (ignored).
    @Test func nodeHierarchyInterleavingAndNormalizedUVs() throws {
        var builder = GLTFBuilder()
        var vertices = Bytes(bigEndian: false)
        let corners: [(SIMD3<Float>, SIMD2<UInt16>)] = [([0, 0, 0], [0, 65535]), ([1, 0, 0], [65535, 65535]), ([0, 1, 0], [0, 0])]
        for (position, uv) in corners {
            vertices.f32(position.x); vertices.f32(position.y); vertices.f32(position.z)
            vertices.f32(0); vertices.f32(0); vertices.f32(1)
            vertices.u16(uv.x); vertices.u16(uv.y)
        }
        let interleaved = builder.view(vertices.data, stride: 28)
        var indexBytes = Bytes(bigEndian: false)
        for index: UInt16 in [0, 1, 2] { indexBytes.u16(index) }
        let indexView = builder.view(indexBytes.data)
        let position = builder.accessor(view: interleaved, componentType: 5126, count: 3, type: "VEC3")
        let normal = builder.accessor(view: interleaved, componentType: 5126, count: 3, type: "VEC3", offset: 12)
        let uv = builder.accessor(view: interleaved, componentType: 5123, count: 3, type: "VEC2", offset: 24, normalized: true)
        let indices = builder.accessor(view: indexView, componentType: 5123, count: 3, type: "SCALAR")
        let half = Float(0.5).squareRoot()
        let glb = try builder.glb([
            "scene": 0,
            "scenes": [["nodes": [0, 2]]],
            "nodes": [
                ["translation": [1, 0, 0], "scale": [2, 2, 2], "children": [1]],
                ["rotation": [0, 0, Double(half), Double(half)], "mesh": 0],
                ["mesh": 0],
                ["mesh": 0, "translation": [100, 0, 0]],
            ],
            "meshes": [["primitives": [["attributes": ["POSITION": position, "NORMAL": normal, "TEXCOORD_0": uv], "indices": indices]]]],
        ])
        let mesh = try GLBReader.read(glb)
        #expect(mesh.vertexCount == 6 && mesh.triangleCount == 2)
        let expected: [SIMD3<Float>] = [[1, 0, 0], [1, 2, 0], [-1, 0, 0], [0, 0, 0], [1, 0, 0], [0, 1, 0]]
        for (got, want) in zip(mesh.positions, expected) {
            #expect(maxDifference(got, want) < 1e-5, "\(got) ≠ \(want)")
        }
        #expect(mesh.normals?.allSatisfy { maxDifference($0, SIMD3(0, 0, 1)) < 1e-5 } == true)
        #expect(mesh.uvs == [[0, 0], [1, 0], [0, 1], [0, 0], [1, 0], [0, 1]])
        #expect(mesh.indices == [0, 1, 2, 3, 4, 5])
        #expect(mesh.material == nil)
    }

    @Test func matrixNodesAndMirroringKeepTheWindingOutward() throws {
        let cube = try Fixtures.cube()
        let mirrored = try GLTFBuilder.rewrite(GLBWriter.binary(cube, name: "cube")) { json in
            json["nodes"] = [["mesh": 0, "matrix": [-1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0.5, 0, 0, 1]]]
        }
        let mesh = try GLBReader.read(mirrored)
        #expect(mesh.positions.first.map { abs($0.x - (0.5 - cube.positions[0].x)) < 1e-6 } == true)
        #expect(Fixtures.signedVolume(mesh) > 0)
        let normals = try #require(mesh.normals)
        for triangle in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(triangle)
            let face = faceNormal(a, b, c)
            #expect((face * normals[Int(mesh.indices[triangle * 3])]).sum() > 0.99)
        }
    }

    @Test func stripsFansAndSkippedPoints() throws {
        var builder = GLTFBuilder()
        var strip = Bytes(bigEndian: false)
        for point: SIMD3<Float> in [[0, 0, 0], [1, 0, 0], [0, 1, 0], [1, 1, 0]] { strip.f32(point.x); strip.f32(point.y); strip.f32(point.z) }
        var fan = Bytes(bigEndian: false)
        for point: SIMD3<Float> in [[0, 0, 1], [1, 0, 1], [1, 1, 1], [0, 1, 1], [-1, 1, 1]] { fan.f32(point.x); fan.f32(point.y); fan.f32(point.z) }
        let stripAccessor = builder.accessor(view: builder.view(strip.data), componentType: 5126, count: 4, type: "VEC3")
        let fanAccessor = builder.accessor(view: builder.view(fan.data), componentType: 5126, count: 5, type: "VEC3")
        let glb = try builder.glb([
            "nodes": [["mesh": 0]],
            "meshes": [["primitives": [
                ["attributes": ["POSITION": stripAccessor], "mode": 5],
                ["attributes": ["POSITION": fanAccessor], "mode": 6],
                ["attributes": ["POSITION": fanAccessor], "mode": 0],
            ]]],
        ])
        let mesh = try GLBReader.read(glb)
        #expect(mesh.indices == [0, 1, 2, 1, 3, 2, 5, 6, 4, 6, 7, 4, 7, 8, 4])
        #expect((0..<mesh.triangleCount).allSatisfy { faceNormal(mesh.triangle($0).0, mesh.triangle($0).1, mesh.triangle($0).2).z > 0 })
    }

    @Test func pointsAndLinesOnlyAreUnsupported() throws {
        for (mode, reason) in [(0, "points"), (1, "lines"), (3, "lines")] {
            var builder = GLTFBuilder()
            var points = Bytes(bigEndian: false)
            for value: Float in [0, 0, 0, 1, 0, 0, 0, 1, 0] { points.f32(value) }
            let accessor = builder.accessor(view: builder.view(points.data), componentType: 5126, count: 3, type: "VEC3")
            let glb = try builder.glb([
                "nodes": [["mesh": 0]],
                "meshes": [["primitives": [["attributes": ["POSITION": accessor], "mode": mode]]]],
            ])
            #expect(throws: ModelReadError.unsupported(reason)) { try GLBReader.read(glb) }
        }
    }

    @Test func mixedMaterialsKeepTheFirstNameWithoutTexture() throws {
        let cube = try GLBWriter.binary(try Fixtures.cube(), name: "cube")
        let mixed = try GLTFBuilder.rewrite(cube) { json in
            var meshes = json["meshes"] as! [[String: Any]]
            var primitives = meshes[0]["primitives"] as! [[String: Any]]
            var second = primitives[0]
            second["material"] = 1
            primitives.append(second)
            meshes[0]["primitives"] = primitives
            json["meshes"] = meshes
            var materials = json["materials"] as! [[String: Any]]
            materials.append(["name": "other"])
            json["materials"] = materials
        }
        let mesh = try GLBReader.read(mixed)
        #expect(mesh.triangleCount == 24)
        #expect(mesh.material == MeshMaterial(name: "ceramic", baseColorTexture: nil))
    }

    @Test func dataURIBuffersAreRead() throws {
        var builder = GLTFBuilder()
        var points = Bytes(bigEndian: false)
        for value: Float in [0, 0, 0, 1, 0, 0, 0, 1, 0] { points.f32(value) }
        let accessor = builder.accessor(view: builder.view(points.data), componentType: 5126, count: 3, type: "VEC3")
        var json = builder.document([
            "nodes": [["mesh": 0]],
            "meshes": [["primitives": [["attributes": ["POSITION": accessor]]]]],
        ])
        json["buffers"] = [["byteLength": builder.bin.count,
                            "uri": "data:application/octet-stream;base64," + builder.bin.base64EncodedString()]]
        let mesh = try GLBReader.read(GLTFBuilder.pack(json, bin: nil))
        #expect(mesh.positions == [[0, 0, 0], [1, 0, 0], [0, 1, 0]])
        #expect(mesh.indices == [0, 1, 2])
    }

    // MARK: Refusals

    @Test func compressionAndExternalFilesAreUnsupported() throws {
        let cube = try GLBWriter.binary(try Fixtures.cube(), name: "cube")
        for (extensionName, reason) in [
            ("KHR_draco_mesh_compression", "draco"), ("EXT_meshopt_compression", "meshopt"), ("KHR_mesh_quantization", "quantization"),
        ] {
            let file = try GLTFBuilder.rewrite(cube) { json in
                json["extensionsUsed"] = [extensionName]
                json["extensionsRequired"] = [extensionName]
            }
            #expect(throws: ModelReadError.unsupported(reason)) { try GLBReader.read(file) }
        }
        let optional = try GLTFBuilder.rewrite(cube) { json in json["extensionsUsed"] = ["KHR_texture_transform"]; json["extensionsRequired"] = ["KHR_texture_transform"] }
        #expect(try GLBReader.read(optional).triangleCount == 12)

        let external = try GLTFBuilder.rewrite(cube) { json in
            var buffers = json["buffers"] as! [[String: Any]]
            buffers[0]["uri"] = "cube.bin"
            json["buffers"] = buffers
        }
        #expect(throws: ModelReadError.unsupported("external-buffer")) { try GLBReader.read(external) }

        let sparse = try GLTFBuilder.rewrite(cube) { json in
            var accessors = json["accessors"] as! [[String: Any]]
            accessors[0]["sparse"] = ["count": 1, "indices": ["bufferView": 0, "componentType": 5125], "values": ["bufferView": 0]]
            json["accessors"] = accessors
        }
        #expect(throws: ModelReadError.unsupported("sparse")) { try GLBReader.read(sparse) }
    }

    @Test func brokenFilesAreRefused() throws {
        let cube = try GLBWriter.binary(try Fixtures.cube(), name: "cube")
        #expect(throws: ModelReadError.unrecognizedFormat) { try GLBReader.read(Data("{\"asset\":{}}".utf8)) }
        var version1 = cube
        version1[4] = 1
        #expect(throws: ModelReadError.unsupported("gltf-version-1")) { try GLBReader.read(version1) }

        let badIndex = try GLTFBuilder.rewrite(cube) { json in
            var accessors = json["accessors"] as! [[String: Any]]
            accessors[0]["count"] = 1  // positions: one vertex, the indices go up to 23
            json["accessors"] = accessors
        }
        #expect(throws: ModelReadError.self) { try GLBReader.read(badIndex) }

        let outside = try GLTFBuilder.rewrite(cube) { json in
            var accessors = json["accessors"] as! [[String: Any]]
            accessors[0]["byteOffset"] = 1_000_000
            json["accessors"] = accessors
        }
        #expect(throws: ModelReadError.malformed("gltf accessor out of bounds")) { try GLBReader.read(outside) }

        let cycle = try GLTFBuilder.rewrite(cube) { json in
            json["nodes"] = [["mesh": 0, "children": [1]], ["children": [0]]]
        }
        #expect(try GLBReader.read(cycle).triangleCount == 12)

        let noScene = try GLTFBuilder.rewrite(cube) { json in
            json["scene"] = nil
            json["scenes"] = nil
        }
        #expect(try GLBReader.read(noScene).triangleCount == 12)
    }

    @Test func damagedFilesNeverCrash() throws {
        let glb = try GLBWriter.binary(try Fixtures.cube(), name: "cube")
        for length in 0..<glb.count {
            _ = try? GLBReader.read(glb.prefix(length))
        }
        for index in 0..<glb.count {
            var damaged = glb
            damaged[index] ^= 0x5A
            _ = try? GLBReader.read(damaged)
        }
    }
}

/// The largest per-axis difference.
func maxDifference(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
    let difference = a - b
    return max(abs(difference.x), abs(difference.y), abs(difference.z))
}

/// Builds GLB files by hand: buffer views over one BIN buffer, accessors, any document.
struct GLTFBuilder {
    var bin = Data()
    var bufferViews: [[String: Any]] = []
    var accessors: [[String: Any]] = []

    mutating func view(_ bytes: Data, stride: Int? = nil) -> Int {
        while bin.count % 4 != 0 { bin.append(0) }
        var view: [String: Any] = ["buffer": 0, "byteOffset": bin.count, "byteLength": bytes.count]
        if let stride { view["byteStride"] = stride }
        bin.append(bytes)
        bufferViews.append(view)
        return bufferViews.count - 1
    }

    mutating func accessor(view: Int, componentType: Int, count: Int, type: String, offset: Int = 0, normalized: Bool = false) -> Int {
        var accessor: [String: Any] = ["bufferView": view, "componentType": componentType, "count": count, "type": type]
        if offset != 0 { accessor["byteOffset"] = offset }
        if normalized { accessor["normalized"] = true }
        accessors.append(accessor)
        return accessors.count - 1
    }

    func document(_ json: [String: Any]) -> [String: Any] {
        var document = json
        document["asset"] = ["version": "2.0"]
        document["buffers"] = [["byteLength": bin.count]]
        document["bufferViews"] = bufferViews
        document["accessors"] = accessors
        return document
    }

    func glb(_ json: [String: Any]) throws -> Data {
        try Self.pack(document(json), bin: bin)
    }

    /// GLBWriter output with its JSON changed by `edit`, the BIN chunk kept.
    static func rewrite(_ glb: Data, edit: (inout [String: Any]) -> Void) throws -> Data {
        let parsed = try ParsedGLB(glb)
        var json = parsed.json
        edit(&json)
        return try pack(json, bin: parsed.bin)
    }

    static func pack(_ json: [String: Any], bin: Data?) throws -> Data {
        var text = try JSONSerialization.data(withJSONObject: json)
        while text.count % 4 != 0 { text.append(0x20) }
        var body = Bytes(bigEndian: false)
        body.u32(UInt32(text.count))
        body.u32(0x4E4F_534A)
        body.data.append(text)
        if var bin {
            while bin.count % 4 != 0 { bin.append(0) }
            body.u32(UInt32(bin.count))
            body.u32(0x004E_4942)
            body.data.append(bin)
        }
        var header = Bytes(bigEndian: false)
        header.u32(0x4654_6C67)
        header.u32(2)
        header.u32(UInt32(12 + body.data.count))
        return header.data + body.data
    }
}
