import Foundation

/// Writes Wavefront OBJ, with an MTL file and the texture when the mesh has a material.
///
///     <base>.obj           v / vt / vn, then `usemtl` and `f v/vt/vn …` (1-based, one shared index)
///     <base>.mtl           diffuse material, `map_Kd <base>-texture.<png|jpg>`
///     <base>-texture.png   the texture's bytes, unchanged
///
/// The files reference each other by bare relative names. OBJ has no units or axis metadata: the
/// numbers are in whatever units the caller scaled to (`ExportOptions`).
public enum OBJWriter {
    /// Positions with `positionPlaces` decimals (6 in meters = 1 µm), UVs with 6, normals with 4.
    public static func files(for mesh: TriangleMesh, baseName: String, positionPlaces: Int = 6) -> [ExportFile] {
        let base = ExportFileName.make(from: baseName)
        let texture = mesh.exportedTexture
        let materialName = mesh.material.map { sanitizedMaterialName($0.name) }
        let textureName = texture.map { "\(base)-texture.\($0.format.fileExtension)" }

        var obj = ByteWriter(capacity: mesh.vertexCount * 40 + mesh.triangleCount * 30)
        obj.append("# Lidarka OBJ\n")
        if materialName != nil { obj.append("mtllib \(base).mtl\n") }
        obj.append("o \(base)\n")
        for position in mesh.positions {
            obj.append("v ")
            obj.append(position.x, places: positionPlaces)
            obj.append(byte: 0x20)
            obj.append(position.y, places: positionPlaces)
            obj.append(byte: 0x20)
            obj.append(position.z, places: positionPlaces)
            obj.append(byte: 0x0A)
        }
        if let uvs = mesh.uvs {
            for uv in uvs {
                obj.append("vt ")
                obj.append(uv.x, places: uvPlaces)
                obj.append(byte: 0x20)
                obj.append(uv.y, places: uvPlaces)
                obj.append(byte: 0x0A)
            }
        }
        if let normals = mesh.normals {
            for normal in normals {
                obj.append("vn ")
                obj.append(normal.x, places: normalPlaces)
                obj.append(byte: 0x20)
                obj.append(normal.y, places: normalPlaces)
                obj.append(byte: 0x20)
                obj.append(normal.z, places: normalPlaces)
                obj.append(byte: 0x0A)
            }
        }
        if let materialName { obj.append("usemtl \(materialName)\n") }
        let hasUVs = mesh.uvs != nil
        let hasNormals = mesh.normals != nil
        for triangle in 0..<mesh.triangleCount {
            obj.append(byte: UInt8(ascii: "f"))
            for corner in 0..<3 {
                let index = mesh.indices[triangle * 3 + corner] + 1
                obj.append(byte: 0x20)
                obj.append(decimal: index)
                if hasUVs || hasNormals {
                    obj.append(byte: UInt8(ascii: "/"))
                    if hasUVs { obj.append(decimal: index) }
                    if hasNormals {
                        obj.append(byte: UInt8(ascii: "/"))
                        obj.append(decimal: index)
                    }
                }
            }
            obj.append(byte: 0x0A)
        }

        var files = [ExportFile(name: "\(base).obj", data: obj.data)]
        if let materialName {
            var mtl = "# Lidarka MTL\nnewmtl \(materialName)\nKa 1 1 1\nKd 1 1 1\nKs 0 0 0\nNs 0\nd 1\nillum 1\n"
            if let textureName { mtl += "map_Kd \(textureName)\n" }
            files.append(ExportFile(name: "\(base).mtl", data: Data(mtl.utf8)))
        }
        if let texture, let textureName {
            files.append(ExportFile(name: textureName, data: texture.data))
        }
        return files
    }

    static let uvPlaces = 6
    static let normalPlaces = 4

    /// MTL names end at whitespace: keep ASCII letters, digits, `-`, `_`, `.`; replace the rest.
    static func sanitizedMaterialName(_ name: String) -> String {
        let allowed = name.unicodeScalars.map { scalar -> Character in
            switch scalar {
            case "a"..."z", "A"..."Z", "0"..."9", "-", "_", ".": Character(scalar)
            default: "_"
            }
        }
        return allowed.isEmpty ? "material" : String(allowed)
    }
}
