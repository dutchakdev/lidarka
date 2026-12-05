import Foundation

/// Reads binary glTF 2.0 (GLB) into one `TriangleMesh`, as the viewer and the exporters need it.
///
/// Every triangle primitive of every mesh reachable from the default scene's node tree (all root
/// nodes when there is no scene) is merged, with the node transforms (matrix or TRS, composed
/// down the hierarchy) baked into positions and normals (inverse-transpose). A mirroring
/// transform flips the triangle winding back to counter-clockwise. Modes 4 (triangles), 5 (strip)
/// and 6 (fan) are read; points and lines are skipped.
///
/// Accessors: float positions and normals; `TEXCOORD_0` as float or normalized unsigned
/// byte/short (v turned back to the OBJ convention, `1 − v`); indices as unsigned byte, short or
/// int, or none. `byteStride` and offsets are honoured. Buffers are the GLB `BIN` chunk or
/// `data:` URIs (base64). Not read, with `ModelReadError.unsupported`: Draco (`draco`), meshopt
/// (`meshopt`), quantized attributes (`quantization`), sparse accessors (`sparse`), external
/// files (`external-buffer`), glTF 1.0 (`gltf-version-1`), and files with only points or lines.
///
/// The material: when every kept primitive uses the same material, its name and its base-colour
/// texture (PNG or JPEG stored in a buffer view or a `data:` URI); with mixed materials, the
/// first one's name without a texture. Normals and UVs are kept only when every primitive has
/// them.
public enum GLBReader {
    public static func read(_ data: Data) throws -> TriangleMesh {
        var document = try GLTFDocument(glb: data)
        return try document.mergedMesh()
    }
}

struct GLTFDocument {
    static let magic: UInt32 = 0x4654_6C67
    static let jsonChunk: UInt32 = 0x4E4F_534A
    static let binChunk: UInt32 = 0x004E_4942

    let json: [String: Any]
    let bin: [UInt8]?
    private var buffers: [Int: [UInt8]] = [:]
    private var pieces: [Int: [Piece]] = [:]

    init(glb data: Data) throws {
        var json: [UInt8]?
        var bin: [UInt8]?
        try data.withUnsafeBytes { raw in
            let bytes = ByteView(raw)
            guard bytes.count >= 12, bytes.le32(0) == Self.magic else { throw ModelReadError.unrecognizedFormat }
            let version = bytes.le32(4)
            guard version == 2 else { throw ModelReadError.unsupported("gltf-version-\(version)") }
            let length = Int(bytes.le32(8))
            guard length >= 20, length <= bytes.count else { throw ModelReadError.malformed("glb length") }
            var offset = 12
            while offset + 8 <= length {
                let chunkLength = Int(bytes.le32(offset))
                let type = bytes.le32(offset + 4)
                guard chunkLength <= length - offset - 8 else { throw ModelReadError.malformed("glb chunk length") }
                if json == nil {
                    guard type == Self.jsonChunk else { throw ModelReadError.malformed("glb first chunk is not JSON") }
                    json = try bytes.bytes(offset + 8, chunkLength)
                } else if type == Self.binChunk, bin == nil {
                    bin = try bytes.bytes(offset + 8, chunkLength)
                }
                offset += 8 + chunkLength
            }
        }
        guard var text = json else { throw ModelReadError.malformed("glb without JSON") }
        // The chunk is padded with spaces; some writers pad with zeros.
        while let last = text.last, last == 0x20 || last == 0x00 { text.removeLast() }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text)) as? [String: Any] else {
            throw ModelReadError.malformed("glb JSON")
        }
        self.json = object
        self.bin = bin
        try checkRequiredExtensions()
    }

    private func checkRequiredExtensions() throws {
        let required = (json["extensionsRequired"] as? [Any])?.compactMap { $0 as? String } ?? []
        for name in required {
            switch name {
            case "KHR_draco_mesh_compression": throw ModelReadError.unsupported("draco")
            case "EXT_meshopt_compression", "KHR_meshopt_compression": throw ModelReadError.unsupported("meshopt")
            case "KHR_mesh_quantization": throw ModelReadError.unsupported("quantization")
            default: continue  // texture and material extensions do not stop the geometry
            }
        }
    }

    // MARK: JSON helpers

    func list(_ key: String) -> [[String: Any]] {
        json[key] as? [[String: Any]] ?? []
    }

    // MARK: Merging

    /// A primitive in the mesh's own space, as a triangle list.
    struct Piece {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]?
        var uvs: [SIMD2<Float>]?
        var indices: [UInt32]
        var material: Int?
    }

    mutating func mergedMesh() throws -> TriangleMesh {
        var instances: [(Piece, Matrix4)] = []
        var skipped: String?
        for (meshIndex, transform) in try meshInstances() {
            let (meshPieces, skippedKind) = try piecesOfMesh(meshIndex)
            if skipped == nil { skipped = skippedKind }
            instances += meshPieces.map { ($0, transform) }
        }
        guard !instances.isEmpty else {
            if let skipped { throw ModelReadError.unsupported(skipped) }
            throw ModelReadError.empty
        }

        let keepNormals = instances.allSatisfy { $0.0.normals != nil }
        let keepUVs = instances.allSatisfy { $0.0.uvs != nil }
        let vertexTotal = instances.reduce(0) { $0 + $1.0.positions.count }
        guard vertexTotal <= Int(UInt32.max) else { throw ModelReadError.unsupported("too-many-vertices") }

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        positions.reserveCapacity(vertexTotal)
        if keepNormals { normals.reserveCapacity(vertexTotal) }
        if keepUVs { uvs.reserveCapacity(vertexTotal) }
        indices.reserveCapacity(instances.reduce(0) { $0 + $1.0.indices.count })

        for (piece, transform) in instances {
            let base = UInt32(positions.count)
            if transform.isIdentity {
                positions += piece.positions
                if keepNormals, let pieceNormals = piece.normals { normals += pieceNormals }
            } else {
                positions += piece.positions.map(transform.point)
                if keepNormals, let pieceNormals = piece.normals { normals += pieceNormals.map(transform.normal) }
            }
            if keepUVs, let pieceUVs = piece.uvs { uvs += pieceUVs }
            let mirrored = transform.determinant < 0
            for triangle in stride(from: 0, to: piece.indices.count, by: 3) {
                let a = piece.indices[triangle], b = piece.indices[triangle + 1], c = piece.indices[triangle + 2]
                indices.append(base + a)
                indices.append(base + (mirrored ? c : b))
                indices.append(base + (mirrored ? b : c))
            }
        }

        let materialIndices = instances.map(\.0.material)
        var material: MeshMaterial?
        if let first = materialIndices.compactMap({ $0 }).first {
            let shared = materialIndices.allSatisfy { $0 == first }
            material = self.material(first, withTexture: shared)
        }
        return try makeImportedMesh(
            positions: positions, indices: indices,
            normals: keepNormals ? normals : nil, uvs: keepUVs ? uvs : nil, material: material)
    }

    /// (mesh, world transform) for every node with a mesh under the default scene's roots.
    private func meshInstances() throws -> [(Int, Matrix4)] {
        let nodes = list("nodes")
        let meshCount = list("meshes").count
        guard !nodes.isEmpty else {
            // No nodes (not conforming, but harmless): every mesh as is.
            return (0..<meshCount).map { ($0, .identity) }
        }
        var roots: [Int]
        let scenes = list("scenes")
        if !scenes.isEmpty {
            let index = intValue(json["scene"]) ?? 0
            guard scenes.indices.contains(index) else { throw ModelReadError.malformed("gltf scene index") }
            roots = (scenes[index]["nodes"] as? [Any])?.compactMap(intValue) ?? []
        } else {
            var isChild = [Bool](repeating: false, count: nodes.count)
            for node in nodes {
                for child in (node["children"] as? [Any])?.compactMap(intValue) ?? [] where nodes.indices.contains(child) {
                    isChild[child] = true
                }
            }
            roots = nodes.indices.filter { !isChild[$0] }
        }

        var result: [(Int, Matrix4)] = []
        var visited = [Bool](repeating: false, count: nodes.count)
        var stack = roots.reversed().map { ($0, Matrix4.identity) }
        while let item = stack.popLast() {
            let (index, parent) = item
            guard nodes.indices.contains(index) else { throw ModelReadError.malformed("gltf node index") }
            // A node has one parent in glTF; a second visit is a cycle or a broken file.
            guard !visited[index] else { continue }
            visited[index] = true
            let node = nodes[index]
            let world = parent * (try localTransform(node))
            if let mesh = intValue(node["mesh"]) {
                guard mesh >= 0, mesh < meshCount else { throw ModelReadError.malformed("gltf mesh index") }
                result.append((mesh, world))
            }
            let children = (node["children"] as? [Any])?.compactMap(intValue) ?? []
            stack += children.reversed().map { ($0, world) }
        }
        return result
    }

    private func localTransform(_ node: [String: Any]) throws -> Matrix4 {
        if let matrix = node["matrix"] as? [Any] {
            let values = matrix.compactMap(doubleValue).map(Float.init)
            guard values.count == 16, values.allSatisfy(\.isFinite) else { throw ModelReadError.malformed("gltf node matrix") }
            return Matrix4(columns: (
                SIMD4(values[0], values[1], values[2], values[3]), SIMD4(values[4], values[5], values[6], values[7]),
                SIMD4(values[8], values[9], values[10], values[11]), SIMD4(values[12], values[13], values[14], values[15])))
        }
        func vector(_ key: String, _ count: Int, default value: [Float]) throws -> [Float] {
            guard let array = node[key] as? [Any] else { return value }
            let values = array.compactMap(doubleValue).map(Float.init)
            guard values.count == count, values.allSatisfy(\.isFinite) else { throw ModelReadError.malformed("gltf node \(key)") }
            return values
        }
        let t = try vector("translation", 3, default: [0, 0, 0])
        let r = try vector("rotation", 4, default: [0, 0, 0, 1])
        let s = try vector("scale", 3, default: [1, 1, 1])
        return Matrix4(translation: SIMD3(t[0], t[1], t[2]), rotation: SIMD4(r[0], r[1], r[2], r[3]), scale: SIMD3(s[0], s[1], s[2]))
    }

    /// The triangle pieces of a mesh (cached: instanced meshes are read once) and, when some
    /// primitives were points or lines, which.
    private mutating func piecesOfMesh(_ index: Int) throws -> ([Piece], String?) {
        let mesh = list("meshes")[index]
        let primitives = mesh["primitives"] as? [[String: Any]] ?? []
        var skipped: String?
        if let cached = pieces[index] {
            for primitive in primitives {
                let mode = intValue(primitive["mode"]) ?? 4
                if mode == 0 { skipped = skipped ?? "points" } else if mode < 4 { skipped = skipped ?? "lines" }
            }
            return (cached, skipped)
        }
        var result: [Piece] = []
        for primitive in primitives {
            let mode = intValue(primitive["mode"]) ?? 4
            switch mode {
            case 0:
                skipped = skipped ?? "points"
                continue
            case 1, 2, 3:
                skipped = skipped ?? "lines"
                continue
            case 4, 5, 6:
                break
            default:
                throw ModelReadError.malformed("gltf primitive mode")
            }
            if let piece = try readPrimitive(primitive, mode: mode) { result.append(piece) }
        }
        pieces[index] = result
        return (result, skipped)
    }

    private mutating func readPrimitive(_ primitive: [String: Any], mode: Int) throws -> Piece? {
        guard let attributes = primitive["attributes"] as? [String: Any],
              let positionAccessor = intValue(attributes["POSITION"]) else { return nil }
        let extensions = primitive["extensions"] as? [String: Any]
        if extensions?["KHR_draco_mesh_compression"] != nil, try !hasBufferView(positionAccessor) {
            throw ModelReadError.unsupported("draco")
        }

        let positionValues = try floats(accessor: positionAccessor, type: "VEC3", allowIntegers: false)
        let vertexCount = positionValues.count / 3
        guard vertexCount > 0 else { return nil }
        let positions = (0..<vertexCount).map { SIMD3(positionValues[$0 * 3], positionValues[$0 * 3 + 1], positionValues[$0 * 3 + 2]) }

        var normals: [SIMD3<Float>]?
        if let accessor = intValue(attributes["NORMAL"]) {
            let values = try floats(accessor: accessor, type: "VEC3", allowIntegers: false)
            guard values.count == positionValues.count else { throw ModelReadError.malformed("gltf normal count") }
            normals = (0..<vertexCount).map { SIMD3(values[$0 * 3], values[$0 * 3 + 1], values[$0 * 3 + 2]) }
        }
        var uvs: [SIMD2<Float>]?
        if let accessor = intValue(attributes["TEXCOORD_0"]) {
            let values = try floats(accessor: accessor, type: "VEC2", allowIntegers: true)
            guard values.count == vertexCount * 2 else { throw ModelReadError.malformed("gltf texcoord count") }
            uvs = (0..<vertexCount).map { SIMD2(values[$0 * 2], 1 - values[$0 * 2 + 1]) }
        }

        let order: [UInt32]
        if let accessor = intValue(primitive["indices"]) {
            order = try indices(accessor: accessor)
            guard order.allSatisfy({ Int($0) < vertexCount }) else { throw ModelReadError.malformed("gltf index out of range") }
        } else {
            guard vertexCount <= Int(UInt32.max) else { throw ModelReadError.unsupported("too-many-vertices") }
            order = Array(0..<UInt32(vertexCount))
        }

        var triangles: [UInt32] = []
        switch mode {
        case 4:
            triangles = Array(order.prefix(order.count / 3 * 3))
        case 5 where order.count >= 3:
            triangles.reserveCapacity((order.count - 2) * 3)
            for index in 0..<order.count - 2 {
                // Odd triangles swap their last two corners to keep the winding.
                let a = order[index]
                let b = order[index + (index % 2 == 0 ? 1 : 2)], c = order[index + (index % 2 == 0 ? 2 : 1)]
                if a != b, b != c, a != c { triangles += [a, b, c] }  // joins between strips are degenerate
            }
        case 6 where order.count >= 3:
            triangles.reserveCapacity((order.count - 2) * 3)
            for index in 0..<order.count - 2 {
                let a = order[index + 1], b = order[index + 2], c = order[0]
                if a != b, b != c, a != c { triangles += [a, b, c] }
            }
        default:
            break
        }
        guard !triangles.isEmpty else { return nil }
        return Piece(positions: positions, normals: normals, uvs: uvs, indices: triangles, material: intValue(primitive["material"]))
    }

    // MARK: Materials

    private mutating func material(_ index: Int, withTexture: Bool) -> MeshMaterial {
        let materials = list("materials")
        guard materials.indices.contains(index) else { return MeshMaterial(name: "material") }
        let material = materials[index]
        let name = (material["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "material"
        var texture: MeshTexture?
        if withTexture,
           let pbr = material["pbrMetallicRoughness"] as? [String: Any],
           let info = pbr["baseColorTexture"] as? [String: Any],
           let textureIndex = intValue(info["index"]),
           (intValue(info["texCoord"]) ?? 0) == 0 {
            texture = try? self.texture(textureIndex)
        }
        return MeshMaterial(name: name, baseColorTexture: texture)
    }

    /// The PNG or JPEG behind texture `index`, or nil (external file, other format).
    private mutating func texture(_ index: Int) throws -> MeshTexture? {
        let textures = list("textures")
        guard textures.indices.contains(index), let source = intValue(textures[index]["source"]) else { return nil }
        let images = list("images")
        guard images.indices.contains(source) else { return nil }
        let image = images[source]
        if let view = intValue(image["bufferView"]) {
            let (bytes, start, length, _) = try bufferView(view)
            return try MeshTexture(encoded: Data(bytes[start..<start + length]))
        }
        if let uri = image["uri"] as? String, let bytes = Self.decodeDataURI(uri) {
            return try MeshTexture(encoded: Data(bytes))
        }
        return nil
    }

    // MARK: Buffers and accessors

    private mutating func buffer(_ index: Int) throws -> [UInt8] {
        if let cached = buffers[index] { return cached }
        let list = list("buffers")
        guard list.indices.contains(index) else { throw ModelReadError.malformed("gltf buffer index") }
        let buffer = list[index]
        let bytes: [UInt8]
        if let uri = buffer["uri"] as? String {
            guard uri.hasPrefix("data:") else { throw ModelReadError.unsupported("external-buffer") }
            guard let decoded = Self.decodeDataURI(uri) else { throw ModelReadError.malformed("gltf data uri") }
            bytes = decoded
        } else if index == 0, let bin {
            bytes = bin
        } else {
            // A meshopt fallback buffer holds no data: the views decode from another buffer.
            let extensions = buffer["extensions"] as? [String: Any] ?? [:]
            if extensions["EXT_meshopt_compression"] != nil || extensions["KHR_meshopt_compression"] != nil {
                throw ModelReadError.unsupported("meshopt")
            }
            throw ModelReadError.malformed("gltf buffer without data")
        }
        if let length = intValue(buffer["byteLength"]), length > bytes.count {
            throw ModelReadError.malformed("gltf buffer shorter than byteLength")
        }
        buffers[index] = bytes
        return bytes
    }

    /// `data:[<media type>][;base64],<data>`; only base64 payloads (what glTF writers emit).
    static func decodeDataURI(_ uri: String) -> [UInt8]? {
        guard uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ",") else { return nil }
        guard uri[..<comma].hasSuffix(";base64") else { return nil }
        guard let data = Data(base64Encoded: String(uri[uri.index(after: comma)...]), options: .ignoreUnknownCharacters) else {
            return nil
        }
        return [UInt8](data)
    }

    /// The buffer behind a view, the view's range in it and its stride.
    private mutating func bufferView(_ index: Int) throws -> ([UInt8], Int, Int, Int?) {
        let views = list("bufferViews")
        guard views.indices.contains(index) else { throw ModelReadError.malformed("gltf bufferView index") }
        let view = views[index]
        guard let bufferIndex = intValue(view["buffer"]), let length = intValue(view["byteLength"]) else {
            throw ModelReadError.malformed("gltf bufferView")
        }
        let offset = intValue(view["byteOffset"]) ?? 0
        let bytes = try buffer(bufferIndex)
        guard offset >= 0, length >= 0, offset <= bytes.count, length <= bytes.count - offset else {
            throw ModelReadError.malformed("gltf bufferView out of bounds")
        }
        return (bytes, offset, length, intValue(view["byteStride"]))
    }

    private func hasBufferView(_ accessor: Int) throws -> Bool {
        let accessors = list("accessors")
        guard accessors.indices.contains(accessor) else { throw ModelReadError.malformed("gltf accessor index") }
        return accessors[accessor]["bufferView"] != nil
    }

    private struct Layout {
        var bytes: [UInt8]?  // nil: no elements
        var start: Int
        var stride: Int
        var count: Int
        var componentType: Int
        var components: Int
        var normalized: Bool
    }

    private mutating func layout(accessor index: Int, type expected: String) throws -> Layout {
        let accessors = list("accessors")
        guard accessors.indices.contains(index) else { throw ModelReadError.malformed("gltf accessor index") }
        let accessor = accessors[index]
        guard accessor["sparse"] == nil else { throw ModelReadError.unsupported("sparse") }
        guard let componentType = intValue(accessor["componentType"]), let count = intValue(accessor["count"]), count >= 0,
              let type = accessor["type"] as? String else {
            throw ModelReadError.malformed("gltf accessor")
        }
        guard type == expected else { throw ModelReadError.malformed("gltf accessor type \(type)") }
        let components = expected == "SCALAR" ? 1 : expected == "VEC2" ? 2 : 3
        let componentSize: Int
        switch componentType {
        case 5120, 5121: componentSize = 1
        case 5122, 5123: componentSize = 2
        case 5125, 5126: componentSize = 4
        default: throw ModelReadError.malformed("gltf component type")
        }
        let elementSize = componentSize * components
        let normalized = accessor["normalized"] as? Bool ?? false
        guard let view = intValue(accessor["bufferView"]) else {
            // All zeros by the specification: only useful with sparse values, which are not read.
            guard count == 0 else { throw ModelReadError.malformed("gltf accessor without data") }
            return Layout(bytes: nil, start: 0, stride: elementSize, count: 0, componentType: componentType,
                          components: components, normalized: normalized)
        }
        let (bytes, viewStart, viewLength, byteStride) = try bufferView(view)
        let stride = byteStride ?? elementSize
        let offset = intValue(accessor["byteOffset"]) ?? 0
        guard stride >= elementSize, offset >= 0 else { throw ModelReadError.malformed("gltf accessor layout") }
        if count > 0 {
            let (span, overflow) = stride.multipliedReportingOverflow(by: count - 1)
            guard !overflow, offset <= viewLength, span <= viewLength - offset, elementSize <= viewLength - offset - span else {
                throw ModelReadError.malformed("gltf accessor out of bounds")
            }
        }
        return Layout(bytes: bytes, start: viewStart + offset, stride: stride, count: count, componentType: componentType,
                      components: components, normalized: normalized)
    }

    /// The accessor's values as floats, `components` per element. Integers are accepted when
    /// normalized (UVs as unsigned byte/short), or plain when `allowIntegers`.
    private mutating func floats(accessor index: Int, type: String, allowIntegers: Bool) throws -> [Float] {
        let layout = try layout(accessor: index, type: type)
        let total = layout.count * layout.components
        guard let bytes = layout.bytes else { return [] }
        if layout.componentType != 5126, !layout.normalized, !allowIntegers {
            throw ModelReadError.unsupported("quantization")
        }
        var values = [Float]()
        values.reserveCapacity(total)
        bytes.withUnsafeBytes { raw in
            let view = ByteView(raw)
            for element in 0..<layout.count {
                let base = layout.start + element * layout.stride
                for component in 0..<layout.components {
                    switch layout.componentType {
                    case 5126:
                        values.append(view.leFloat(base + component * 4))
                    case 5121:
                        let value = Float(view.u8(base + component))
                        values.append(layout.normalized ? value / 255 : value)
                    case 5120:
                        let value = Float(Int8(bitPattern: view.u8(base + component)))
                        values.append(layout.normalized ? max(value / 127, -1) : value)
                    case 5123:
                        let value = Float(view.le16(base + component * 2))
                        values.append(layout.normalized ? value / 65535 : value)
                    case 5122:
                        let value = Float(Int16(bitPattern: view.le16(base + component * 2)))
                        values.append(layout.normalized ? max(value / 32767, -1) : value)
                    default:
                        values.append(Float(view.le32(base + component * 4)))
                    }
                }
            }
        }
        return values
    }

    private mutating func indices(accessor index: Int) throws -> [UInt32] {
        let layout = try layout(accessor: index, type: "SCALAR")
        guard let bytes = layout.bytes else { return [] }
        guard [5121, 5123, 5125].contains(layout.componentType) else { throw ModelReadError.malformed("gltf index type") }
        var values = [UInt32]()
        values.reserveCapacity(layout.count)
        bytes.withUnsafeBytes { raw in
            let view = ByteView(raw)
            for element in 0..<layout.count {
                let offset = layout.start + element * layout.stride
                switch layout.componentType {
                case 5121: values.append(UInt32(view.u8(offset)))
                case 5123: values.append(UInt32(view.le16(offset)))
                default: values.append(view.le32(offset))
                }
            }
        }
        return values
    }
}

/// An integer from a JSON value (NSNumber on Apple platforms, Int or Double elsewhere).
fileprivate func intValue(_ value: Any?) -> Int? {
    guard let value, !(value is String) else { return nil }
    if let number = value as? Int { return number }
    // Never NSNumber.intValue: a huge double in a damaged file must not trap.
    if let number = value as? Double, number == number.rounded(), abs(number) < 9e15 { return Int(number) }
    return nil
}

/// A number from a JSON value.
fileprivate func doubleValue(_ value: Any?) -> Double? {
    guard let value, !(value is String) else { return nil }
    if let number = value as? Double { return number }
    if let number = value as? Int { return Double(number) }
    if let number = value as? NSNumber { return number.doubleValue }
    return nil
}

/// A 4×4 column-major affine transform (glTF's node matrices), implemented here because the
/// `simd` matrix types do not exist on Linux.
struct Matrix4: Equatable {
    var columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

    init(columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)) {
        self.columns = columns
    }

    static let identity = Matrix4(columns: ([1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]))

    /// T · R · S, the glTF order; `rotation` is a quaternion (x, y, z, w), normalized here.
    init(translation: SIMD3<Float>, rotation: SIMD4<Float>, scale: SIMD3<Float>) {
        var q = rotation
        let length = (q * q).sum().squareRoot()
        q = length > 0 ? q / length : SIMD4(0, 0, 0, 1)
        let (x, y, z, w) = (q.x, q.y, q.z, q.w)
        let column0 = SIMD3<Float>(1 - 2 * (y * y + z * z), 2 * (x * y + w * z), 2 * (x * z - w * y)) * scale.x
        let column1 = SIMD3<Float>(2 * (x * y - w * z), 1 - 2 * (x * x + z * z), 2 * (y * z + w * x)) * scale.y
        let column2 = SIMD3<Float>(2 * (x * z + w * y), 2 * (y * z - w * x), 1 - 2 * (x * x + y * y)) * scale.z
        columns = (SIMD4(column0, 0), SIMD4(column1, 0), SIMD4(column2, 0), SIMD4(translation, 1))
    }

    static func == (lhs: Matrix4, rhs: Matrix4) -> Bool {
        lhs.columns.0 == rhs.columns.0 && lhs.columns.1 == rhs.columns.1
            && lhs.columns.2 == rhs.columns.2 && lhs.columns.3 == rhs.columns.3
    }

    var isIdentity: Bool { self == .identity }

    static func * (lhs: Matrix4, rhs: Matrix4) -> Matrix4 {
        func apply(_ vector: SIMD4<Float>) -> SIMD4<Float> {
            lhs.columns.0 * vector.x + lhs.columns.1 * vector.y + lhs.columns.2 * vector.z + lhs.columns.3 * vector.w
        }
        return Matrix4(columns: (apply(rhs.columns.0), apply(rhs.columns.1), apply(rhs.columns.2), apply(rhs.columns.3)))
    }

    private var a: SIMD3<Float> { SIMD3(columns.0.x, columns.0.y, columns.0.z) }
    private var b: SIMD3<Float> { SIMD3(columns.1.x, columns.1.y, columns.1.z) }
    private var c: SIMD3<Float> { SIMD3(columns.2.x, columns.2.y, columns.2.z) }

    func point(_ point: SIMD3<Float>) -> SIMD3<Float> {
        let result = columns.0 * point.x + columns.1 * point.y + columns.2 * point.z + columns.3
        return SIMD3(result.x, result.y, result.z)
    }

    /// The determinant of the linear part: negative for a mirroring transform.
    var determinant: Float { (a * cross(b, c)).sum() }

    /// The normal through the inverse-transpose of the linear part, unit length (zero when the
    /// transform is degenerate).
    func normal(_ normal: SIMD3<Float>) -> SIMD3<Float> {
        // (A⁻¹)ᵀ = [b × c, c × a, a × b] / det for A = [a b c].
        var result = cross(b, c) * normal.x + cross(c, a) * normal.y + cross(a, b) * normal.z
        if determinant < 0 { result = -result }
        let length = (result * result).sum().squareRoot()
        return length > 0 && length.isFinite ? result / length : .zero
    }

    private func cross(_ u: SIMD3<Float>, _ v: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
    }
}
