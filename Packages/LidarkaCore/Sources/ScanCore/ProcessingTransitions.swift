import Foundation

/// What inspecting a reconstructed model found. Any part may be missing (the file could not be
/// loaded, the archive has no texture); the manifest then leaves that field out.
public struct ProcessedModelMetrics: Equatable, Sendable {
    public var triangles: Int?
    /// The bounding box in metres (x, y, z), as RealityKit loads a USDZ.
    public var extentsMetres: [Double]?
    /// The largest texture side in pixels.
    public var largestTextureSide: Int?
    /// The median |model − LiDAR| in millimetres, when the engine measured it (Quick LiDAR:
    /// agreement with the sensor, not tape-measure accuracy; `ModelEntry.accuracyMillimetres`).
    public var accuracyMillimetres: Double?

    public init(triangles: Int? = nil, extentsMetres: [Double]? = nil, largestTextureSide: Int? = nil, accuracyMillimetres: Double? = nil) {
        self.triangles = triangles
        self.extentsMetres = extentsMetres
        self.largestTextureSide = largestTextureSide
        self.accuracyMillimetres = accuracyMillimetres
    }

    /// Millimetres to one decimal; nil unless three finite, positive extents.
    public var dimensionsMillimetres: Dimensions? {
        guard let extentsMetres, extentsMetres.count == 3,
              extentsMetres.allSatisfy({ $0.isFinite && $0 > 0 })
        else { return nil }
        let mm = extentsMetres.map { ($0 * 10_000).rounded() / 10 }
        return Dimensions(x: mm[0], y: mm[1], z: mm[2])
    }
}

/// What a processing run needs from a scan, read fresh from its bundle just before it starts.
public struct ProcessingJobSpec: Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var mode: CaptureMode
    public var frames: Int
    public var imagesURL: URL
    public var checkpointURL: URL
    /// Relative to the bundle, e.g. `models/on-device.usdz`.
    public var outputPath: String
    public var outputURL: URL
    public var thumbnailURL: URL?
    /// `capture/`: Quick LiDAR keeps its depth and poses in `capture/lidar` (FusionCore's format).
    public var captureURL: URL
    /// What the photos show (`.photos` only).
    public var photoSubject: PhotoSubject?

    /// Object Capture's object masking keeps the object and drops the table; an area, or photos of
    /// a place, have no object to keep (spike S1).
    public var usesObjectMasking: Bool { mode != .area && photoSubject != .place }

    /// Photos of a place: everything they show is wanted, not only what sits in the middle.
    public var ignoresBoundingBox: Bool { mode == .photos && photoSubject == .place }

    /// Ordinary photos of a thing: nobody drew a box round it, as Object Capture does, so it is looked for.
    public var isolatesObject: Bool { mode == .photos && photoSubject != .place }
}

public enum ProcessingError: Error, Equatable, Sendable {
    /// The scan is no longer waiting for processing (its status changed under the queue).
    case notQueued(ScanStatus)
}

extension ModelEntry {
    /// `oc-reduced-ios27`: Object Capture, detail `.reduced`, on iOS 27.
    public static func onDevicePipelineVersion(systemMajorVersion: Int) -> String {
        "oc-reduced-ios\(systemMajorVersion)"
    }

    /// `photos-reduced-ios27`: the person's own photos, detail `.reduced`, on iOS 27.
    public static func photosPipelineVersion(systemMajorVersion: Int) -> String {
        "photos-reduced-ios\(systemMajorVersion)"
    }
}

extension ScanLibrary {
    /// The scans whose manifest says `processing`.
    public static func waitingForProcessing(_ items: [LibraryScan]) -> [WaitingScan] {
        items.filter { $0.manifest.status == .processing }
            .map { WaitingScan(id: $0.id, createdAt: $0.manifest.createdAt) }
    }

    /// Prepares a run: the scan must still be `processing`. The model goes to a new path in
    /// `models/` (`on-device.usdz`, `on-device-2.usdz`…); a file left there by an interrupted run
    /// (it is in no manifest) is deleted first.
    public func prepareProcessing(_ id: UUID, fileManager: FileManager = .default) throws -> ProcessingJobSpec {
        let bundle = try existingBundle(id, fileManager: fileManager)
        let manifest = try bundle.readManifest()
        guard manifest.status == .processing else { throw ProcessingError.notQueued(manifest.status) }
        let path = bundle.newModelPath(quality: .onDevice, fileExtension: "usdz", existing: manifest.models)
        let output = bundle.root.appendingPathComponent(path)
        if fileManager.fileExists(atPath: output.path) {
            try fileManager.removeItem(at: output)
        }
        try fileManager.createDirectory(at: bundle.modelsURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: bundle.checkpointURL, withIntermediateDirectories: true)
        return ProcessingJobSpec(
            id: id, name: manifest.name, mode: manifest.mode,
            frames: Self.frameCount(in: bundle, fileManager: fileManager),
            imagesURL: bundle.imagesURL, checkpointURL: bundle.checkpointURL,
            outputPath: path, outputURL: output,
            thumbnailURL: fileManager.fileExists(atPath: bundle.thumbnailURL.path) ? bundle.thumbnailURL : nil,
            captureURL: bundle.captureURL, photoSubject: manifest.photoSubject)
    }

    /// Success: the model joins the manifest (newest last), `status = .ready`, the failure goes. A
    /// version chosen in the details stops being current: the new reconstruction is shown.
    /// `pipelineVersion` names the engine that made it; nil means Object Capture on this system (for
    /// photos: photogrammetry). A model from photos has no real size yet (`ModelScale.unknown`), unless
    /// the app's camera measured distances with enough of them; `unusedFrames` were turned down.
    @discardableResult
    public func completeProcessing(
        _ id: UUID, modelPath: String, metrics: ProcessedModelMetrics, systemMajorVersion: Int, unusedFrames: Int = 0,
        pipelineVersion: String? = nil, now: Date = Date(), fileManager: FileManager = .default
    ) throws -> ScanManifest {
        try changeQueued(id, fileManager: fileManager) { manifest in
            let isPhotos = manifest.mode == .photos
            let knowsSize = !isPhotos
                || PhotoSet.knowsSize(
                    photos: manifest.capture?.frames ?? 0, withDepth: manifest.photosWithDepth ?? 0, unused: unusedFrames)
            let system = isPhotos
                ? ModelEntry.photosPipelineVersion(systemMajorVersion: systemMajorVersion)
                : ModelEntry.onDevicePipelineVersion(systemMajorVersion: systemMajorVersion)
            manifest.models.append(ModelEntry(
                path: modelPath, quality: .onDevice, pipelineVersion: pipelineVersion ?? system,
                createdAt: now, triangles: metrics.triangles, dimensionsMillimetres: metrics.dimensionsMillimetres,
                accuracyMillimetres: metrics.accuracyMillimetres, textureSize: metrics.largestTextureSide,
                scale: knowsSize ? nil : .unknown))
            manifest.currentModelPath = nil
            manifest.status = .ready
            manifest.failure = nil
        }
    }

    /// Failure: `status = .failed` with the code and the system's message. Raw data stays; a
    /// partial model file of the run is deleted.
    @discardableResult
    public func failProcessing(
        _ id: UUID, code: ProcessingFailureCode, message: String?, partialModelPath: String? = nil,
        now: Date = Date(), fileManager: FileManager = .default
    ) throws -> ScanManifest {
        try changeQueued(id, fileManager: fileManager) { manifest in
            manifest.status = .failed
            manifest.failure = ScanFailure(code: code.rawValue, message: message, at: now)
        } cleanUp: { bundle, manifest in
            Self.removePartialModel(partialModelPath, in: bundle, manifest: manifest, fileManager: fileManager)
        }
    }

    /// «Скасувати»: out of the queue, back to `.ready` when a model file is still there (a
    /// reprocess), else `.captured`. A partial model file of the run is deleted.
    @discardableResult
    public func cancelProcessing(
        _ id: UUID, partialModelPath: String? = nil, fileManager: FileManager = .default
    ) throws -> ScanManifest {
        try changeQueued(id, fileManager: fileManager) { manifest in
            manifest.status = .captured
        } cleanUp: { bundle, manifest in
            Self.removePartialModel(partialModelPath, in: bundle, manifest: manifest, fileManager: fileManager)
            let hasModel = manifest.models.contains { fileManager.fileExists(atPath: bundle.url(of: $0).path) }
            if hasModel {
                manifest.status = .ready
            }
        }
    }

    /// Reads, checks `processing`, changes and writes the manifest.
    private func changeQueued(
        _ id: UUID, fileManager: FileManager,
        change: (inout ScanManifest) -> Void,
        cleanUp: (ScanBundle, inout ScanManifest) -> Void = { _, _ in }
    ) throws -> ScanManifest {
        let bundle = try existingBundle(id, fileManager: fileManager)
        var manifest = try bundle.readManifest()
        guard manifest.status == .processing else { throw ProcessingError.notQueued(manifest.status) }
        change(&manifest)
        cleanUp(bundle, &manifest)
        try bundle.write(manifest)
        return manifest
    }

    /// Deletes a run's model file unless the manifest references it.
    static func removePartialModel(_ path: String?, in bundle: ScanBundle, manifest: ScanManifest, fileManager: FileManager) {
        guard let path, ScanManifest.isSafeRelativePath(path), !manifest.models.contains(where: { $0.path == path }) else { return }
        try? fileManager.removeItem(at: bundle.root.appendingPathComponent(path))
    }
}
