import Foundation

/// One file an export produces: a bare file name (no folders) and its bytes. Multi-file formats
/// (OBJ + MTL + texture) return several, referencing each other by these relative names, so they
/// must be written side by side (or zipped together with `ZipArchive.stored`).
public struct ExportFile: Equatable, Sendable {
    public var name: String
    public var data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }
}

public enum ExportError: Error, Equatable {
    /// No triangles (or, for a point cloud, no points): formats like GLB and 3MF cannot hold that.
    case emptyMesh
    /// The format holds only meshes, and a point cloud was given (e.g. STL).
    case formatNeedsMesh(ExportFormat)
    /// MeshCore has no writer for the format. Every format has one now (USDZ since `USDZWriter`);
    /// kept so callers that handle it keep compiling.
    case noPortableWriter(ExportFormat)
    /// A GLB, a ZIP entry or a whole ZIP would pass 4 GiB (their 32-bit size fields; ZIP64 is not
    /// written), or a ZIP would have more than 65 535 entries.
    case fileTooLarge
}
