import Foundation

/// Writes a 3MF package (3MF Core Specification 1.x): an OPC ZIP of
///
///     [Content_Types].xml   rels and model content types
///     _rels/.rels           the start-part relationship to /3D/3dmodel.model
///     3D/3dmodel.model      <model unit="…">: one object (vertices + triangles) and one build item
///
/// 3MF carries its unit in the `unit` attribute; its build volume is Z up (`ExportFormat.threeMF`
/// forces Z in `ExportOptions.resolved(for:)`). Core 3MF has no colour or texture, so neither is
/// written. Triangles that reference one vertex twice are dropped: the spec forbids them.
public enum ThreeMFWriter {
    public static let modelPath = "3D/3dmodel.model"
    public static let contentTypesPath = "[Content_Types].xml"
    public static let relationshipsPath = "_rels/.rels"
    public static let coreNamespace = "http://schemas.microsoft.com/3dmanufacturing/core/2015/02"

    /// `mesh` is already in `unit` (see `ExportTransform`); `title` goes to the Title metadata.
    public static func archive(_ mesh: TriangleMesh, unit: ExportUnit, title: String) throws -> Data {
        try ZipArchive.stored([
            ExportFile(name: contentTypesPath, data: Data(contentTypes.utf8)),
            ExportFile(name: relationshipsPath, data: Data(relationships.utf8)),
            ExportFile(name: modelPath, data: try model(mesh, unit: unit, title: title)),
        ])
    }

    static let contentTypes = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
         <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
         <Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>
        </Types>

        """

    static let relationships = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
         <Relationship Target="/\(modelPath)" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>
        </Relationships>

        """

    /// The model part. Vertex and triangle elements are one per line without indentation: in a
    /// stored ZIP every byte counts.
    static func model(_ mesh: TriangleMesh, unit: ExportUnit, title: String) throws -> Data {
        var triangles: [Int] = []
        triangles.reserveCapacity(mesh.triangleCount)
        for triangle in 0..<mesh.triangleCount {
            let a = mesh.indices[triangle * 3], b = mesh.indices[triangle * 3 + 1], c = mesh.indices[triangle * 3 + 2]
            if a != b, b != c, a != c { triangles.append(triangle) }
        }
        guard !triangles.isEmpty else { throw ExportError.emptyMesh }

        let places = unit.decimalPlaces
        var xml = ByteWriter(capacity: mesh.vertexCount * 50 + triangles.count * 45 + 1024)
        xml.append("""
            <?xml version="1.0" encoding="UTF-8"?>
            <model unit="\(unit.threeMFName)" xml:lang="en-US" xmlns="\(coreNamespace)">
             <metadata name="Title">\(xmlEscaped(title))</metadata>
             <metadata name="Application">Lidarka</metadata>
             <resources>
              <object id="1" type="model" name="\(xmlEscaped(title))">
               <mesh>
                <vertices>

            """)
        for position in mesh.positions {
            xml.append("<vertex x=\"")
            xml.append(position.x, places: places)
            xml.append("\" y=\"")
            xml.append(position.y, places: places)
            xml.append("\" z=\"")
            xml.append(position.z, places: places)
            xml.append("\"/>\n")
        }
        xml.append("    </vertices>\n    <triangles>\n")
        for triangle in triangles {
            xml.append("<triangle v1=\"")
            xml.append(decimal: mesh.indices[triangle * 3])
            xml.append("\" v2=\"")
            xml.append(decimal: mesh.indices[triangle * 3 + 1])
            xml.append("\" v3=\"")
            xml.append(decimal: mesh.indices[triangle * 3 + 2])
            xml.append("\"/>\n")
        }
        xml.append("""
                </triangles>
               </mesh>
              </object>
             </resources>
             <build>
              <item objectid="1"/>
             </build>
            </model>

            """)
        return xml.data
    }
}
