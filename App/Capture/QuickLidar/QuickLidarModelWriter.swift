import CoreGraphics
import Foundation
import FusionCore
import ImageIO
import MeshCore
import ScanCore
import UniformTypeIdentifiers

/// Quick LiDAR's model file from fused voxels and the capture's keyframes: FusionCore's surface,
/// cleanup and texture plan, then the pixels (ImageIO) and MeshCore's USDZ. The live capture's
/// finalize (S12 «Стоп») and the reprocess (`LidarReplayEngine`) both end here.
enum QuickLidarModelWriter {
    enum Failure: Error, Equatable {
        /// No surface: nothing was fused, or everything was debris.
        case nothingFused
        case unwritable(String)
    }

    /// What the finalize measured, for the logs, the manifest and the S2 protocol.
    struct Report: Sendable {
        var metrics: ProcessedModelMetrics
        var geometry: QuickLidarReconstruction.GeometryReport
        var keyframes = 0
        var unseenTriangles = 0
        var seconds: Double = 0
        /// Seconds per step: `geometry`, `plan`, `bake`, `encode`, `write` (the flight recorder's `ql_finalize`).
        var stageSeconds: [String: Double] = [:]

        /// The mirror filter's fields of `ql_finalize` and `lidar_replay_finalize`: mirrors found,
        /// their reflections' triangles removed (before simplification), its seconds (in `geometry_s`).
        var mirrorFields: Log.Fields {
            [
                "mirrors": .int(geometry.mirrors.mirrors.count), "mirror_removed_tri": .int(geometry.mirrors.removedTriangles),
                "mirror_s": .seconds(geometry.mirrorSeconds),
            ]
        }
    }

    /// Writes `output` (USDZ). `progress` gets 0…1; `isCancelled` is polled between steps.
    static func write(
        field: VoxelField, capture: URL, detail: QuickLidarDetail, name: String, to output: URL,
        progress: (Double) -> Void = { _ in }, isCancelled: () -> Bool = { false }
    ) throws -> Report {
        let clock = ContinuousClock()
        let started = clock.now
        var stageStart = started
        var stageSeconds: [String: Double] = [:]
        func endStage(_ name: String) {
            let now = clock.now
            let elapsed = now - stageStart
            stageSeconds[name] = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
            stageStart = now
        }
        progress(0.02)
        // The recorded camera poses: the mirror filter tells a mirror from a doorway by them.
        let reader = try? LidarCaptureReader(captureDirectory: capture)
        let (geometry, geometryReport) = QuickLidarReconstruction.geometry(
            from: field, options: .for(detail), cameras: reader?.cameraPoses ?? [])
        endStage("geometry")
        guard geometry.triangleCount > 0 else { throw Failure.nothingFused }
        if isCancelled() { throw CancellationError() }
        progress(0.35)

        var mesh = geometry
        var report = Report(metrics: ProcessedModelMetrics(), geometry: geometryReport)
        let keyframes = Self.keyframes(from: reader)
        report.keyframes = keyframes.count
        if !keyframes.isEmpty {
            let options = TextureAtlas.Options(atlasSize: QuickLidarPolicy.atlasSize(detail))
            let plan = TextureAtlas.plan(geometry, keyframes: keyframes.map(\.keyframe), options: options)
            report.unseenTriangles = plan.unseenTriangles
            endStage("plan")
            if isCancelled() { throw CancellationError() }
            progress(0.6)
            var atlas = TextureAtlas.emptyAtlas(for: plan, options: options)
            let used = plan.usedKeyframes
            for (step, index) in used.enumerated() {
                if isCancelled() { throw CancellationError() }
                let keyframe = keyframes[index]
                if let image = decodeKeyframe(keyframe.image, maxPixelSide: QuickLidarPolicy.keyframeDecodeSize(detail)) {
                    TextureAtlas.bake(plan, keyframe: index, image: image, fullWidth: keyframe.keyframe.intrinsics.width, into: &atlas)
                }
                progress(0.6 + 0.25 * Double(step + 1) / Double(max(used.count, 1)))
            }
            mesh = plan.mesh
            endStage("bake")
            if let image = ImageCoding.cgImage(atlas), let data = ImageCoding.encode(image, as: .jpeg, quality: 0.85),
               let texture = try? MeshTexture(data: data, format: .jpeg, pixelWidth: atlas.width, pixelHeight: atlas.height) {
                mesh.material = MeshMaterial(name: "scan", baseColorTexture: texture)
                report.metrics.largestTextureSide = max(atlas.width, atlas.height)
            }
            endStage("encode")
        }
        progress(0.88)
        if isCancelled() { throw CancellationError() }
        let data: Data
        do {
            data = try USDZWriter.archive(mesh, name: name, baseName: "scan")
            try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: output, options: .atomic)
        } catch {
            throw Failure.unwritable(String(describing: error))
        }
        endStage("write")
        report.stageSeconds = stageSeconds
        report.metrics.triangles = mesh.triangleCount
        if let size = mesh.bounds?.size {
            report.metrics.extentsMetres = [Double(size.x), Double(size.y), Double(size.z)]
        }
        let elapsed = clock.now - started
        report.seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
        progress(1)
        return report
    }

    /// The capture's texture keyframes, at most `QuickLidarPolicy.maxTextureKeyframes`, evenly spread.
    static func keyframes(from reader: LidarCaptureReader?) -> [(keyframe: TextureKeyframe, image: URL)] {
        guard let all = try? reader?.textureKeyframes(), !all.isEmpty
        else { return [] }
        let limit = QuickLidarPolicy.maxTextureKeyframes
        guard all.count > limit else { return all }
        return (0..<limit).map { all[$0 * all.count / limit] }
    }

    /// A keyframe as the camera took it (sensor orientation, no EXIF rotation), at most `maxPixelSide`.
    static func decodeKeyframe(_ url: URL, maxPixelSide: Int) -> RGBAImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: false,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return ImageCoding.rgba(image)
    }

    /// The library card's picture of a capture: the fourth keyframe (as Object Capture's), turned
    /// the way its pose says the device was held (`KeyframeOrientation`). False without keyframes.
    @discardableResult
    static func writeThumbnail(capture: URL, to destination: URL) -> Bool {
        let keyframes = (try? LidarCaptureReader(captureDirectory: capture))?.keyframeImages ?? []
        guard let index = CaptureFrames.thumbnailIndex(frameCount: keyframes.count) else { return false }
        let orientation = KeyframeOrientation.thumbnail(poses: keyframes.map(\.cameraToWorld), index: index)
        return writeThumbnail(from: keyframes[index].image, to: destination, orientation: CGImagePropertyOrientation(orientation))
    }

    /// The library card's picture from a keyframe, turned upright (keyframes keep the sensor's
    /// landscape orientation, which the intrinsics describe).
    @discardableResult
    static func writeThumbnail(from keyframe: URL, to destination: URL, orientation: CGImagePropertyOrientation, maxPixelSide: Int = 512) -> Bool {
        guard let source = CGImageSourceCreateWithURL(keyframe as CFURL, nil) else { return false }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: false,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let upright = rotated(image, orientation),
              let data = ImageCoding.encode(upright, as: .jpeg, quality: 0.8)
        else { return false }
        return (try? data.write(to: destination, options: .atomic)) != nil
    }

    /// `image` drawn the way EXIF `orientation` says it should be seen (up, right, down, left).
    static func rotated(_ image: CGImage, _ orientation: CGImagePropertyOrientation) -> CGImage? {
        let w = image.width, h = image.height
        let quarter: Int
        switch orientation {
        case .right, .rightMirrored: quarter = 1
        case .down, .downMirrored: quarter = 2
        case .left, .leftMirrored: quarter = 3
        default: return image
        }
        let (outW, outH) = quarter == 2 ? (w, h) : (h, w)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.translateBy(x: CGFloat(outW) / 2, y: CGFloat(outH) / 2)
        // EXIF "right": the picture's top is the image's left edge; a quarter turn clockwise makes it upright.
        context.rotate(by: -CGFloat(quarter) * .pi / 2)
        context.draw(image, in: CGRect(x: -CGFloat(w) / 2, y: -CGFloat(h) / 2, width: CGFloat(w), height: CGFloat(h)))
        return context.makeImage()
    }
}

extension CGImagePropertyOrientation {
    /// The same EXIF orientation.
    init(_ orientation: KeyframeOrientation) {
        self = CGImagePropertyOrientation(rawValue: orientation.rawValue) ?? .up
    }
}
