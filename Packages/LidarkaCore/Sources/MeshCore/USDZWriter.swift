import Foundation

/// Writes a USDZ package (AR Quick Look, S21; «AR і сайти», S20) without Apple's frameworks, so it
/// runs the same on iOS 26 and 27 and is tested on Linux. RealityKit's `Entity.write(to:)` writes
/// `.reality` files and Model I/O does not export `.usdz` on iOS; USDKit needs iOS 27.
///
///     <base>.usda           the root layer (first in the package, as USDZ requires)
///     <base>-texture.png    the base-colour texture, when the mesh has one (and UVs)
///
/// The package is a ZIP of stored entries whose data starts at multiples of 64 bytes (the USDZ
/// specification). The layer, in meters and Y up (`metersPerUnit = 1`, `upAxis = "Y"`):
///
///     def Xform "<title>" (kind = "component")              the default prim
///         def Mesh "Mesh" (MaterialBindingAPI)              points, faceVertexCounts/Indices,
///                                                           normals and primvars:st per vertex,
///                                                           extent, subdivisionScheme "none"
///         def Scope "Materials"
///             def Material "<material>"                     outputs:surface
///                 def Shader "PreviewSurface"               UsdPreviewSurface: metallic 0, roughness 1,
///                                                           diffuseColor from the texture (or grey)
///                 def Shader "Texture"                      UsdUVTexture, sRGB, repeat
///                 def Shader "STReader"                     UsdPrimvarReader_float2 "st"
///
/// Numbers are written like the OBJ writer's (`ByteWriter`): locale-independent, 1 µm for points,
/// so equal meshes give identical bytes. The title goes into `doc` metadata; prim names are
/// sanitised identifiers.
public enum USDZWriter {
    /// The data alignment the USDZ specification requires.
    public static let alignment = 64
    /// Decimals: 1 µm in meters for points, as in the other text formats.
    static let positionPlaces = ExportUnit.meters.decimalPlaces
    static let normalPlaces = OBJWriter.normalPlaces
    static let uvPlaces = OBJWriter.uvPlaces
    /// The diffuse colour without a texture: neutral clay grey.
    static let untexturedColor = "(0.75, 0.75, 0.75)"

    /// `mesh` is in meters, Y up (`ExportOptions.resolved(for: .usdz)`). `name` is the scan's title,
    /// `baseName` names the files inside (made safe with `ExportFileName.make`).
    public static func archive(_ mesh: TriangleMesh, name: String, baseName: String) throws -> Data {
        guard mesh.triangleCount > 0 else { throw ExportError.emptyMesh }
        let base = ExportFileName.make(from: baseName)
        let texture = mesh.exportedTexture
        let textureName = texture.map { "\(base)-texture.\($0.format.fileExtension)" }
        var files = [ExportFile(name: "\(base).usda", data: layer(mesh, title: name, textureName: textureName))]
        if let texture, let textureName {
            files.append(ExportFile(name: textureName, data: texture.data))
        }
        return try ZipArchive.stored(files, alignment: alignment)
    }

    /// The root layer's text.
    static func layer(_ mesh: TriangleMesh, title: String, textureName: String?) -> Data {
        let names = Names(title: title, materialName: mesh.material?.name)
        let bounds = mesh.bounds ?? BoundingBox(min: .zero, max: .zero)

        var usda = ByteWriter(capacity: mesh.vertexCount * 60 + mesh.indices.count * 8 + 4096)
        usda.append(prologue(names))
        appendVectors([bounds.min, bounds.max], places: positionPlaces, to: &usda)
        usda.append(Part.counts)
        for triangle in 0..<mesh.triangleCount {
            usda.append(triangle == 0 ? "3" : ",3")
        }
        usda.append(Part.indices)
        for (position, index) in mesh.indices.enumerated() {
            if position > 0 { usda.append(byte: UInt8(ascii: ",")) }
            usda.append(decimal: index)
        }
        usda.append(binding(names))
        if let normals = mesh.normals {
            usda.append(Part.normals)
            appendVectors(normals, places: normalPlaces, to: &usda)
            usda.append(Part.perVertex)
        }
        usda.append(Part.points)
        appendVectors(mesh.positions, places: positionPlaces, to: &usda)
        usda.append(Part.pointsEnd)
        if let uvs = mesh.uvs {
            usda.append(Part.st)
            for (position, uv) in uvs.enumerated() {
                usda.append(position == 0 ? "(" : ",(")
                usda.append(uv.x, places: uvPlaces)
                usda.append(byte: UInt8(ascii: ","))
                usda.append(uv.y, places: uvPlaces)
                usda.append(byte: UInt8(ascii: ")"))
            }
            usda.append("]" + Part.perVertex)
        }
        usda.append(epilogue(names, textureName: textureName))
        return usda.data
    }

    // MARK: The fixed text (shared with ExportSizeEstimator)

    struct Names {
        var root: String
        var material: String
        var title: String

        init(title: String, materialName: String?) {
            root = USDZWriter.identifier(title)
            material = USDZWriter.identifier(materialName ?? "Material")
            self.title = title
        }

        var materialPath: String { "/\(root)/Materials/\(material)" }
    }

    /// The constant pieces between the arrays.
    enum Part {
        static let counts = "\n        int[] faceVertexCounts = ["
        static let indices = "]\n        int[] faceVertexIndices = ["
        static let normals = "        normal3f[] normals = "
        static let perVertex = " (\n            interpolation = \"vertex\"\n        )\n"
        static let points = "        point3f[] points = "
        static let pointsEnd = "\n"
        static let st = "        texCoord2f[] primvars:st = ["
    }

    /// Up to the extent's value.
    static func prologue(_ names: Names) -> String {
        """
        #usda 1.0
        (
            defaultPrim = "\(names.root)"
            doc = \(quoted(names.title))
            metersPerUnit = 1
            upAxis = "Y"
        )

        def Xform "\(names.root)" (
            kind = "component"
        )
        {
            def Mesh "Mesh" (
                prepend apiSchemas = ["MaterialBindingAPI"]
            )
            {
                uniform bool doubleSided = 0
                float3[] extent =\u{20}
        """
    }

    static func binding(_ names: Names) -> String {
        "]\n        rel material:binding = <\(names.materialPath)>\n"
    }

    /// From the subdivision scheme to the end: the materials.
    static func epilogue(_ names: Names, textureName: String?) -> String {
        let path = names.materialPath
        let surface: String
        if let textureName {
            surface = """
                            color3f inputs:diffuseColor.connect = <\(path)/Texture.outputs:rgb>
                            float inputs:metallic = 0
                            float inputs:roughness = 1
                            token outputs:surface
                        }

                        def Shader "Texture"
                        {
                            uniform token info:id = "UsdUVTexture"
                            asset inputs:file = @\(textureName)@
                            float2 inputs:st.connect = <\(path)/STReader.outputs:result>
                            token inputs:sourceColorSpace = "sRGB"
                            token inputs:wrapS = "repeat"
                            token inputs:wrapT = "repeat"
                            float3 outputs:rgb
                        }

                        def Shader "STReader"
                        {
                            uniform token info:id = "UsdPrimvarReader_float2"
                            string inputs:varname = "st"
                            float2 outputs:result
                        }

            """
        } else {
            surface = """
                            color3f inputs:diffuseColor = \(untexturedColor)
                            float inputs:metallic = 0
                            float inputs:roughness = 1
                            token outputs:surface
                        }

            """
        }
        return """
                    uniform token subdivisionScheme = "none"
                }

                def Scope "Materials"
                {
                    def Material "\(names.material)"
                    {
                        token outputs:surface.connect = <\(path)/PreviewSurface.outputs:surface>

                        def Shader "PreviewSurface"
                        {
                            uniform token info:id = "UsdPreviewSurface"

            """ + surface + """
                    }
                }
            }

            """
    }

    /// `[(x,y,z),(x,y,z)]`, compact: in a stored package every byte counts.
    private static func appendVectors(_ vectors: [SIMD3<Float>], places: Int, to usda: inout ByteWriter) {
        usda.append(byte: UInt8(ascii: "["))
        for (position, vector) in vectors.enumerated() {
            usda.append(position == 0 ? "(" : ",(")
            usda.append(vector.x, places: places)
            usda.append(byte: UInt8(ascii: ","))
            usda.append(vector.y, places: places)
            usda.append(byte: UInt8(ascii: ","))
            usda.append(vector.z, places: places)
            usda.append(byte: UInt8(ascii: ")"))
        }
        usda.append(byte: UInt8(ascii: "]"))
    }

    /// A USD prim name: ASCII letters, digits and `_`, not starting with a digit. `text` is first
    /// made a file name (`keramichna-vaza`), so titles in any script give readable names.
    static func identifier(_ text: String) -> String {
        let name = String(ExportFileName.make(from: text).map { $0 == "-" ? "_" : $0 })
        return name.first?.isNumber == true ? "_" + name : name
    }

    /// A USDA string literal: quotes and backslashes escaped, line breaks and tabs as escapes,
    /// other control characters dropped. Other Unicode is written as UTF-8.
    static func quoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F: continue
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }
}
