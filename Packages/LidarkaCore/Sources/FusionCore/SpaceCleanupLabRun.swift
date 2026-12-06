import Foundation
import MeshCore

/// One run of the AI space lab (spike S-AI-3), saved inside the scan's raw data next to the object
/// lab's runs, so that the developer report carries it and `lidarka-cleanup --lab-run` replays it on
/// Linux (docs/dev/diagnostics.md, «AI space lab»):
///
///     capture/ai-lab/<yyyyMMdd'T'HHmmss'Z'>-space/
///       run.json    this struct, snake_case keys, `"tool": "space"`: options, build, the labels'
///                   source, every number shown, per view the keyframe and its person pixels
///       people.bin  per view in `views` order: the person segmentation (masks.width × masks.height
///                   bytes, 0…255, rows top first, keyframe orientation); zeros for a view without one
///       mesh.ply    the mesh the cleanup used, binary PLY (positions and triangle order as used)
///
/// ARKit's classified mesh is not copied: it is the capture's own `lidar/scene-mesh.*`.
public struct SpaceCleanupLabRun: Codable, Sendable {
    public static let tool = "space"
    public static let folderSuffix = "-space"
    public static let runFile = "run.json"
    public static let peopleFile = "people.bin"
    public static let meshFile = "mesh.ply"
    public static let formatVersion = 1

    public struct Masks: Codable, Equatable, Sendable {
        public var file = SpaceCleanupLabRun.peopleFile
        public var width: Int
        public var height: Int
        public var count: Int
        public var layout = "per view: people (width × height bytes, 0…255, rows top first, keyframe orientation)"

        public init(width: Int, height: Int, count: Int) {
            self.width = width
            self.height = height
            self.count = count
        }

        public var bytesPerView: Int { width * height }
    }

    public struct View: Codable, Equatable, Sendable {
        /// In people.bin's order.
        public var index: Int
        /// Relative to `capture/`: `images/kf-000001.jpg`.
        public var keyframe: String
        /// How it was turned upright for Vision (`KeyframeOrientation`, EXIF value).
        public var orientation: UInt32
        /// Whether people.bin holds a segmentation for it (Vision may fail on a keyframe).
        public var people: Bool
        /// Pixels Vision called a person (≥ 128 of 255).
        public var personPixels: Int

        public init(index: Int, keyframe: String, orientation: UInt32, people: Bool, personPixels: Int) {
            self.index = index
            self.keyframe = keyframe
            self.orientation = orientation
            self.people = people
            self.personPixels = personPixels
        }
    }

    /// Where the structure's labels came from: `arkit` (the capture's classified mesh) or `none`, and
    /// what the capture had.
    public struct Labels: Codable, Equatable, Sendable {
        public var source: String
        public var sceneMesh: Bool
        public var anchors: Int
        public var faces: Int
        public var readSeconds: Double

        public init(source: SpaceCleanup.LabelSource, sceneMesh: ClassifiedSceneMesh?, readSeconds: Double) {
            self.source = source.rawValue
            self.sceneMesh = sceneMesh != nil
            anchors = sceneMesh?.anchors.count ?? 0
            faces = sceneMesh?.faceCount ?? 0
            self.readSeconds = readSeconds
        }
    }

    /// Vision's part, seconds summed over the keyframes.
    public struct Vision: Codable, Equatable, Sendable {
        public var request: String
        public var keyframesWithPeople: Int
        public var failedKeyframes: Int
        public var decodeSeconds: Double
        public var peopleSeconds: Double

        public init(request: String, keyframesWithPeople: Int, failedKeyframes: Int, decodeSeconds: Double, peopleSeconds: Double) {
            self.request = request
            self.keyframesWithPeople = keyframesWithPeople
            self.failedKeyframes = failedKeyframes
            self.decodeSeconds = decodeSeconds
            self.peopleSeconds = peopleSeconds
        }
    }

    public var tool = SpaceCleanupLabRun.tool
    public var format = SpaceCleanupLabRun.formatVersion
    /// UTC, ISO 8601.
    public var created: String
    public var build: ObjectCleanupLabRun.Build
    public var model: ObjectCleanupLabRun.Model
    public var cleanup: SpaceCleanup.Options
    public var labels: Labels
    public var vision: Vision
    /// Keyframes in the capture (views: those decoded and segmented).
    public var keyframes: Int
    /// The model against the LiDAR (median metres).
    public var depthAgreement: Float?
    public var cleanupSeconds: Double
    public var totalSeconds: Double
    public var masks: Masks
    public var mesh: ObjectCleanupLabRun.Mesh
    /// The cleanup's report as the device had it (read leniently: a newer field set still replays).
    public var report: Lenient<SpaceCleanup.Report>
    public var views: [View]
    /// The lab's text, line by line.
    public var lines: [String]
    /// The model version saved (its path in the scan), or nil.
    public var saved: String?

    public init(
        created: Date, build: ObjectCleanupLabRun.Build, model: ObjectCleanupLabRun.Model, cleanup: SpaceCleanup.Options,
        labels: Labels, vision: Vision, maskWidth: Int, maskHeight: Int, keyframes: Int, depthAgreement: Float?,
        cleanupSeconds: Double, totalSeconds: Double, report: SpaceCleanup.Report?, views: [View], lines: [String], saved: String?
    ) {
        self.created = ObjectCleanupLabRun.timestamp(created)
        self.build = build
        self.model = model
        self.cleanup = cleanup
        self.labels = labels
        self.vision = vision
        self.keyframes = keyframes
        self.depthAgreement = depthAgreement
        self.cleanupSeconds = cleanupSeconds
        self.totalSeconds = totalSeconds
        masks = Masks(width: maskWidth, height: maskHeight, count: views.count)
        mesh = ObjectCleanupLabRun.Mesh(triangles: model.triangles, vertices: model.vertices)
        self.report = Lenient(report)
        self.views = views
        self.lines = lines
        self.saved = saved
    }

    // MARK: Files

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> SpaceCleanupLabRun {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try decoder.decode(SpaceCleanupLabRun.self, from: data)
    }

    /// Whether the folder holds a space lab run (its run.json says `"tool": "space"`).
    public static func isSpaceRun(_ directory: URL) -> Bool {
        struct Peek: Decodable { var tool: String? }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(runFile)),
              let peek = try? JSONDecoder().decode(Peek.self, from: data) else { return false }
        return peek.tool == tool
    }

    /// The people channels as people.bin (resampled to the run's size; zeros without one).
    public static func encodePeople(_ masks: [ObjectMask], layout: Masks) -> Data {
        var data = Data(capacity: masks.count * layout.bytesPerView)
        let zeros = [UInt8](repeating: 0, count: layout.bytesPerView)
        for mask in masks {
            data.append(contentsOf: mask.resampled(toWidth: layout.width, height: layout.height).people ?? zeros)
        }
        return data
    }

    /// people.bin back as masks (no instances), in the views' order; nil when the bytes do not match.
    public static func decodePeople(_ data: Data, layout: Masks, views: [View]) -> [ObjectMask]? {
        let plane = layout.bytesPerView
        guard plane > 0, views.count == layout.count, data.count == layout.count * plane else { return nil }
        let bytes = [UInt8](data)
        let empty = [UInt8](repeating: 0, count: plane)
        return views.enumerated().map { index, view in
            let people = view.people ? Array(bytes[(index * plane)..<((index + 1) * plane)]) : nil
            return ObjectMask(width: layout.width, height: layout.height, instances: empty, people: people)!
        }
    }

    /// Writes the run into a new folder `captureDirectory/ai-lab/<UTC time>-space` (a further suffix
    /// when it exists): people.bin, mesh.ply, then run.json, so a run.json means a complete bundle.
    @discardableResult
    public static func write(
        _ run: SpaceCleanupLabRun, masks: [ObjectMask], mesh: TriangleMesh, captureDirectory: URL, date: Date,
        fileManager: FileManager = .default
    ) throws -> URL {
        let parent = captureDirectory.appendingPathComponent(ObjectCleanupLabRun.folder, isDirectory: true)
        let name = ObjectCleanupLabRun.folderName(for: date) + folderSuffix
        var directory = parent.appendingPathComponent(name, isDirectory: true)
        var suffix = 2
        while fileManager.fileExists(atPath: directory.path) {
            directory = parent.appendingPathComponent("\(name)-\(suffix)", isDirectory: true)
            suffix += 1
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var run = run
        run.masks = Masks(width: run.masks.width, height: run.masks.height, count: masks.count)
        run.mesh = ObjectCleanupLabRun.Mesh(triangles: mesh.triangleCount, vertices: mesh.vertexCount)
        try encodePeople(masks, layout: run.masks).write(to: directory.appendingPathComponent(run.masks.file))
        try PLYWriter.binary(mesh, comments: ["Lidarka AI space lab", "units metres, ARKit world axes (Y up)"])
            .write(to: directory.appendingPathComponent(run.mesh.file))
        try run.encoded().write(to: directory.appendingPathComponent(runFile), options: .atomic)
        return directory
    }

    public struct Loaded: Sendable {
        public var run: SpaceCleanupLabRun
        public var masks: [ObjectMask]
        public var mesh: TriangleMesh
    }

    public static func read(_ directory: URL) throws -> Loaded {
        let file = { (name: String) in directory.appendingPathComponent(name) }
        guard let json = try? Data(contentsOf: file(runFile)) else { throw ObjectCleanupLabRun.Failure.missing(runFile) }
        let run = try decode(json)
        guard run.format <= formatVersion else { throw ObjectCleanupLabRun.Failure.unsupportedFormat(run.format) }
        guard let data = try? Data(contentsOf: file(run.masks.file)) else { throw ObjectCleanupLabRun.Failure.missing(run.masks.file) }
        guard let masks = decodePeople(data, layout: run.masks, views: run.views) else { throw ObjectCleanupLabRun.Failure.masks }
        guard let meshData = try? Data(contentsOf: file(run.mesh.file)) else { throw ObjectCleanupLabRun.Failure.missing(run.mesh.file) }
        guard case .mesh(let mesh) = try? PLYReader.read(meshData), mesh.triangleCount == run.mesh.triangles else {
            throw ObjectCleanupLabRun.Failure.mesh
        }
        return Loaded(run: run, masks: masks, mesh: mesh)
    }

    /// The run's views again: each saved person mask with its keyframe's camera and LiDAR frame from
    /// the capture, matched by the keyframe's name.
    public static func views(of loaded: Loaded, capture: LidarCaptureReader, depth: Bool = true) throws -> [ObjectCleanupView] {
        let prefix = capture.captureDirectory.standardizedFileURL.path
        var byName: [String: TextureKeyframe] = [:]
        for (keyframe, image) in try capture.textureKeyframes() {
            var path = image.standardizedFileURL.path
            if path.hasPrefix(prefix) { path = String(path.dropFirst(prefix.count)) }
            while path.hasPrefix("/") { path.removeFirst() }
            byName[path] = keyframe
        }
        return try zip(loaded.run.views, loaded.masks).map { view, mask in
            guard let keyframe = byName[view.keyframe] else { throw ObjectCleanupLabRun.Failure.keyframe(view.keyframe) }
            return ObjectCleanupView(
                cameraToWorld: keyframe.cameraToWorld, intrinsics: keyframe.intrinsics, mask: mask,
                depth: depth ? keyframe.depth : nil)
        }
    }
}

// MARK: - The report as text

extension SpaceCleanup.Report {
    /// The cleanup's part of the space lab's text, and what `lidarka-cleanup` prints: where the labels
    /// came from, the planes and how flat they got, what went and why, the holes, the outcome.
    public var summaryLines: [String] {
        func area(_ value: Float) -> String { String(format: "%.2f m²", value) }
        func millimetres(_ value: Float) -> String { String(format: "%.1f mm", value * 1000) }
        var lines: [String] = []
        if let labels, labelSource == .arkit {
            let classes = labels.area.filter { $0.key != "unlabelled" && $0.value >= 0.05 }.sorted { $0.value > $1.value }
                .map { "\($0.key) \(area($0.value))" }.joined(separator: ", ")
            lines.append("labels: ARKit, \(labels.anchors) anchors (\(labels.retiredAnchors) retired), \(labels.faces) faces → \(String(format: "%.0f", labels.coverage * 100)) % of the area (\(classes))")
        } else {
            lines.append("labels: none (geometry only: no ARKit mesh in the capture)")
        }
        let kinds = SpaceCleanup.PlaneKind.allCases.map { kind in "\(kind.rawValue) \(planes.filter { $0.kind == kind }.count)" }
        let before = planes.isEmpty ? 0 : (planes.map { $0.rmsBefore * $0.rmsBefore * Float($0.vertices) }.reduce(0, +) / Float(max(1, planes.map(\.vertices).reduce(0, +)))).squareRoot()
        let after = planes.isEmpty ? 0 : (planes.map { $0.rmsAfter * $0.rmsAfter * Float($0.vertices) }.reduce(0, +) / Float(max(1, planes.map(\.vertices).reduce(0, +)))).squareRoot()
        let relief = planes.map(\.reliefRegions).reduce(0, +)
        let reliefArea = planes.map(\.reliefArea).reduce(0, +)
        lines.append("planes: \(planes.count) (\(kinds.joined(separator: ", "))), \(area(planes.map(\.area).reduce(0, +))); tolerance \(millimetres(snapTolerance))")
        lines.append("flattened \(snappedVertices) vertices (\(cornerVertices) on corners, \(easedVertices) eased), max move \(millimetres(maxMove)); RMS to the planes \(millimetres(before)) → \(millimetres(after)); relief kept: \(relief) regions, \(area(reliefArea))")
        for plane in planes.sorted(by: { $0.area > $1.area }) {
            let n = plane.normal
            lines.append(String(
                format: "  %@ (%.2f, %.2f, %.2f) at %.3f m: %.2f m², RMS %.1f → %.1f mm, %.0f %% within τ, relief %d (%.2f m²)",
                plane.kind.rawValue, n.x, n.y, n.z, plane.offset, plane.area, plane.rmsBefore * 1000, plane.rmsAfter * 1000,
                plane.withinTolerance * 100, plane.reliefRegions, plane.reliefArea))
        }
        lines.append("keyframes \(views): \(viewsWithPeopleChannel) segmented, \(viewsWithPeople) with a person, \(viewsWithDepth) with LiDAR")
        lines.append("people −\(personTriangles) (\(area(personArea))), gone since −\(transientTriangles) (\(area(transientArea))), unseen next to them −\(grownTriangles); on the structure, kept: \(protectedTriangles); small person spots kept: \(personSpeckleTriangles)")
        let skips = holeSkips.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        lines.append("holes: \(loops) loops, \(holesFilled) filled (+\(holeTriangles) triangles, \(area(holeArea)))\(skips.isEmpty ? "" : "; not filled: \(skips)")")
        lines.append("floaters −\(floaters) (\(floaterTriangles) triangles, \(area(floaterArea)))")
        lines.append("kept \(keptTriangles) / \(triangles) triangles (−\(area(removedArea))), +\(addedTriangles) filled; structure \(String(format: "%.0f", structureShare * 100)) % of \(area(totalArea))")
        lines.append(String(
            format: "time: labels %.2f s, planes %.2f s, votes %.2f s, flatten %.2f s, floaters %.2f s, holes %.2f s, total %.2f s",
            labelsSeconds, planesSeconds, votesSeconds, flattenSeconds, floatersSeconds, holesSeconds, totalSeconds))
        lines.append("outcome: \(outcome.explanation)")
        return lines
    }
}
