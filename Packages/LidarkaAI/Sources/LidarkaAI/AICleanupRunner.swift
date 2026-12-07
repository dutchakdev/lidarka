import CoreGraphics
import Foundation
import FusionCore
import ImageIO
import MeshCore
import UniformTypeIdentifiers

/// «AI-обробка» (AI cleanup, docs/dev/ai-cleanup.md): the one action on a Quick LiDAR scan. Vision
/// looks at every keyframe once (`ObjectCleanupRunner`), the route (`AIProcessingKind`) says whether
/// the scan is of an object or of a space, and then:
///
/// - **object** («Вирізати предмет»): the object's triangles, from the run already made;
/// - **space** («Очистити простір»): `SpaceCleanupRunner` with the person masks the first pass made
///   (Vision does not run twice).
///
/// The new model's texture keeps only what its own triangles show (`CutOutTexture`): a cut-out
/// carries no pixel of the room, a cleaned space none of the people taken out. A texture that can't
/// be read is dropped rather than kept whole.
///
/// Synchronous and slow: call it off the main actor, inside a task. A cancel stops it at the next
/// keyframe or step with `CancellationError`. The model must be the scan's own (the capture's axes).
public enum AICleanupRunner {
    public enum Stage: Equatable, Sendable {
        /// Vision on the keyframes.
        case looking(done: Int, total: Int)
        /// The cleanup on the model, the route known.
        case cleaning(AIProcessingKind)
        /// The new model's texture.
        case texture
    }

    public struct Options: Sendable {
        public var object: ObjectCleanupRunner.Options
        public var space: SpaceCleanupRunner.Options
        public var texture: CutOutTexture.Options
        /// JPEG quality of a rebuilt JPEG texture.
        public var jpegQuality: Double

        public init(
            object: ObjectCleanupRunner.Options = .init(), space: SpaceCleanupRunner.Options = .init(),
            texture: CutOutTexture.Options = .init(), jpegQuality: Double = 0.9
        ) {
            self.object = object
            self.space = space
            self.texture = texture
            self.jpegQuality = jpegQuality
        }
    }

    /// What became of the texture.
    public enum Texture: Equatable, Sendable {
        /// The model has none.
        case untextured
        /// Rebuilt from the kept triangles: the source's size and the new one, texels kept.
        case rebuilt(from: Int, to: Int, keptTexels: Int, blankedTexels: Int)
        /// It could not be read or written, so the new model has none.
        case dropped
    }

    public struct Outcome: Sendable {
        public var summary: AICleanupSummary
        /// The new model version, nil when the run changed nothing (`summary.savesModel` is false).
        public var mesh: TriangleMesh?
        public var texture: Texture
        public var object: ObjectCleanupRunner.Outcome
        public var space: SpaceCleanupRunner.Outcome?
        /// Seconds: the space pass (0 for an object), the texture.
        public var spaceSeconds: Double
        public var textureSeconds: Double
    }

    public static func run(
        captureDirectory: URL, mesh: TriangleMesh, options: Options = Options(), progress: (@Sendable (Stage) -> Void)? = nil
    ) throws -> Outcome {
        let clock = ContinuousClock()
        let object = try ObjectCleanupRunner.run(captureDirectory: captureDirectory, mesh: mesh, options: options.object) { done, total in
            progress?(.looking(done: done, total: total))
        }
        try Task.checkCancellation()
        progress?(.cleaning(object.route.kind))

        var summary: AICleanupSummary
        var cleaned: TriangleMesh?
        var space: SpaceCleanupRunner.Outcome?
        var spaceSeconds = 0.0
        switch object.route.kind {
        case .object:
            summary = AICleanupSummary(object: object.result.report)
            if summary.savesModel { cleaned = object.result.mesh }
        case .space:
            let start = clock.now
            var masks: [String: ObjectMask] = [:]
            for keyframe in object.segmented where masks[keyframe.image] == nil { masks[keyframe.image] = keyframe.mask }
            let outcome = try SpaceCleanupRunner.run(
                captureDirectory: captureDirectory, mesh: mesh, options: options.space, people: .given(masks), checksAgreement: false)
            space = outcome
            spaceSeconds = ObjectSegmenter.seconds(start.duration(to: clock.now))
            summary = AICleanupSummary(space: outcome.result.report)
            if summary.savesModel { cleaned = outcome.result.mesh }
        }
        try Task.checkCancellation()

        var texture = Texture.untextured
        let start = clock.now
        if let model = cleaned {
            progress?(.texture)
            let (kept, note) = keepingOnlyItsOwnTexture(model, options: options)
            cleaned = kept
            texture = note
        }
        return Outcome(
            summary: summary, mesh: cleaned, texture: texture, object: object, space: space, spaceSeconds: spaceSeconds,
            textureSeconds: ObjectSegmenter.seconds(start.duration(to: clock.now)))
    }

    /// The mesh with a texture that holds what its triangles read and nothing else (`CutOutTexture`).
    public static func keepingOnlyItsOwnTexture(_ mesh: TriangleMesh, options: Options = Options()) -> (TriangleMesh, Texture) {
        guard var material = mesh.material, let source = material.baseColorTexture else { return (mesh, .untextured) }
        func dropped() -> (TriangleMesh, Texture) {
            material.baseColorTexture = nil
            var bare = mesh
            bare.material = material
            return (bare, .dropped)
        }
        guard let uvs = mesh.uvs, let atlas = decode(source.data) else { return dropped() }
        let result = CutOutTexture.apply(uvs: uvs, indices: mesh.indices, atlas: atlas, options: options.texture)
        guard let data = encode(result.atlas, as: source.format, quality: options.jpegQuality),
              let rebuilt = try? MeshTexture(encoded: data),
              let remapped = try? TriangleMesh(
                  positions: mesh.positions, indices: mesh.indices, normals: mesh.normals, uvs: result.uvs,
                  material: MeshMaterial(name: material.name, baseColorTexture: rebuilt))
        else { return dropped() }
        return (remapped, .rebuilt(
            from: source.maxPixelSide, to: rebuilt.maxPixelSide, keptTexels: result.keptTexels, blankedTexels: result.blankedTexels))
    }

    static func decode(_ data: Data) -> RGBAImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        return KeyframePictures.rgbaImage(image)
    }

    static func encode(_ image: RGBAImage, as format: MeshTexture.Format, quality: Double) -> Data? {
        guard let picture = KeyframePictures.cgImage(image) else { return nil }
        let type: UTType = format == .png ? .png : .jpeg
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else {
            return nil
        }
        let properties: [CFString: Any] = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: quality] : [:]
        CGImageDestinationAddImage(destination, picture, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
