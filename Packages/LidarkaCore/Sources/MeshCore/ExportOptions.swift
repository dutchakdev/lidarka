/// Length units of an export. The raw values are the app's `units` setting (`mm`, `cm`, `m`, `in`).
public enum ExportUnit: String, CaseIterable, Codable, Sendable {
    case millimeters = "mm"
    case centimeters = "cm"
    case meters = "m"
    case inches = "in"

    /// Multiply meters by this to get the unit.
    public var scaleFromMeters: Float {
        switch self {
        case .millimeters: 1000
        case .centimeters: 100
        case .meters: 1
        case .inches: 1 / 0.0254
        }
    }

    /// The 3MF `unit` attribute value.
    public var threeMFName: String {
        switch self {
        case .millimeters: "millimeter"
        case .centimeters: "centimeter"
        case .meters: "meter"
        case .inches: "inch"
        }
    }

    /// Decimals text formats write: about 1 µm resolution, far below LiDAR noise.
    var decimalPlaces: Int {
        switch self {
        case .millimeters: 3
        case .centimeters: 4
        case .meters: 6
        case .inches: 5
        }
    }
}

/// The axis that points up in the exported file. Captures are Y up (ARKit, USD, glTF); slicers,
/// Blender and CAD expect Z up.
public enum UpAxis: String, CaseIterable, Codable, Sendable {
    case y
    case z
}

/// The texture resolution the user asked for: a request the Apple layer applies (it decodes and
/// downsizes the image before export; MeshCore never touches pixels).
public enum TextureSize: String, CaseIterable, Codable, Sendable {
    case oneK = "1k"
    case twoK = "2k"
    case fourK = "4k"
    case original

    /// The longest side, or nil for the original.
    public var maxPixelSide: Int? {
        switch self {
        case .oneK: 1024
        case .twoK: 2048
        case .fourK: 4096
        case .original: nil
        }
    }

    /// The pixel size to resize a `width` × `height` texture to: the aspect ratio is kept and the
    /// image is never enlarged.
    public func targetPixelSize(width: Int, height: Int) -> (width: Int, height: Int) {
        guard let limit = maxPixelSide, max(width, height) > limit else { return (width, height) }
        let ratio = Double(limit) / Double(max(width, height))
        return (max(1, Int((Double(width) * ratio).rounded())), max(1, Int((Double(height) * ratio).rounded())))
    }
}

/// What the export sheet's «Розширено» section sets (S20): units, up axis, centring, texture size
/// and the detail slider.
public struct ExportOptions: Equatable, Codable, Sendable {
    public var unit: ExportUnit
    public var upAxis: UpAxis
    /// Move the bounding box's centre to the origin.
    public var centerAtOrigin: Bool
    public var textureSize: TextureSize
    /// The detail slider: simplify to about this many triangles before writing; nil keeps all.
    public var targetTriangleCount: Int?

    public init(
        unit: ExportUnit = .meters,
        upAxis: UpAxis = .y,
        centerAtOrigin: Bool = true,
        textureSize: TextureSize = .original,
        targetTriangleCount: Int? = nil
    ) {
        self.unit = unit
        self.upAxis = upAxis
        self.centerAtOrigin = centerAtOrigin
        self.textureSize = textureSize
        self.targetTriangleCount = targetTriangleCount
    }

    /// The options with the format's fixed values applied: GLB and USDZ are meters and Y up, 3MF
    /// is Z up. The UI shows these values and disables their controls.
    public func resolved(for format: ExportFormat) -> ExportOptions {
        var options = self
        if let unit = format.fixedUnit { options.unit = unit }
        if let axis = format.fixedUpAxis { options.upAxis = axis }
        return options
    }

    /// The transform for a model with these `bounds` (in meters, Y up).
    public func transform(for bounds: BoundingBox?) -> ExportTransform {
        ExportTransform(
            translation: centerAtOrigin ? -(bounds?.center ?? .zero) : .zero,
            upAxis: upAxis,
            scale: unit.scaleFromMeters)
    }
}

/// Maps capture space (meters, Y up, right-handed) to file space: translate, then turn to the up
/// axis, then scale to the unit.
///
/// Y up → Z up is a +90° rotation about X, (x, y, z) → (x, −z, y): the old up (+Y) becomes +Z and
/// the old front (+Z, towards the viewer) becomes −Y, Blender's front. A rotation keeps
/// handedness, so triangle winding and normals stay valid without flipping anything.
public struct ExportTransform: Equatable, Sendable {
    public var translation: SIMD3<Float>
    public var upAxis: UpAxis
    public var scale: Float

    public init(translation: SIMD3<Float> = .zero, upAxis: UpAxis = .y, scale: Float = 1) {
        self.translation = translation
        self.upAxis = upAxis
        self.scale = scale
    }

    public var isIdentity: Bool { translation == .zero && upAxis == .y && scale == 1 }

    public func point(_ point: SIMD3<Float>) -> SIMD3<Float> {
        rotated(point + translation) * scale
    }

    public func normal(_ normal: SIMD3<Float>) -> SIMD3<Float> {
        rotated(normal)
    }

    public func apply(to mesh: TriangleMesh) -> TriangleMesh {
        guard !isIdentity else { return mesh }
        return TriangleMesh(
            unchecked: mesh.positions.map(point), indices: mesh.indices,
            normals: mesh.normals?.map(normal), uvs: mesh.uvs, material: mesh.material)
    }

    public func apply(to cloud: PointCloud) -> PointCloud {
        guard !isIdentity else { return cloud }
        return PointCloud(unchecked: cloud.positions.map(point), colors: cloud.colors, normals: cloud.normals?.map(normal))
    }

    /// The bounds of the transformed box (exact: the transform is axis-aligned).
    public func apply(to box: BoundingBox) -> BoundingBox {
        let a = point(box.min)
        let b = point(box.max)
        return BoundingBox(min: pointwiseMin(a, b), max: pointwiseMax(a, b))
    }

    private func rotated(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        switch upAxis {
        case .y: vector
        case .z: SIMD3(vector.x, -vector.z, vector.y)
        }
    }
}
