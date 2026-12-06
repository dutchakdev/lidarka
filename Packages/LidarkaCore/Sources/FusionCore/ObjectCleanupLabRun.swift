import Foundation
import MeshCore

/// One run of the AI cleanup lab (spike S-AI-2), saved inside the scan's raw data so that the
/// developer report carries it and `lidarka-cleanup --lab-run` replays it on Linux
/// (docs/dev/diagnostics.md, «AI cleanup lab»):
///
///     capture/ai-lab/<yyyyMMdd'T'HHmmss'Z'>/
///       run.json    this struct, snake_case keys: options, build, every number shown, per view the
///                   keyframe, instances, labels, skip reasons and projected focus
///       masks.bin   per view in `views` order: the instance labels (masks.width × masks.height bytes,
///                   rows top first, keyframe orientation), then the people channel (same size,
///                   0…255) when `masks.people`; zeros for a view without one (`views[i].people`)
///       mesh.ply    the mesh the cleanup used, binary PLY (positions and triangle order as used)
///
/// Written even when nothing was kept: that is the case to diagnose. No scan name, no pictures.
public struct ObjectCleanupLabRun: Codable, Sendable {
    public static let folder = "ai-lab"
    public static let runFile = "run.json"
    public static let masksFile = "masks.bin"
    public static let meshFile = "mesh.ply"
    public static let formatVersion = 1

    /// The app and device that ran it.
    public struct Build: Codable, Equatable, Sendable {
        public var version: String
        public var build: String
        public var commit: String
        public var device: String
        public var system: String

        public init(version: String, build: String, commit: String, device: String, system: String) {
            self.version = version
            self.build = build
            self.commit = commit
            self.device = device
            self.system = system
        }
    }

    /// The model the lab cleaned: its file inside the scan, pipeline version and size.
    public struct Model: Codable, Equatable, Sendable {
        public var path: String
        public var pipeline: String
        public var triangles: Int
        public var vertices: Int
        public var readSeconds: Double

        public init(path: String, pipeline: String, triangles: Int, vertices: Int, readSeconds: Double) {
            self.path = path
            self.pipeline = pipeline
            self.triangles = triangles
            self.vertices = vertices
            self.readSeconds = readSeconds
        }
    }

    /// `ObjectCleanup.Target` as data: `automatic` (with the given focus or none), `limit_box`
    /// (its centre) or `point` (the tap).
    public struct TargetSpec: Codable, Equatable, Sendable {
        public var kind: String
        public var point: SIMD3<Float>?

        public init(_ target: ObjectCleanup.Target) {
            switch target {
            case .automatic(let focus):
                kind = "automatic"
                point = focus
            case .limitBox(let centre):
                kind = "limit_box"
                point = centre
            case .point(let tap):
                kind = "point"
                point = tap
            }
        }

        public var target: ObjectCleanup.Target? {
            switch kind {
            case "automatic": .automatic(focus: point)
            case "limit_box": point.map { .limitBox(center: $0) }
            case "point": point.map { .point($0) }
            default: nil
            }
        }
    }

    /// How the keyframes reached Vision (`ObjectSegmenter.Options`).
    public struct Segmenter: Codable, Equatable, Sendable {
        public var rotation: String
        public var people: Bool
        public var maxSide: Int

        public init(rotation: String, people: Bool, maxSide: Int) {
            self.rotation = rotation
            self.people = people
            self.maxSide = maxSide
        }
    }

    /// Vision's part: the first instance mask's size (0 when it found nothing anywhere), keyframes
    /// without a salient object, seconds summed over the keyframes.
    public struct Vision: Codable, Equatable, Sendable {
        public var width: Int
        public var height: Int
        public var emptyKeyframes: Int
        public var decodeSeconds: Double
        public var turnSeconds: Double
        public var foregroundSeconds: Double
        public var peopleSeconds: Double

        public init(
            width: Int, height: Int, emptyKeyframes: Int, decodeSeconds: Double, turnSeconds: Double,
            foregroundSeconds: Double, peopleSeconds: Double
        ) {
            self.width = width
            self.height = height
            self.emptyKeyframes = emptyKeyframes
            self.decodeSeconds = decodeSeconds
            self.turnSeconds = turnSeconds
            self.foregroundSeconds = foregroundSeconds
            self.peopleSeconds = peopleSeconds
        }
    }

    public struct Masks: Codable, Equatable, Sendable {
        public var file = ObjectCleanupLabRun.masksFile
        public var width: Int
        public var height: Int
        public var count: Int
        public var people: Bool
        public var layout = "per view: instances (width × height bytes, rows top first), then people (same size) if people"

        public init(width: Int, height: Int, count: Int, people: Bool) {
            self.width = width
            self.height = height
            self.count = count
            self.people = people
        }

        public var bytesPerView: Int { width * height * (people ? 2 : 1) }
    }

    public struct Mesh: Codable, Equatable, Sendable {
        public var file = ObjectCleanupLabRun.meshFile
        public var triangles: Int
        public var vertices: Int

        public init(triangles: Int, vertices: Int) {
            self.triangles = triangles
            self.vertices = vertices
        }
    }

    public struct View: Codable, Equatable, Sendable {
        /// In masks.bin's order.
        public var index: Int
        /// Relative to `capture/`: `images/kf-000001.jpg`.
        public var keyframe: String
        /// How it was turned upright for Vision (`KeyframeOrientation`, EXIF value).
        public var orientation: UInt32
        /// Vision's instance count before resampling.
        public var visionInstances: Int
        /// Whether masks.bin holds its people channel.
        public var people: Bool
        public var diagnosis: ObjectCleanup.ViewDiagnosis?

        public init(index: Int, keyframe: String, orientation: UInt32, visionInstances: Int, people: Bool, diagnosis: ObjectCleanup.ViewDiagnosis?) {
            self.index = index
            self.keyframe = keyframe
            self.orientation = orientation
            self.visionInstances = visionInstances
            self.people = people
            self.diagnosis = diagnosis
        }
    }

    public var format = ObjectCleanupLabRun.formatVersion
    /// UTC, ISO 8601.
    public var created: String
    public var build: Build
    public var model: Model
    public var target: TargetSpec
    public var cleanup: ObjectCleanup.Options
    public var segmenter: Segmenter
    public var maskWidth: Int
    public var maskHeight: Int
    public var maxDisagreement: Float
    /// Keyframes in the capture (views: those decoded and segmented).
    public var keyframes: Int
    public var vision: Vision
    /// The model against the LiDAR (median metres).
    public var depthAgreement: Float?
    public var cleanupSeconds: Double
    public var totalSeconds: Double
    public var masks: Masks
    public var mesh: Mesh
    /// The cleanup's report as the device had it (read leniently: a newer field set still replays).
    public var report: Lenient<ObjectCleanup.Report>
    public var views: [View]
    /// The lab's text, line by line.
    public var lines: [String]
    /// The model version saved (its path in the scan), or nil.
    public var saved: String?
    /// «AI-обробка»'s choice for this scan (`AIProcessingKind`): object or space, the rules' checks
    /// and numbers, and whether the lab's manual choice overrode them. Absent in runs saved before
    /// S-AI-2b; read leniently.
    public var route: Lenient<AIProcessingKind.Decision>?

    public init(
        created: Date, build: Build, model: Model, target: ObjectCleanup.Target, cleanup: ObjectCleanup.Options,
        segmenter: Segmenter, maskWidth: Int, maskHeight: Int, maxDisagreement: Float, keyframes: Int, vision: Vision,
        depthAgreement: Float?, cleanupSeconds: Double, totalSeconds: Double, report: ObjectCleanup.Report?, views: [View],
        lines: [String], saved: String?, route: AIProcessingKind.Decision? = nil
    ) {
        self.route = route.map { Lenient($0) }
        self.created = Self.timestamp(created)
        self.build = build
        self.model = model
        self.target = TargetSpec(target)
        self.cleanup = cleanup
        self.segmenter = segmenter
        self.maskWidth = maskWidth
        self.maskHeight = maskHeight
        self.maxDisagreement = maxDisagreement
        self.keyframes = keyframes
        self.vision = vision
        self.depthAgreement = depthAgreement
        self.cleanupSeconds = cleanupSeconds
        self.totalSeconds = totalSeconds
        masks = Masks(width: maskWidth, height: maskHeight, count: views.count, people: views.contains(where: \.people))
        mesh = Mesh(triangles: model.triangles, vertices: model.vertices)
        self.report = Lenient(report)
        self.views = views
        self.lines = lines
        self.saved = saved
    }

    public enum Failure: Error, Equatable {
        case missing(String)
        case unsupportedFormat(Int)
        case masks
        case mesh
        /// A view's keyframe is not in the capture.
        case keyframe(String)
    }

    // MARK: Files

    /// `20261206T141203Z`: the run's folder name (UTC, sorts by time).
    public static func folderName(for date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d%02d%02dT%02d%02d%02dZ", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> ObjectCleanupLabRun {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try decoder.decode(ObjectCleanupLabRun.self, from: data)
    }

    /// The masks as masks.bin: all of the run's size, people where a view has them.
    public static func encodeMasks(_ masks: [ObjectMask], layout: Masks) -> Data {
        var data = Data(capacity: masks.count * layout.bytesPerView)
        let zeros = [UInt8](repeating: 0, count: layout.width * layout.height)
        for mask in masks {
            let sized = mask.resampled(toWidth: layout.width, height: layout.height)
            data.append(contentsOf: sized.instances)
            if layout.people { data.append(contentsOf: sized.people ?? zeros) }
        }
        return data
    }

    /// masks.bin back as masks, in the views' order; nil when the bytes do not match the layout.
    public static func decodeMasks(_ data: Data, layout: Masks, views: [View]) -> [ObjectMask]? {
        let plane = layout.width * layout.height
        guard plane > 0, views.count == layout.count, data.count == layout.count * layout.bytesPerView else { return nil }
        let bytes = [UInt8](data)
        return views.enumerated().map { index, view in
            let start = index * layout.bytesPerView
            let instances = Array(bytes[start..<(start + plane)])
            let people = layout.people && view.people ? Array(bytes[(start + plane)..<(start + 2 * plane)]) : nil
            return ObjectMask(width: layout.width, height: layout.height, instances: instances, people: people)!
        }
    }

    /// Writes the run into a new folder `captureDirectory/ai-lab/<UTC time>` (a suffix when it
    /// exists): masks.bin, mesh.ply, then run.json, so a run.json means a complete bundle. Returns the folder.
    @discardableResult
    public static func write(
        _ run: ObjectCleanupLabRun, masks: [ObjectMask], mesh: TriangleMesh, captureDirectory: URL, date: Date,
        fileManager: FileManager = .default
    ) throws -> URL {
        let parent = captureDirectory.appendingPathComponent(folder, isDirectory: true)
        let name = folderName(for: date)
        var directory = parent.appendingPathComponent(name, isDirectory: true)
        var suffix = 2
        while fileManager.fileExists(atPath: directory.path) {
            directory = parent.appendingPathComponent("\(name)-\(suffix)", isDirectory: true)
            suffix += 1
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var run = run
        run.masks = Masks(width: run.maskWidth, height: run.maskHeight, count: masks.count, people: run.views.contains(where: \.people))
        run.mesh = Mesh(triangles: mesh.triangleCount, vertices: mesh.vertexCount)
        try encodeMasks(masks, layout: run.masks).write(to: directory.appendingPathComponent(run.masks.file))
        try PLYWriter.binary(mesh, comments: ["Lidarka AI cleanup lab", "units metres, ARKit world axes (Y up)"])
            .write(to: directory.appendingPathComponent(run.mesh.file))
        try run.encoded().write(to: directory.appendingPathComponent(runFile), options: .atomic)
        return directory
    }

    /// A run read back.
    public struct Loaded: Sendable {
        public var run: ObjectCleanupLabRun
        public var masks: [ObjectMask]
        public var mesh: TriangleMesh
    }

    public static func read(_ directory: URL) throws -> Loaded {
        let file = { (name: String) in directory.appendingPathComponent(name) }
        guard let json = try? Data(contentsOf: file(runFile)) else { throw Failure.missing(runFile) }
        let run = try decode(json)
        guard run.format <= formatVersion else { throw Failure.unsupportedFormat(run.format) }
        guard let maskData = try? Data(contentsOf: file(run.masks.file)) else { throw Failure.missing(run.masks.file) }
        guard let masks = decodeMasks(maskData, layout: run.masks, views: run.views) else { throw Failure.masks }
        guard let meshData = try? Data(contentsOf: file(run.mesh.file)) else { throw Failure.missing(run.mesh.file) }
        guard case .mesh(let mesh) = try? PLYReader.read(meshData), mesh.triangleCount == run.mesh.triangles else {
            throw Failure.mesh
        }
        return Loaded(run: run, masks: masks, mesh: mesh)
    }

    /// The run's views again: each saved mask with its keyframe's camera and LiDAR frame from the
    /// capture, matched by the keyframe's name.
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
            guard let keyframe = byName[view.keyframe] else { throw Failure.keyframe(view.keyframe) }
            return ObjectCleanupView(
                cameraToWorld: keyframe.cameraToWorld, intrinsics: keyframe.intrinsics, mask: mask,
                depth: depth ? keyframe.depth : nil)
        }
    }
}

/// A value decoded when it can be, nil otherwise; encoded as the value.
public struct Lenient<Value: Codable & Sendable>: Codable, Sendable {
    public var value: Value?

    public init(_ value: Value?) {
        self.value = value
    }

    public init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        if let value { try container.encode(value) } else { try container.encodeNil() }
    }
}

// MARK: - Options as data

extension ObjectCleanup.Options: Codable {
    enum CodingKeys: String, CodingKey {
        case keepRatio, minObjectVotes, minViews, minViewCosine, depthTolerance, occlusionMargin, borderMargin
        case focusSearchRadius, seedRadius, removePeople, removeSupportPlane, supportTolerance, supportMaxTilt
        case minPieceShare, pieceReach, pieceReachMin, pieceReachMax, pieceFar, pieceFarMin, maxHoleShare, minSubjectShare, seedShare, subjectVisibleShare, subjectInsideShare, maxCandidates
    }

    /// Missing keys keep their defaults: a run saved before an option existed still replays.
    public init(from decoder: any Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, _ value: inout Value) throws {
            if let decoded = try container.decodeIfPresent(Value.self, forKey: key) { value = decoded }
        }
        try read(.keepRatio, &keepRatio)
        try read(.minObjectVotes, &minObjectVotes)
        try read(.minViews, &minViews)
        try read(.minViewCosine, &minViewCosine)
        try read(.depthTolerance, &depthTolerance)
        try read(.occlusionMargin, &occlusionMargin)
        try read(.borderMargin, &borderMargin)
        try read(.focusSearchRadius, &focusSearchRadius)
        try read(.seedRadius, &seedRadius)
        try read(.removePeople, &removePeople)
        try read(.removeSupportPlane, &removeSupportPlane)
        try read(.supportTolerance, &supportTolerance)
        try read(.supportMaxTilt, &supportMaxTilt)
        try read(.minPieceShare, &minPieceShare)
        try read(.pieceReach, &pieceReach)
        try read(.pieceReachMin, &pieceReachMin)
        try read(.pieceReachMax, &pieceReachMax)
        try read(.pieceFar, &pieceFar)
        try read(.pieceFarMin, &pieceFarMin)
        try read(.maxHoleShare, &maxHoleShare)
        try read(.minSubjectShare, &minSubjectShare)
        try read(.seedShare, &seedShare)
        try read(.subjectVisibleShare, &subjectVisibleShare)
        try read(.subjectInsideShare, &subjectInsideShare)
        try read(.maxCandidates, &maxCandidates)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(keepRatio, forKey: .keepRatio)
        try container.encode(minObjectVotes, forKey: .minObjectVotes)
        try container.encode(minViews, forKey: .minViews)
        try container.encode(minViewCosine, forKey: .minViewCosine)
        try container.encode(depthTolerance, forKey: .depthTolerance)
        try container.encode(occlusionMargin, forKey: .occlusionMargin)
        try container.encode(borderMargin, forKey: .borderMargin)
        try container.encode(focusSearchRadius, forKey: .focusSearchRadius)
        try container.encode(seedRadius, forKey: .seedRadius)
        try container.encode(removePeople, forKey: .removePeople)
        try container.encode(removeSupportPlane, forKey: .removeSupportPlane)
        try container.encode(supportTolerance, forKey: .supportTolerance)
        try container.encode(supportMaxTilt, forKey: .supportMaxTilt)
        try container.encode(minPieceShare, forKey: .minPieceShare)
        try container.encode(pieceReach, forKey: .pieceReach)
        try container.encode(pieceReachMin, forKey: .pieceReachMin)
        try container.encode(pieceReachMax, forKey: .pieceReachMax)
        try container.encode(pieceFar, forKey: .pieceFar)
        try container.encode(pieceFarMin, forKey: .pieceFarMin)
        try container.encode(maxHoleShare, forKey: .maxHoleShare)
        try container.encode(minSubjectShare, forKey: .minSubjectShare)
        try container.encode(seedShare, forKey: .seedShare)
        try container.encode(subjectVisibleShare, forKey: .subjectVisibleShare)
        try container.encode(subjectInsideShare, forKey: .subjectInsideShare)
        try container.encode(maxCandidates, forKey: .maxCandidates)
    }
}

// MARK: - The report as text

extension ObjectCleanup.Report {
    /// The cleanup's part of the lab's text, and what `lidarka-cleanup` prints: the target and where
    /// it came from, why keyframes did not vote, the consensus, what was kept, and the outcome.
    public var summaryLines: [String] {
        typealias Reason = ObjectCleanup.SkipReason
        let views = viewsUsed + viewsSkipped
        func point(_ p: SIMD3<Float>?) -> String {
            p.map { String(format: "(%.3f, %.3f, %.3f) m", $0.x, $0.y, $0.z) } ?? "—"
        }
        func reasons(_ counts: ObjectCleanup.SkipCounts, _ list: [Reason]) -> String {
            list.map { "\($0.title) \(counts[$0])" }.joined(separator: " · ")
        }
        let focusReasons: [Reason] = [.noInstance, .noFocus, .focusOutsideImage, .noInstanceNearFocus]
        let seedReasons: [Reason] = [.noInstance, .seedNotSeen, .seedNotLabelled]
        var lines = ["keyframes \(views), \(viewsWithInstances) with an instance"]
        if targetSource == .point {
            lines.append("target: tap at \(point(target))")
            lines.append("votes (tap): views used \(viewsUsed), skipped \(viewsSkipped): \(reasons(skips, seedReasons)); person target \(personViews)")
        } else {
            lines.append("focus: \(focusSource.title) \(point(focus)); found in \(focusViewsUsed) of \(views) keyframes (needs \(subjectViewsNeeded))")
            lines.append("focus skipped \(focusSkips.total): \(reasons(focusSkips, focusReasons))")
            if let consensus {
                var text = "consensus: \(consensus.seedTriangles) seed triangles, \(consensus.candidates) piece(s), \(consensus.qualified) found in ≥ \(subjectViewsNeeded) keyframes"
                if consensus.candidates > 0 {
                    let distance = consensus.distanceToFocus.map { String(format: ", %.2f m from the focus", $0) } ?? ""
                    let what = consensus.accepted ? "subject" : "best"
                    text += "; \(what) in \(String(format: "%.0f", consensus.coverage * 100)) % of keyframes (\(String(format: "%.3f", consensus.area)) m²\(distance))"
                }
                lines.append(text)
            }
            switch targetSource {
            case .consensus:
                lines.append("target: consensus at \(point(target))")
                lines.append("votes (consensus): views used \(viewsUsed), skipped \(viewsSkipped): \(reasons(skips, seedReasons)); person target \(personViews)")
            case .none:
                lines.append("votes: none (no subject)")
            default:
                lines.append("votes (focus): views used \(viewsUsed), skipped \(viewsSkipped); person target \(personViews)")
            }
        }
        lines.append("kept \(keptTriangles) / \(triangles) triangles, \(String(format: "%.3f", keptArea)) m² of \(String(format: "%.3f", keptArea + removedArea)) m²")
        var pieceNotes: [String] = []
        if let far = piecesFar, far > 0 { pieceNotes.append("\(far) far from it") }
        if let near = piecesKeptNear, near > 0 { pieceNotes.append("\(near) near it kept") }
        let notes = pieceNotes.isEmpty ? "" : " (" + pieceNotes.joined(separator: "; ") + ")"
        let size = targetSize.map { String(format: "; object %.2f m across", $0) } ?? ""
        lines.append("support plane \(supportHeight.map { String(format: "%.3f m", $0) } ?? "none") (\(supportRemoved)), pieces −\(piecesRemoved)\(notes), holes +\(holesFilled)\(size)")
        lines.append("outcome: \(outcome.explanation)")
        return lines
    }
}
