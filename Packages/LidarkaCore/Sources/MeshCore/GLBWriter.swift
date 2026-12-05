import Foundation

/// Writes binary glTF 2.0 (GLB): one scene, one node, one mesh with one triangle primitive.
///
///     header    "glTF", version 2, total length                        12 bytes
///     JSON      chunk length, "JSON", the document padded with spaces  to 4 bytes
///     BIN       chunk length, "BIN\0", the buffer padded with zeros    to 4 bytes
///
/// The buffer holds, each at a 4-byte-aligned offset: POSITION (float VEC3, with min/max), NORMAL
/// (float VEC3), TEXCOORD_0 (float VEC2, v flipped to glTF's top-left origin), the UInt32 indices
/// and the embedded base-colour image. The material is pbrMetallicRoughness, non-metallic and
/// fully rough. glTF fixes the units to meters and the up axis to +Y (`ExportFormat.glb` forces
/// both in `ExportOptions.resolved(for:)`).
public enum GLBWriter {
    public static let magic: UInt32 = 0x4654_6C67  // "glTF"
    public static let jsonChunkType: UInt32 = 0x4E4F_534A  // "JSON"
    public static let binChunkType: UInt32 = 0x004E_4942  // "BIN\0"
    public static let generator = "Lidarka"

    public static func binary(_ mesh: TriangleMesh, name: String) throws -> Data {
        guard mesh.triangleCount > 0 else { throw ExportError.emptyMesh }
        let texture = mesh.exportedTexture

        var bin = ByteWriter(capacity: mesh.vertexCount * 32 + mesh.indices.count * 4 + (texture?.data.count ?? 0) + 16)
        var bufferViews: [String] = []
        var accessors: [String] = []

        func beginView() -> Int {
            bin.pad(toMultipleOf: 4, with: 0)
            return bin.count
        }
        func endView(from offset: Int, target: Int?) -> Int {
            var view = "{\"buffer\":0,\"byteOffset\":\(offset),\"byteLength\":\(bin.count - offset)"
            if let target { view += ",\"target\":\(target)" }
            bufferViews.append(view + "}")
            return bufferViews.count - 1
        }
        func addAccessor(view: Int, componentType: Int, count: Int, type: String, extra: String = "") -> Int {
            accessors.append("{\"bufferView\":\(view),\"componentType\":\(componentType),\"count\":\(count),\"type\":\"\(type)\"\(extra)}")
            return accessors.count - 1
        }

        // POSITION, with the min/max glTF requires.
        var start = beginView()
        for position in mesh.positions { append(position, to: &bin) }
        let bounds = mesh.bounds!  // non-empty: there is at least one triangle
        let minMax = ",\"min\":[\(jsonNumber(bounds.min.x)),\(jsonNumber(bounds.min.y)),\(jsonNumber(bounds.min.z))]"
            + ",\"max\":[\(jsonNumber(bounds.max.x)),\(jsonNumber(bounds.max.y)),\(jsonNumber(bounds.max.z))]"
        var attributes = "\"POSITION\":" + String(addAccessor(
            view: endView(from: start, target: arrayBuffer), componentType: float, count: mesh.vertexCount,
            type: "VEC3", extra: minMax))

        if let normals = mesh.normals {
            start = beginView()
            for normal in normals { append(normal, to: &bin) }
            attributes += ",\"NORMAL\":" + String(addAccessor(
                view: endView(from: start, target: arrayBuffer), componentType: float, count: mesh.vertexCount, type: "VEC3"))
        }
        if let uvs = mesh.uvs {
            start = beginView()
            for uv in uvs {
                bin.append(littleEndian: uv.x)
                bin.append(littleEndian: 1 - uv.y)
            }
            attributes += ",\"TEXCOORD_0\":" + String(addAccessor(
                view: endView(from: start, target: arrayBuffer), componentType: float, count: mesh.vertexCount, type: "VEC2"))
        }

        start = beginView()
        for index in mesh.indices { bin.append(littleEndian: index) }
        let indicesAccessor = addAccessor(
            view: endView(from: start, target: elementArrayBuffer), componentType: unsignedInt,
            count: mesh.indices.count, type: "SCALAR")

        var imageView: Int?
        if let texture {
            start = beginView()
            bin.append(texture.data)
            imageView = endView(from: start, target: nil)
        }
        bin.pad(toMultipleOf: 4, with: 0)

        // The document; keys in a fixed order, so equal meshes give identical bytes.
        var primitive = "{\"attributes\":{\(attributes)},\"indices\":\(indicesAccessor)"
        var json = "{\"asset\":{\"generator\":\(jsonString(generator)),\"version\":\"2.0\"}"
        json += ",\"scene\":0,\"scenes\":[{\"nodes\":[0]}]"
        json += ",\"nodes\":[{\"mesh\":0,\"name\":\(jsonString(name))}]"
        if let material = mesh.material {
            primitive += ",\"material\":0"
            var pbr = "\"metallicFactor\":0,\"roughnessFactor\":1"
            if imageView != nil { pbr = "\"baseColorTexture\":{\"index\":0}," + pbr }
            json += ",\"materials\":[{\"name\":\(jsonString(material.name)),\"pbrMetallicRoughness\":{\(pbr)}}]"
        }
        primitive += ",\"mode\":4}"
        json += ",\"meshes\":[{\"name\":\(jsonString(name)),\"primitives\":[\(primitive)]}]"
        if let texture, let imageView {
            json += ",\"textures\":[{\"sampler\":0,\"source\":0}]"
            json += ",\"samplers\":[{\"magFilter\":9729,\"minFilter\":9987,\"wrapS\":10497,\"wrapT\":10497}]"
            json += ",\"images\":[{\"bufferView\":\(imageView),\"mimeType\":\"\(texture.format.mimeType)\"}]"
        }
        json += ",\"accessors\":[\(accessors.joined(separator: ","))]"
        json += ",\"bufferViews\":[\(bufferViews.joined(separator: ","))]"
        json += ",\"buffers\":[{\"byteLength\":\(bin.count)}]}"

        var jsonChunk = ByteWriter(capacity: json.utf8.count + 3)
        jsonChunk.append(json)
        jsonChunk.pad(toMultipleOf: 4, with: 0x20)

        let totalLength = 12 + 8 + jsonChunk.count + 8 + bin.count
        guard totalLength <= Int(UInt32.max) else { throw ExportError.fileTooLarge }
        var glb = ByteWriter(capacity: totalLength)
        glb.append(littleEndian: magic)
        glb.append(littleEndian: UInt32(2))
        glb.append(littleEndian: UInt32(totalLength))
        glb.append(littleEndian: UInt32(jsonChunk.count))
        glb.append(littleEndian: jsonChunkType)
        glb.append(jsonChunk.bytes)
        glb.append(littleEndian: UInt32(bin.count))
        glb.append(littleEndian: binChunkType)
        glb.append(bin.bytes)
        return glb.data
    }

    private static let float = 5126
    private static let unsignedInt = 5125
    private static let arrayBuffer = 34962
    private static let elementArrayBuffer = 34963

    private static func append(_ vector: SIMD3<Float>, to writer: inout ByteWriter) {
        writer.append(littleEndian: vector.x)
        writer.append(littleEndian: vector.y)
        writer.append(littleEndian: vector.z)
    }
}
