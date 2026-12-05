import CoreGraphics
import Foundation
import MeshCore
import ModelIO
import simd

/// USDZ and OBJ (with MTL and textures beside it) → `TriangleMesh`, through Model I/O.
///
/// Every mesh in the file is merged into one, with its world transform applied (meters, Y up: the
/// capture's space; Model I/O does not report a USD stage's `metersPerUnit`, so a model authored in
/// other units keeps its numbers). Polygons are triangulated by Model I/O (`preserveTopology:
/// false`) and the vertices are laid out by one descriptor: position, normal, UV. Normals that the
/// file lacks come back as zeros and are recomputed; UVs that are all zero are dropped.
///
/// The base-colour texture keeps its original bytes when Model I/O names a readable file (OBJ's
/// `map_Kd`); inside a USDZ package it is decoded by Model I/O and re-encoded (JPEG, or PNG with
/// alpha). A file whose meshes use different textures keeps none: `TriangleMesh` has one material.
enum ModelIOLoader {
    enum Failure: Error, Equatable {
        case noMeshes
    }

    /// Synchronous and slow (hundreds of milliseconds for a scan): call off the main actor.
    static func load(_ url: URL) throws -> TriangleMesh {
        let descriptor = MDLVertexDescriptor()
        descriptor.attributes[0] = MDLVertexAttribute(
            name: MDLVertexAttributePosition, format: .float3, offset: 0, bufferIndex: 0)
        descriptor.attributes[1] = MDLVertexAttribute(
            name: MDLVertexAttributeNormal, format: .float3, offset: 12, bufferIndex: 0)
        descriptor.attributes[2] = MDLVertexAttribute(
            name: MDLVertexAttributeTextureCoordinate, format: .float2, offset: 24, bufferIndex: 0)
        descriptor.layouts[0] = MDLVertexBufferLayout(stride: 32)

        var loadError: NSError?
        let asset = MDLAsset(
            url: url, vertexDescriptor: descriptor, bufferAllocator: MDLMeshBufferDataAllocator(), preserveTopology: false,
            error: &loadError)
        if let loadError { throw loadError }
        asset.loadTextures()
        let meshes = asset.childObjects(of: MDLMesh.self).compactMap { $0 as? MDLMesh }

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        var textures: [TextureCandidate] = []
        var anyNormal = false
        var anyUV = false

        for mesh in meshes {
            let vertexCount = mesh.vertexCount
            guard vertexCount > 0, let buffer = mesh.vertexBuffers.first, buffer.length >= vertexCount * 32 else { continue }
            let submeshes = (mesh.submeshes as? [MDLSubmesh]) ?? []
            let triangleSubmeshes = submeshes.filter { $0.geometryType == MDLGeometryType.triangles && $0.indexCount > 0 }
            guard !triangleSubmeshes.isEmpty else { continue }

            let world = MDLTransform.globalTransform(with: mesh, atTime: 0)
            let normalMatrix = simd_float3x3(
                SIMD3(world.columns.0.x, world.columns.0.y, world.columns.0.z),
                SIMD3(world.columns.1.x, world.columns.1.y, world.columns.1.z),
                SIMD3(world.columns.2.x, world.columns.2.y, world.columns.2.z)
            ).inverse.transpose
            let base = UInt32(positions.count)

            let map = buffer.map()
            let bytes = UnsafeRawPointer(map.bytes)
            positions.reserveCapacity(positions.count + vertexCount)
            for vertex in 0..<vertexCount {
                let start = bytes + vertex * 32
                let p = SIMD3<Float>(start.loadUnaligned(as: Float.self), (start + 4).loadUnaligned(as: Float.self), (start + 8).loadUnaligned(as: Float.self))
                let n = SIMD3<Float>((start + 12).loadUnaligned(as: Float.self), (start + 16).loadUnaligned(as: Float.self), (start + 20).loadUnaligned(as: Float.self))
                let t = SIMD2<Float>((start + 24).loadUnaligned(as: Float.self), (start + 28).loadUnaligned(as: Float.self))
                let worldPoint = world * SIMD4<Float>(p, 1)
                positions.append(SIMD3(worldPoint.x, worldPoint.y, worldPoint.z))
                let worldNormal = normalMatrix * n
                let length = simd_length(worldNormal)
                if length > 1e-6, length.isFinite {
                    normals.append(worldNormal / length)
                    anyNormal = true
                } else {
                    normals.append(.zero)
                }
                if t != .zero { anyUV = true }
                uvs.append(t)
            }

            for submesh in triangleSubmeshes {
                let indexBuffer = submesh.indexBuffer(asIndexType: .uInt32)
                let indexMap = indexBuffer.map()
                let count = min(submesh.indexCount, indexBuffer.length / 4) / 3 * 3
                let pointer = UnsafeRawPointer(indexMap.bytes)
                indices.reserveCapacity(indices.count + count)
                for index in 0..<count {
                    let value = pointer.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self)
                    guard Int(value) < vertexCount else { throw ModelReadError.malformed("index out of range") }
                    indices.append(base + value)
                }
                textures.append(TextureCandidate(submesh.material, assetURL: url, triangles: count / 3))
            }
        }

        guard !indices.isEmpty else { throw Failure.noMeshes }
        let hasAllNormals = anyNormal && !normals.contains(.zero)
        var mesh = try TriangleMesh(
            positions: positions, indices: indices,
            normals: hasAllNormals ? normals : nil,
            uvs: anyUV ? uvs : nil,
            material: material(from: textures, hasUVs: anyUV))
        if !hasAllNormals { mesh = mesh.withComputedNormals() }
        return MeshSimplifier.welded(mesh)
    }

    /// The one material of the merged mesh: the base-colour texture when every textured part
    /// uses the same one.
    private static func material(from candidates: [TextureCandidate], hasUVs: Bool) -> MeshMaterial? {
        let textured = candidates.filter { $0.key != nil }
        let name = candidates.max { $0.triangles < $1.triangles }?.name ?? "material"
        guard hasUVs, let first = textured.first, textured.allSatisfy({ $0.key == first.key }) else {
            return candidates.isEmpty ? nil : MeshMaterial(name: name)
        }
        return MeshMaterial(name: name, baseColorTexture: first.texture())
    }

    /// The base-colour texture a submesh's material refers to, read lazily (decoding is costly).
    private struct TextureCandidate {
        let name: String
        let triangles: Int
        /// Identifies the texture (its URL or file name) to tell shared from different ones.
        let key: String?
        private let fileURL: URL?
        private let modelIOTexture: MDLTexture?

        init(_ material: MDLMaterial?, assetURL: URL, triangles: Int) {
            self.triangles = triangles
            name = material?.name.isEmpty == false ? material!.name : "material"
            guard let property = material?.property(with: .baseColor) else {
                key = nil
                fileURL = nil
                modelIOTexture = nil
                return
            }
            var url = property.urlValue
            if url == nil, property.type == .string, let path = property.stringValue, !path.isEmpty {
                url = URL(filePath: path, relativeTo: assetURL.deletingLastPathComponent()).absoluteURL
            }
            let texture = property.textureSamplerValue?.texture
            fileURL = url?.isFileURL == true ? url : nil
            modelIOTexture = texture
            if let url {
                key = url.absoluteString
            } else if let texture {
                key = texture.name.isEmpty ? "texture-\(ObjectIdentifier(texture).hashValue)" : texture.name
            } else {
                key = nil
            }
        }

        func texture() -> MeshTexture? {
            if let fileURL, let data = try? Data(contentsOf: fileURL), let texture = try? MeshTexture(encoded: data) {
                return texture
            }
            if let fileURL, let data = try? Data(contentsOf: fileURL), let image = ImageCoding.cgImage(from: data) {
                return try? ImageCoding.texture(from: image)
            }
            guard let image = modelIOTexture?.imageFromTexture()?.takeUnretainedValue() else { return nil }
            return try? ImageCoding.texture(from: image)
        }
    }
}
