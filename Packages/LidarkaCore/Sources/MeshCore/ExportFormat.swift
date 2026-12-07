/// The export formats, in the order of the format chips on the export sheet (S20).
public enum ExportFormat: String, CaseIterable, Codable, Sendable {
    case usdz
    case glb
    case obj
    case stl
    case threeMF = "3mf"
    case ply

    public var fileExtension: String { rawValue }

    /// The chip label.
    public var displayName: String {
        switch self {
        case .threeMF: "3MF"
        default: rawValue.uppercased()
        }
    }

    /// The Uniform Type Identifier of the main file. USDZ, OBJ, STL and PLY are system-declared
    /// types (checked by TypeIdentifierTests on Apple platforms). GLB and 3MF are not, so the app
    /// declares them as imported types (UTImportedTypeDeclarations) with these identifiers; GLB's
    /// is the one already found on macOS.
    public var typeIdentifier: String {
        switch self {
        case .usdz: "com.pixar.universal-scene-description-mobile"
        case .glb: "org.khronos.glb"
        case .obj: "public.geometry-definition-format"
        case .stl: "public.standard-tesselated-geometry-format"
        case .threeMF: "org.3mf.3mf"
        case .ply: "public.polygon-file-format"
        }
    }

    /// The registered media type of the main file.
    public var mimeType: String {
        switch self {
        case .usdz: "model/vnd.usdz+zip"
        case .glb: "model/gltf-binary"
        case .obj: "model/obj"
        case .stl: "model/stl"
        case .threeMF: "model/3mf"
        case .ply: "application/octet-stream"
        }
    }

    /// True for formats that hold only triangle meshes. Point clouds export to PLY only: the
    /// sheet shows «STL недоступний для хмари точок» and similar for the rest.
    public var requiresMesh: Bool { self != .ply }

    /// OBJ is several files (OBJ + MTL + texture) when the mesh has a material.
    public var isMultiFile: Bool { self == .obj }

    /// Formats that carry the base-colour texture (the texture size control applies to them).
    public var carriesTexture: Bool {
        switch self {
        case .usdz, .glb, .obj: true
        case .stl, .threeMF, .ply: false
        }
    }

    /// STL and 3MF: geometry for slicers. The «3D-друк» preset closes the model before writing
    /// them (`PrintRepair`).
    public var isForPrinting: Bool { self == .stl || self == .threeMF }

    /// True for every format: USDZ too (`USDZWriter`, a USDA layer in a 64-byte-aligned ZIP).
    public var hasPortableWriter: Bool { true }

    /// The unit the format fixes, or nil when the user chooses. glTF is meters by specification;
    /// USDZ stays meters so AR Quick Look shows the model 1:1.
    public var fixedUnit: ExportUnit? {
        switch self {
        case .glb, .usdz: .meters
        case .obj, .stl, .threeMF, .ply: nil
        }
    }

    /// The up axis the format fixes, or nil when the user chooses. glTF and AR are Y up; a 3MF
    /// build volume is Z up.
    public var fixedUpAxis: UpAxis? {
        switch self {
        case .glb, .usdz: .y
        case .threeMF: .z
        case .obj, .stl, .ply: nil
        }
    }
}

/// The preset cards of the export sheet (S20). The raw values are stored in the app's
/// `export.preset` setting.
public enum ExportPreset: String, CaseIterable, Codable, Sendable {
    /// «3D-друк» — 3MF · STL, millimeters, Z up.
    case print3D = "print"
    /// «AR і сайти» — USDZ + GLB, meters, Y up.
    case arWeb = "ar-web"
    /// «Гра, 3D-редактор» — GLB · OBJ + textures, meters, Y up.
    case gameEditor = "game"
    /// «Хмара точок» — PLY.
    case pointCloud = "point-cloud"
    /// «Сирі дані» — frames + poses (COLMAP, Nerfstudio). Not a model export: no formats here.
    case rawData = "raw"

    /// The formats the card names, the first being the default selection.
    public var formats: [ExportFormat] {
        switch self {
        case .print3D: [.threeMF, .stl]
        case .arWeb: [.usdz, .glb]
        case .gameEditor: [.glb, .obj]
        case .pointCloud: [.ply]
        case .rawData: []
        }
    }

    /// The preset closes the model (cuts, small holes, winding) on the export copy before writing
    /// its print formats: `PrintRepair`, docs/dev/export-formats.md «Друк».
    public var closesMeshForPrinting: Bool { self == .print3D }

    /// The options the card starts with (the user can change them in «Розширено»).
    public var defaultOptions: ExportOptions {
        switch self {
        case .print3D: ExportOptions(unit: .millimeters, upAxis: .z, centerAtOrigin: true, textureSize: .original)
        case .arWeb: ExportOptions(unit: .meters, upAxis: .y, centerAtOrigin: true, textureSize: .twoK)
        case .gameEditor: ExportOptions(unit: .meters, upAxis: .y, centerAtOrigin: true, textureSize: .fourK)
        case .pointCloud: ExportOptions(unit: .meters, upAxis: .z, centerAtOrigin: true, textureSize: .original)
        case .rawData: ExportOptions()
        }
    }
}
