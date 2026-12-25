#if !targetEnvironment(simulator)
import CoreGraphics
import Foundation
import FusionCore
import ImageIO
import LidarkaAI
import MeshCore
import RealityKit
import ScanCore
import simd

/// A thing from ordinary photos (docs/dev/processing.md, «Предмет із фото»).
///
/// The session's own masking gives up on a small thing on a full table: it models the table, and the
/// thing gets crumbs of the triangles. Here the thing is found first, and only it is built:
///
/// 1. **Places.** Where each photo was taken, and the points they share. No masking: the table helps.
/// 2. **The thing.** Vision cuts it out of every photo; `SubjectFinder` turns the cuts into its box. Photos
///    that show it standing differently are left out, and the places found again without them.
/// 3. **The model** in that box: all the triangles and the whole texture are the thing's.
/// 4. **Smooth places.** Where the thing has no texture the model sinks in; `SilhouetteFit` rebuilds the
///    surface from the outlines, and the photos are laid on it again.
struct ObjectPhotosReconstruction {
    enum Outcome {
        case finished(ReconstructionResult)
        /// No thing in the photos to build alone: the plain way does it.
        case noObject(String)
    }

    let request: ReconstructionRequest
    let canceller: PhotogrammetryCanceller
    let events: @Sendable (ReconstructionUpdate) async -> Void

    /// The outlines' pixels for all photos together: some 50 photos at full detail, more of them smaller.
    static let outlinePixels = 50 * 1344 * 1008
    static let largestOutline = 1344
    /// The surface and the texture take so many photos at most, evenly picked: the work grows with their square.
    static let fittedPhotos = 48
    /// The texture is taken from the photos at most this large.
    static let largestPhoto = 4096

    /// A photo with its place among the others.
    private struct Photo {
        var url: URL
        var view: SubjectFinder.View
        /// The photo's brightness at the mask's size.
        var luma: [UInt8]
    }

    /// The part of the run's progress a step fills. A second round takes what the first one left.
    private struct Span {
        var start = 0.0, end = 1.0

        func part(_ from: Double, _ to: Double) -> Span {
            Span(start: start + (end - start) * from, end: start + (end - start) * to)
        }

        func at(_ fraction: Double) -> Double { start + (end - start) * min(max(fraction, 0), 1) }
    }

    /// Our own files beside the session's checkpoint; gone when the run ends, kept when it is paused.
    private var workspace: URL { request.checkpoint.appending(path: "object", directoryHint: .isDirectory) }

    func run() async -> Outcome {
        var outcome = await reconstruct()
        if case .finished(.cancelled) = outcome { return outcome }
        // Whatever went wrong on this way may go well on the plain one; a full disk won't.
        if case .finished(.failed(let kind, let message)) = outcome, kind != .insufficientStorage { outcome = .noObject(message) }
        try? FileManager.default.removeItem(at: workspace)
        return outcome
    }

    private func reconstruct() async -> Outcome {
        let clock = ContinuousClock()
        let started = clock.now
        var span = Span()
        var step = await build(from: request.images, without: [], span: span.part(0, 0.9))
        var leftOut = 0
        if case .strays(let names) = step, let kept = keep(besides: names) {
            leftOut = names.count
            // As much again to do as at the start.
            span = span.part(0.5, 1)
            step = await build(from: kept, without: names, span: span.part(0, 0.9))
        }
        guard case .built(let model) = step else {
            if case .ended(let outcome) = step { return outcome }
            return .noObject("the thing moved")
        }
        await events(.progressInfo(stage: .textures, remaining: nil))
        let fitStarted = clock.now
        var fields: Log.Fields = [
            "photos": .int(model.photos.count), "outlined": .int(model.region.views.count), "left_out": .int(leftOut),
            "supported": .bool(model.region.hasSupport), "session_s": .seconds(AppUptime.seconds(started.duration(to: fitStarted))),
        ]
        do {
            fields["fitted"] = .bool(try await finish(model, span: span.part(0.9, 1), fields: &fields))
        } catch is CancellationError {
            return .finished(.cancelled)
        } catch {
            return .finished(.failed(PhotogrammetryEngine.kind(of: error), message: PhotogrammetryEngine.message(error, context: "finish")))
        }
        // Only now: the photos of a first round came round again, and the plain way counts its own.
        for update in model.unused { await events(update) }
        for _ in 0..<leftOut { await events(.skippedSample) }
        fields["fit_s"] = .seconds(AppUptime.seconds(fitStarted.duration(to: clock.now)))
        Log.processing.notice("object_photos", "", fields)
        return .finished(.completed)
    }

    /// The thing alone, as the session built it.
    private struct Built {
        var model: URL
        var photos: [Photo]
        var region: SubjectFinder.Region
        /// `.invalidSample` and `.skippedSample`, as they came.
        var unused: [ReconstructionUpdate]
    }

    private enum Step {
        case built(Built)
        /// These photos show the thing standing differently, by file name: once more without them.
        case strays(Set<String>)
        case ended(Outcome)
    }

    /// One session: places, the thing, its model. The session's memory goes with the return.
    private func build(from images: URL, without strays: Set<String>, span: Span) async -> Step {
        // A paused run goes on from its checkpoint, which is good for the same photos only.
        let name = strays.isEmpty ? "session" : "session-" + PhotoSet.fingerprint(of: strays)
        let folder = workspace.appending(path: name, directoryHint: .isDirectory)
        // One of another choice is of no use any more, and large.
        for other in (try? FileManager.default.contentsOfDirectory(atPath: workspace.path)) ?? []
        where !strays.isEmpty && other.hasPrefix("session-") && other != name {
            try? FileManager.default.removeItem(at: workspace.appending(path: other))
        }
        let session: PhotogrammetrySession
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var configuration = PhotogrammetrySession.Configuration()
            configuration.checkpointDirectory = folder
            configuration.isObjectMaskingEnabled = false
            // A thing of one colour has little to match by.
            configuration.featureSensitivity = .high
            session = try PhotogrammetrySession(input: images, configuration: configuration)
        } catch {
            return .ended(.finished(.failed(PhotogrammetryEngine.kind(of: error), message: PhotogrammetryEngine.message(error, context: "init"))))
        }
        canceller.use(session)
        defer { canceller.use(nil) }
        var outputs = session.outputs.makeAsyncIterator()
        var found = Found()
        if let end = await run([.poses, .pointCloud], on: session, &outputs, span.part(0, 0.5), &found) { return .ended(.finished(end)) }
        guard let poses = found.poses else { return .ended(.noObject("no poses")) }

        var photos: [Photo] = []
        let placed = poses.posesBySample.sorted { $0.key < $1.key }
        let side = Self.outlineSide(photos: placed.count)
        for (index, (id, pose)) in placed.enumerated() {
            if Task.isCancelled { return .ended(.finished(.cancelled)) }
            if let url = poses.urlsBySample[id], let photo = autoreleasepool(invoking: { Self.photo(url, pose, side: side) }) {
                photos.append(photo)
            }
            await events(.progress(span.part(0.5, 0.55).at(Double(index + 1) / Double(placed.count))))
        }
        let region: SubjectFinder.Region
        switch SubjectFinder.locate(photos.map(\.view), cloud: found.cloud) {
        case .success(let result): region = result
        case .failure(let failure): return .ended(.noObject(String(describing: failure)))
        }
        if strays.isEmpty, !region.strays.isEmpty { return .strays(Set(region.strays.map { photos[$0].url.lastPathComponent })) }

        let model = workspace.appending(path: "model.usdz")
        try? FileManager.default.removeItem(at: model)
        let request = PhotogrammetrySession.Request.modelFile(url: model, detail: .reduced, geometry: Self.geometry(region))
        let unused = found.unused
        if let end = await run([request], on: session, &outputs, span.part(0.55, 1), &found) { return .ended(.finished(end)) }
        return .built(Built(model: model, photos: photos, region: region, unused: unused))
    }

    // MARK: The session

    private struct Found {
        var poses: PhotogrammetrySession.Poses?
        var cloud: [SIMD3<Float>] = []
        /// `.invalidSample` and `.skippedSample`, as they came.
        var unused: [ReconstructionUpdate] = []
    }

    /// Runs the requests on the session to their end; not nil when the run ends there.
    private func run(
        _ requests: [PhotogrammetrySession.Request], on session: PhotogrammetrySession,
        _ outputs: inout PhotogrammetrySession.Outputs.AsyncIterator, _ span: Span, _ found: inout Found
    ) async -> ReconstructionResult? {
        if Task.isCancelled { return .cancelled }
        do {
            try session.process(requests: requests)
        } catch {
            return .failed(PhotogrammetryEngine.kind(of: error), message: PhotogrammetryEngine.message(error, context: "process(requests:)"))
        }
        do {
            while let output = try await outputs.next() {
                if Task.isCancelled { session.cancel() }
                switch output {
                case .inputComplete:
                    await events(.inputComplete)
                case .requestProgress(let request, let fraction):
                    // The points are quick once the places are found.
                    let done = switch request {
                    case .poses: 0.95 * fraction
                    case .pointCloud: 0.95 + 0.05 * fraction
                    default: fraction
                    }
                    await events(.progress(span.at(done)))
                case .requestProgressInfo(_, let info):
                    // The time left is the request's, not the run's: the pace tells that one.
                    let stage = info.processingStage.flatMap { ReconstructionStage(sessionStage: PhotogrammetryEngine.stageName($0)) }
                    // «Saving» comes after our own steps.
                    if let stage { await events(.progressInfo(stage: min(stage, .textures), remaining: nil)) }
                case .invalidSample:
                    found.unused.append(.invalidSample)
                case .skippedSample:
                    found.unused.append(.skippedSample)
                case .automaticDownsampling:
                    await events(.automaticDownsampling)
                case .stitchingIncomplete:
                    await events(.stitchingIncomplete)
                case .requestComplete(_, let result):
                    switch result {
                    case .poses(let poses): found.poses = poses
                    case .pointCloud(let cloud): found.cloud = cloud.points.map(\.position)
                    default: break
                    }
                case .requestError(let request, let error):
                    // Without the points the box is only less tight.
                    if case .pointCloud = request { continue }
                    return .failed(PhotogrammetryEngine.kind(of: error), message: PhotogrammetryEngine.message(error, context: "requestError"))
                case .processingComplete:
                    return nil
                case .processingCancelled:
                    return .cancelled
                @unknown default:
                    continue
                }
            }
            return Task.isCancelled ? .cancelled : .failed(.other, message: "the output stream ended")
        } catch {
            return Task.isCancelled
                ? .cancelled : .failed(PhotogrammetryEngine.kind(of: error), message: PhotogrammetryEngine.message(error, context: "outputs"))
        }
    }

    /// The box for the session, and the model's space: upright, standing on y = 0.
    private static func geometry(_ region: SubjectFinder.Region) -> PhotogrammetrySession.Request.Geometry {
        let toWorld = region.worldToUpright.inverse
        let turn = simd_quatf(float3x3(toWorld.columns.0, toWorld.columns.1, toWorld.columns.2))
        let center = turn.inverse.act(region.center)
        let box = OrientedBoundingBox(orientation: turn, boundingBox: BoundingBox(min: center - region.size / 2, max: center + region.size / 2))
        return PhotogrammetrySession.Request.Geometry(
            orientedBounds: box, transform: Transform(scale: .one, rotation: turn.inverse, translation: region.worldToUpright.translation))
    }

    // MARK: The photos

    static func outlineSide(photos: Int) -> Int {
        let share = (Double(outlinePixels) / Double(max(photos, 1)) / (1344 * 1008)).squareRoot()
        return min(largestOutline, Int(Double(largestOutline) * share))
    }

    /// The thing's cut and the brightness of a photo, as its file holds it (the session's places are for
    /// that, not for the picture turned upright). nil when it can't be read.
    private static func photo(_ url: URL, _ pose: PhotogrammetrySession.Pose, side: Int) -> Photo? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              let matrix = pose.intrinsics, let image = KeyframePictures.decode(url, maxSide: side)
        else { return nil }
        let turn = (properties[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        guard let mask = try? ObjectSegmenter(options: .init(people: false)).segment(
                image, orientation: turn.keyframe, maskWidth: image.width, maskHeight: image.height).mask,
              let luma = luma(of: image)
        else { return nil }
        let axes = float3x3(pose.rotation)
        let place = RigidTransform(columns: (axes.columns.0, axes.columns.1, axes.columns.2), translation: pose.translation)
        let camera = CameraIntrinsics(
            fx: matrix[0][0], fy: matrix[1][1], cx: matrix[2][0], cy: matrix[2][1], width: width, height: height)
        return Photo(url: url, view: SubjectFinder.View(cameraToWorld: place, intrinsics: camera, mask: mask), luma: luma)
    }

    private static func luma(of image: CGImage) -> [UInt8]? {
        var values = [UInt8](repeating: 0, count: image.width * image.height)
        let isDrawn = values.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return isDrawn ? values : nil
    }

    /// A folder with the photos but for the named ones. Links, not copies: photos are large.
    private func keep(besides strays: Set<String>) -> URL? {
        let folder = workspace.appending(path: "photos", directoryHint: .isDirectory)
        let files = FileManager.default
        do {
            try? files.removeItem(at: folder)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in try files.contentsOfDirectory(at: request.images, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            where !strays.contains(file.lastPathComponent) {
                try files.linkItem(at: file, to: folder.appending(path: file.lastPathComponent))
            }
            return folder
        } catch {
            Log.processing.error("object_photos_links", error: error)
            return nil
        }
    }

    // MARK: The surface

    /// Writes the model at the request's output: the session's own, or the one fitted to the outlines.
    private func finish(_ built: Built, span: Span, fields: inout Log.Fields) async throws -> Bool {
        if let data = try await fitted(built, span: span, fields: &fields) {
            try data.write(to: request.output, options: .atomic)
            return true
        }
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: request.output)
        try FileManager.default.moveItem(at: built.model, to: request.output)
        return false
    }

    /// The model rebuilt from the outlines, as USDZ; nil when the session's is as good.
    private func fitted(_ built: Built, span: Span, fields: inout Log.Fields) async throws -> Data? {
        guard let mesh = try? ModelIOLoader.load(built.model) else { return nil }
        let region = built.region
        var views: [SilhouetteFit.View] = [], sources: [Photo] = []
        let count = min(region.views.count, Self.fittedPhotos)
        for index in (0..<count).map({ region.views[$0 * region.views.count / count] }) {
            let photo = built.photos[index]
            guard let inside = SubjectFinder.outline(of: region.center, in: photo.view),
                  let view = SilhouetteFit.View(
                    cameraToModel: region.worldToUpright.composed(with: photo.view.cameraToWorld),
                    intrinsics: photo.view.intrinsics.scaled(toWidth: photo.view.mask.width, height: photo.view.mask.height),
                    inside: inside, luma: photo.luma)
            else { continue }
            views.append(view)
            sources.append(photo)
        }
        guard let fit = SilhouetteFit.fit(
            mesh, to: views, options: .init(isStanding: region.hasSupport), isCancelled: { Task.isCancelled })
        else { return nil }
        fields.merge([
            "fit_before": .double(Double(fit.report.before)), "fit_after": .double(Double(fit.report.after)),
            "plain_share": .double(Double(fit.report.plain)),
        ]) { _, new in new }
        await events(.progress(span.at(0.5)))

        let used = fit.report.views
        let size = fit.mesh.bounds.map { max($0.size.x, $0.size.y, $0.size.z) } ?? 0
        let options = SilhouetteFit.textureOptions(size: size)
        let keyframes = used.map { SilhouetteFit.keyframe(views[$0], of: fit.mesh, photo: sources[$0].view.intrinsics) }
        var plan = TextureAtlas.plan(fit.mesh, keyframes: keyframes, options: options)
        var atlas = TextureAtlas.emptyAtlas(for: plan, options: options)
        for (step, index) in plan.usedKeyframes.enumerated() {
            try Task.checkCancellation()
            autoreleasepool {
                let photo = sources[used[index]]
                guard let image = KeyframePictures.decode(photo.url, maxSide: Self.largestPhoto).flatMap(ImageCoding.rgba) else { return }
                TextureAtlas.bake(&plan, keyframe: index, image: image, fullWidth: photo.view.intrinsics.width, into: &atlas)
            }
            await events(.progress(span.part(0.5, 0.9).at(Double(step + 1) / Double(plan.usedKeyframes.count))))
        }
        TextureAtlas.harmonize(&plan, atlas: &atlas)
        TextureAtlas.fill(&plan, atlas: &atlas)
        try Task.checkCancellation()
        // Without its texture the model would be worse than the session's.
        guard !plan.usedKeyframes.isEmpty, let image = ImageCoding.cgImage(atlas),
              let encoded = ImageCoding.encode(image, as: .jpeg, quality: 0.9)
        else { return nil }
        var model = plan.mesh
        model.material = MeshMaterial(
            name: "scan",
            baseColorTexture: try MeshTexture(data: encoded, format: .jpeg, pixelWidth: atlas.width, pixelHeight: atlas.height))
        return try USDZWriter.archive(model, name: request.name ?? "scan", baseName: "scan")
    }
}

/// Cancels whichever session runs, from the cancellation handler, which may run on any thread.
final class PhotogrammetryCanceller: @unchecked Sendable {
    private let lock = NSLock()
    private var session: PhotogrammetrySession?
    private var isCancelled = false

    func use(_ session: PhotogrammetrySession?) {
        let isLate = lock.withLock {
            self.session = session
            return isCancelled
        }
        if isLate { session?.cancel() }
    }

    func cancel() {
        let session = lock.withLock {
            isCancelled = true
            return self.session
        }
        session?.cancel()
    }
}

private extension CGImagePropertyOrientation {
    /// The turn alone; Vision doesn't mind a mirrored picture.
    var keyframe: KeyframeOrientation {
        switch self {
        case .up, .upMirrored: .up
        case .down, .downMirrored: .down
        case .left, .leftMirrored: .left
        case .right, .rightMirrored: .right
        }
    }
}
#endif
