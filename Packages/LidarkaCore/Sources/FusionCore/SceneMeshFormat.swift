import Foundation
import MeshCore

/// ARKit's scene-reconstruction classes (`ARMeshClassification`, same raw values): Apple's on-device
/// model labels every face of its mesh with one of these (spike S-AI-3).
public enum SurfaceClass: UInt8, Codable, CaseIterable, Sendable {
    case none = 0, wall, floor, ceiling, table, seat, window, door

    /// The room's shell: what the space cleanup flattens.
    public var isStructure: Bool { self == .wall || self == .floor || self == .ceiling }

    public var name: String {
        switch self {
        case .none: "none"
        case .wall: "wall"
        case .floor: "floor"
        case .ceiling: "ceiling"
        case .table: "table"
        case .seat: "seat"
        case .window: "window"
        case .door: "door"
        }
    }
}

/// ARKit's classified mesh as Quick LiDAR records it at «Стоп» (internal builds, S-AI-3): every mesh
/// anchor's geometry in its own frame, its transform, a class per face. Anchors ARKit removed during
/// the capture keep their last geometry (`retired`): their area may be covered again by others.
public struct ClassifiedSceneMesh: Equatable, Sendable {
    public struct Anchor: Equatable, Sendable {
        /// ARKit's anchor identifier (a UUID string).
        public var identifier: String
        /// Anchor → world (ARKit world: Y up, metres).
        public var transform: RigidTransform
        /// In the anchor's frame.
        public var vertices: [SIMD3<Float>]
        /// Three per face.
        public var faces: [UInt32]
        /// One per face (`SurfaceClass` raw values), empty when ARKit gave none.
        public var classes: [UInt8]
        public var retired: Bool

        public init(identifier: String, transform: RigidTransform, vertices: [SIMD3<Float>], faces: [UInt32], classes: [UInt8], retired: Bool = false) {
            self.identifier = identifier
            self.transform = transform
            self.vertices = vertices
            self.faces = faces
            self.classes = classes
            self.retired = retired
        }

        public var faceCount: Int { faces.count / 3 }
    }

    public var anchors: [Anchor]
    /// ARKit's clock at the snapshot (seconds), when known.
    public var time: Double?

    public init(anchors: [Anchor], time: Double? = nil) {
        self.anchors = anchors
        self.time = time
    }

    public var faceCount: Int { anchors.reduce(0) { $0 + $1.faceCount } }
    public var vertexCount: Int { anchors.reduce(0) { $0 + $1.vertices.count } }

    /// Every face in world coordinates with its class (`.none` where ARKit gave no class or an
    /// unknown value). Faces with an index out of range are skipped.
    public func worldFaces() -> [(a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>, surface: SurfaceClass)] {
        var result: [(a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>, surface: SurfaceClass)] = []
        result.reserveCapacity(faceCount)
        for anchor in anchors {
            let world = anchor.vertices.map { anchor.transform.apply($0) }
            for f in 0..<anchor.faceCount {
                let i0 = Int(anchor.faces[3 * f]), i1 = Int(anchor.faces[3 * f + 1]), i2 = Int(anchor.faces[3 * f + 2])
                guard i0 < world.count, i1 < world.count, i2 < world.count else { continue }
                let surface = f < anchor.classes.count ? SurfaceClass(rawValue: anchor.classes[f]) ?? .none : .none
                result.append((world[i0], world[i1], world[i2], surface))
            }
        }
        return result
    }

    /// Area per class, square metres.
    public func areaByClass() -> [SurfaceClass: Float] {
        var areas: [SurfaceClass: Float] = [:]
        for face in worldFaces() { areas[face.surface, default: 0] += length(cross(face.b - face.a, face.c - face.a)) / 2 }
        return areas
    }
}

/// `capture/lidar/scene-mesh.json` and `scene-mesh.bin`: the classified mesh's files (docs/dev/quick-lidar.md).
///
///     scene-mesh.json   format_version, time, classes (the names by raw value), bytes, and per anchor:
///                       id, transform (16 numbers, column-major), vertex_count, face_count, classified,
///                       retired, offset (into scene-mesh.bin)
///     scene-mesh.bin    per anchor at its offset: vertices (vertex_count × 3 Float32 LE, anchor frame),
///                       faces (face_count × 3 UInt32 LE), classes (face_count × UInt8, when classified)
///
/// The binary file is written first, the index last: an index means a complete pair.
public enum SceneMeshFormat {
    public static let version = 1
    public static let indexFile = "scene-mesh.json"
    public static let dataFile = "scene-mesh.bin"

    struct Index: Codable {
        struct Anchor: Codable {
            var id: String
            var transform: [Float]
            var vertexCount: Int
            var faceCount: Int
            var classified: Bool
            var retired: Bool
            var offset: Int
        }

        var formatVersion: Int
        var time: Double?
        var classes: [String]
        var bytes: Int
        var anchors: [Anchor]
    }

    public enum ReadError: Error, Equatable {
        case unsupportedVersion(Int)
        case corrupt
    }

    /// Whether the capture has a classified mesh.
    public static func exists(captureDirectory: URL) -> Bool {
        FileManager.default.fileExists(atPath: indexURL(captureDirectory).path)
    }

    static func indexURL(_ capture: URL) -> URL {
        capture.appendingPathComponent(LidarCaptureFormat.folder, isDirectory: true).appendingPathComponent(indexFile)
    }

    static func dataURL(_ capture: URL) -> URL {
        capture.appendingPathComponent(LidarCaptureFormat.folder, isDirectory: true).appendingPathComponent(dataFile)
    }

    /// Writes both files into `capture/lidar/`; returns their size in bytes.
    @discardableResult
    public static func write(_ mesh: ClassifiedSceneMesh, captureDirectory: URL, fileManager: FileManager = .default) throws -> Int {
        try fileManager.createDirectory(
            at: captureDirectory.appendingPathComponent(LidarCaptureFormat.folder, isDirectory: true), withIntermediateDirectories: true)
        var data: [UInt8] = []
        data.reserveCapacity(mesh.anchors.reduce(0) { $0 + $1.vertices.count * 12 + $1.faceCount * 13 })
        var anchors: [Index.Anchor] = []
        for anchor in mesh.anchors {
            let classified = anchor.classes.count == anchor.faceCount && anchor.faceCount > 0
            anchors.append(.init(
                id: anchor.identifier, transform: anchor.transform.columnMajor, vertexCount: anchor.vertices.count,
                faceCount: anchor.faceCount, classified: classified, retired: anchor.retired, offset: data.count))
            for vertex in anchor.vertices {
                appendLittleEndian(vertex.x.bitPattern, to: &data)
                appendLittleEndian(vertex.y.bitPattern, to: &data)
                appendLittleEndian(vertex.z.bitPattern, to: &data)
            }
            for index in anchor.faces.prefix(anchor.faceCount * 3) { appendLittleEndian(index, to: &data) }
            if classified { data.append(contentsOf: anchor.classes) }
        }
        try Data(data).write(to: dataURL(captureDirectory), options: .atomic)
        let index = Index(
            formatVersion: version, time: mesh.time, classes: SurfaceClass.allCases.map(\.name), bytes: data.count, anchors: anchors)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let json = try encoder.encode(index)
        try json.write(to: indexURL(captureDirectory), options: .atomic)
        return data.count + json.count
    }

    /// The capture's classified mesh, nil when it has none.
    public static func read(captureDirectory: URL) throws -> ClassifiedSceneMesh? {
        guard let json = try? Data(contentsOf: indexURL(captureDirectory)) else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let index = try? decoder.decode(Index.self, from: json) else { throw ReadError.corrupt }
        guard index.formatVersion <= version else { throw ReadError.unsupportedVersion(index.formatVersion) }
        guard let data = try? Data(contentsOf: dataURL(captureDirectory)), data.count >= index.bytes else { throw ReadError.corrupt }
        let bytes = [UInt8](data)
        var anchors: [ClassifiedSceneMesh.Anchor] = []
        for entry in index.anchors {
            guard let transform = RigidTransform(columnMajor: entry.transform), entry.vertexCount >= 0, entry.faceCount >= 0, entry.offset >= 0
            else { throw ReadError.corrupt }
            let size = entry.vertexCount * 12 + entry.faceCount * 12 + (entry.classified ? entry.faceCount : 0)
            guard entry.offset + size <= bytes.count else { throw ReadError.corrupt }
            var cursor = entry.offset
            var vertices: [SIMD3<Float>] = []
            vertices.reserveCapacity(entry.vertexCount)
            for _ in 0..<entry.vertexCount {
                let x = Float(bitPattern: readLittleEndian(bytes, cursor))
                let y = Float(bitPattern: readLittleEndian(bytes, cursor + 4))
                let z = Float(bitPattern: readLittleEndian(bytes, cursor + 8))
                guard x.isFinite, y.isFinite, z.isFinite else { throw ReadError.corrupt }
                vertices.append(SIMD3(x, y, z))
                cursor += 12
            }
            var faces: [UInt32] = []
            faces.reserveCapacity(entry.faceCount * 3)
            for _ in 0..<(entry.faceCount * 3) {
                let value = readLittleEndian(bytes, cursor)
                guard Int(value) < entry.vertexCount else { throw ReadError.corrupt }
                faces.append(value)
                cursor += 4
            }
            let classes = entry.classified ? Array(bytes[cursor..<(cursor + entry.faceCount)]) : []
            anchors.append(.init(identifier: entry.id, transform: transform, vertices: vertices, faces: faces, classes: classes, retired: entry.retired))
        }
        return ClassifiedSceneMesh(anchors: anchors, time: index.time)
    }

    @inline(__always)
    static func appendLittleEndian(_ value: UInt32, to data: inout [UInt8]) {
        data.append(UInt8(truncatingIfNeeded: value))
        data.append(UInt8(truncatingIfNeeded: value >> 8))
        data.append(UInt8(truncatingIfNeeded: value >> 16))
        data.append(UInt8(truncatingIfNeeded: value >> 24))
    }

    @inline(__always)
    static func readLittleEndian(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
    }
}
