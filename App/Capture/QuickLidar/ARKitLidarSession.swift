#if !targetEnvironment(simulator)
import ARKit
import CoreVideo
import FusionCore
import LidarkaUI
import Metal
import RealityKit
import ScanCore
import SwiftUI
import UIKit

/// Quick LiDAR's camera on a device: an `ARView` running world tracking with scene depth (256×192
/// LiDAR depth and confidence per frame). Frames are copied out of ARKit's buffers on the session's
/// own queue, so ARKit never waits on fusion; the colour frame travels on for keyframes only.
@MainActor
final class ARKitLidarSession: NSObject, QuickLidarSessionDriving {
    nonisolated static var isSupported: Bool {
        ARWorldTrackingConfiguration.isSupported
            && ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
            && MTLCreateSystemDefaultDevice() != nil
    }

    let arView: ARView
    private let receiver: FrameReceiver
    private let hatch = CoverageHatch()
    private var anchor: AnchorEntity?
    private var isRunning = false
    /// Spike S-AI-3: ARKit's classified mesh is recorded too (internal switch, a device that has it).
    private let recordsSceneMesh: Bool

    override init() {
        arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        let recordsSceneMesh = QuickLidarSceneMeshRecording.isEnabled
            && ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification)
        self.recordsSceneMesh = recordsSceneMesh
        receiver = FrameReceiver(recordsMesh: recordsSceneMesh)
        super.init()
        arView.renderOptions.insert(.disableMotionBlur)
        arView.renderOptions.insert(.disableDepthOfField)
        arView.environment.sceneUnderstanding.options = []
        arView.session.delegate = receiver
        arView.session.delegateQueue = receiver.queue
        receiver.hatch = hatch
        let hatch = hatch
        arView.renderCallbacks.postProcess = { context in
            hatch.render(context)
        }
    }

    static var configuration: ARWorldTrackingConfiguration {
        let configuration = ARWorldTrackingConfiguration()
        configuration.frameSemantics = [.sceneDepth]
        configuration.environmentTexturing = .none
        configuration.isAutoFocusEnabled = true
        return configuration
    }

    /// `configuration`, with scene reconstruction when the classified mesh is recorded. The
    /// `ARView` does not draw or occlude with it (`sceneUnderstanding.options` stays empty).
    private var sessionConfiguration: ARWorldTrackingConfiguration {
        let configuration = Self.configuration
        if recordsSceneMesh { configuration.sceneReconstruction = .meshWithClassification }
        return configuration
    }

    func start(frames: @escaping @Sendable (QuickLidarFrame) -> Void, events: @escaping @MainActor (QuickLidarSessionEvent) -> Void) {
        receiver.onFrame = frames
        receiver.onEvent = { event in Task { @MainActor in events(event) } }
        receiver.clearMesh()
        arView.session.run(sessionConfiguration, options: [.resetTracking, .removeExistingAnchors])
        isRunning = true
    }

    func pause() {
        guard isRunning else { return }
        arView.session.pause()
        isRunning = false
    }

    func resume() {
        guard !isRunning else { return }
        // No reset: the world stays where the fused volume is (and ARKit's mesh with it).
        arView.session.run(sessionConfiguration)
        isRunning = true
    }

    func stop() {
        receiver.onFrame = nil
        receiver.onEvent = nil
        arView.session.pause()
        arView.renderCallbacks.postProcess = nil
        isRunning = false
    }

    func cameraView(preview: QuickLidarPreview?) -> AnyView {
        if let preview, preview.entity.parent == nil {
            let anchor = AnchorEntity(world: .zero)
            anchor.addChild(preview.entity)
            arView.scene.addAnchor(anchor)
            self.anchor = anchor
        }
        return AnyView(ARViewContainer(arView: arView, hatch: hatch))
    }

    var sceneMeshCounts: QuickLidarSceneMeshCounts? {
        recordsSceneMesh ? receiver.meshCounts() : nil
    }

    func sceneMeshSnapshot() -> QuickLidarSceneMeshSnapshot? {
        guard recordsSceneMesh else { return nil }
        let held = receiver.meshAnchors()
        let counts = QuickLidarSceneMeshCounts(
            anchors: held.live.count, retired: held.retired.count, faces: held.live.reduce(0) { $0 + $1.geometry.faces.count })
        return QuickLidarSceneMeshSnapshot(counts: counts) { held.converted() }
    }
}

/// ARKit's mesh anchors at «Стоп» (live, then removed ones). ARKit never changes an anchor it has
/// handed over (an update is a new anchor), so reading them on another thread is safe.
private struct HeldMeshAnchors: @unchecked Sendable {
    var live: [ARMeshAnchor]
    var retired: [ARMeshAnchor]
    var time: Double?

    func converted() -> ClassifiedSceneMesh {
        let anchors = live.compactMap { Self.anchor($0, retired: false) } + retired.compactMap { Self.anchor($0, retired: true) }
        return ClassifiedSceneMesh(anchors: anchors, time: time)
    }

    /// The anchor's geometry copied out of its Metal buffers (`SceneMeshFormat`'s layout).
    static func anchor(_ anchor: ARMeshAnchor, retired: Bool) -> ClassifiedSceneMesh.Anchor? {
        let geometry = anchor.geometry
        let source = geometry.vertices
        let element = geometry.faces
        guard source.format == .float3, source.stride >= 12, element.indexCountPerPrimitive == 3,
              element.bytesPerIndex == 4 || element.bytesPerIndex == 2
        else { return nil }
        let m = anchor.transform
        guard let transform = RigidTransform(columnMajor: [
            m.columns.0.x, m.columns.0.y, m.columns.0.z, m.columns.0.w,
            m.columns.1.x, m.columns.1.y, m.columns.1.z, m.columns.1.w,
            m.columns.2.x, m.columns.2.y, m.columns.2.z, m.columns.2.w,
            m.columns.3.x, m.columns.3.y, m.columns.3.z, m.columns.3.w,
        ]) else { return nil }

        let points = UnsafeRawPointer(source.buffer.contents()) + source.offset
        var vertices = [SIMD3<Float>](repeating: .zero, count: source.count)
        for i in 0..<source.count {
            let base = i * source.stride
            vertices[i] = SIMD3(
                points.loadUnaligned(fromByteOffset: base, as: Float.self),
                points.loadUnaligned(fromByteOffset: base + 4, as: Float.self),
                points.loadUnaligned(fromByteOffset: base + 8, as: Float.self))
        }

        let indices = UnsafeRawPointer(element.buffer.contents())
        var faces = [UInt32](repeating: 0, count: element.count * 3)
        for i in 0..<faces.count {
            faces[i] = element.bytesPerIndex == 4
                ? indices.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)
                : UInt32(indices.loadUnaligned(fromByteOffset: i * 2, as: UInt16.self))
        }

        var classes: [UInt8] = []
        if let labels = geometry.classification, labels.count == element.count, labels.format == .uchar {
            let base = UnsafeRawPointer(labels.buffer.contents()) + labels.offset
            classes = (0..<labels.count).map { base.load(fromByteOffset: $0 * labels.stride, as: UInt8.self) }
        }
        return ClassifiedSceneMesh.Anchor(
            identifier: anchor.identifier.uuidString, transform: transform, vertices: vertices, faces: faces, classes: classes,
            retired: retired)
    }
}

/// The `ARView` in SwiftUI; tells the hatch the view's size and orientation.
private struct ARViewContainer: UIViewRepresentable {
    let arView: ARView
    let hatch: CoverageHatch

    func makeUIView(context: Context) -> ARView { arView }

    func updateUIView(_ view: ARView, context: Context) {
        hatch.setViewport(view.bounds.size, orientation: view.window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .portrait)
    }
}

/// ARSession's delegate, on its own serial queue.
private final class FrameReceiver: NSObject, ARSessionDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "Quick LiDAR camera", qos: .userInteractive)
    /// ARKit's classified mesh is recorded (spike S-AI-3).
    let recordsMesh: Bool
    var onFrame: (@Sendable (QuickLidarFrame) -> Void)?
    var onEvent: (@Sendable (QuickLidarSessionEvent) -> Void)?
    var hatch: CoverageHatch?

    init(recordsMesh: Bool) {
        self.recordsMesh = recordsMesh
        super.init()
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        if recordsMesh { meshLock.withLock { mesh.time = frame.timestamp } }
        guard let depthData = frame.sceneDepth else { return }
        hatch?.setDepth(depthData.depthMap, frame: frame)
        guard let onFrame, let converted = Self.convert(frame, depth: depthData) else { return }
        onFrame(converted)
    }

    func sessionWasInterrupted(_ session: ARSession) { onEvent?(.interrupted) }
    /// Back from an interruption, ARKit finds the old world again (tracking stays `.limited`
    /// meanwhile, so nothing fuses and the HUD asks to go back to where the scan stopped).
    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }
    func sessionInterruptionEnded(_ session: ARSession) { onEvent?(.interruptionEnded) }
    func session(_ session: ARSession, didFailWithError error: any Error) {
        let nsError = error as NSError
        onEvent?(.failed("\(error) [\(nsError.domain) \(nsError.code)]"))
    }

    // MARK: ARKit's classified mesh (spike S-AI-3): the newest version of every mesh anchor, and the
    // last version of the ones ARKit removed. Held as ARKit's objects; copied out only at «Стоп».

    private struct MeshStore {
        var live: [UUID: ARMeshAnchor] = [:]
        var retired: [UUID: ARMeshAnchor] = [:]
        var faces = 0
        var time: Double?
    }

    private let meshLock = NSLock()
    private var mesh = MeshStore()

    func clearMesh() {
        meshLock.withLock { mesh = MeshStore() }
    }

    func meshCounts() -> QuickLidarSceneMeshCounts {
        meshLock.withLock { QuickLidarSceneMeshCounts(anchors: mesh.live.count, retired: mesh.retired.count, faces: mesh.faces) }
    }

    func meshAnchors() -> HeldMeshAnchors {
        meshLock.withLock { HeldMeshAnchors(live: Array(mesh.live.values), retired: Array(mesh.retired.values), time: mesh.time) }
    }

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) { keep(anchors) }
    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) { keep(anchors) }

    func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        guard recordsMesh else { return }
        let removed = anchors.compactMap { $0 as? ARMeshAnchor }
        guard !removed.isEmpty else { return }
        meshLock.withLock {
            for anchor in removed {
                if let last = mesh.live.removeValue(forKey: anchor.identifier) {
                    mesh.faces -= last.geometry.faces.count
                    mesh.retired[anchor.identifier] = last
                } else {
                    mesh.retired[anchor.identifier] = anchor
                }
            }
        }
    }

    private func keep(_ anchors: [ARAnchor]) {
        guard recordsMesh else { return }
        let meshes = anchors.compactMap { $0 as? ARMeshAnchor }
        guard !meshes.isEmpty else { return }
        meshLock.withLock {
            for anchor in meshes {
                mesh.faces += anchor.geometry.faces.count - (mesh.live[anchor.identifier]?.geometry.faces.count ?? 0)
                mesh.live[anchor.identifier] = anchor
                mesh.retired[anchor.identifier] = nil
            }
        }
    }

    static func convert(_ frame: ARFrame, depth data: ARDepthData) -> QuickLidarFrame? {
        let map = data.depthMap
        guard CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32 else { return nil }
        let width = CVPixelBufferGetWidth(map), height = CVPixelBufferGetHeight(map)
        var depth = [Float](repeating: 0, count: width * height)
        CVPixelBufferLockBaseAddress(map, .readOnly)
        if let base = CVPixelBufferGetBaseAddress(map) {
            let stride = CVPixelBufferGetBytesPerRow(map)
            depth.withUnsafeMutableBytes { target in
                for row in 0..<height {
                    (target.baseAddress! + row * width * 4).copyMemory(from: base + row * stride, byteCount: width * 4)
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(map, .readOnly)

        var confidence: [UInt8]?
        if let levels = data.confidenceMap, CVPixelBufferGetPixelFormatType(levels) == kCVPixelFormatType_OneComponent8,
           CVPixelBufferGetWidth(levels) == width, CVPixelBufferGetHeight(levels) == height {
            var values = [UInt8](repeating: 0, count: width * height)
            CVPixelBufferLockBaseAddress(levels, .readOnly)
            if let base = CVPixelBufferGetBaseAddress(levels) {
                let stride = CVPixelBufferGetBytesPerRow(levels)
                values.withUnsafeMutableBytes { target in
                    for row in 0..<height {
                        (target.baseAddress! + row * width).copyMemory(from: base + row * stride, byteCount: width)
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(levels, .readOnly)
            confidence = values
        }

        let camera = frame.camera
        let k = camera.intrinsics
        let color = CameraIntrinsics(
            fx: k[0][0], fy: k[1][1], cx: k[2][0], cy: k[2][1],
            width: Int(camera.imageResolution.width), height: Int(camera.imageResolution.height))
        let m = camera.transform
        guard let pose = RigidTransform(columnMajor: [
            m.columns.0.x, m.columns.0.y, m.columns.0.z, m.columns.0.w,
            m.columns.1.x, m.columns.1.y, m.columns.1.z, m.columns.1.w,
            m.columns.2.x, m.columns.2.y, m.columns.2.z, m.columns.2.w,
            m.columns.3.x, m.columns.3.y, m.columns.3.z, m.columns.3.w,
        ]) else { return nil }
        let (tracking, reason) = Self.tracking(camera.trackingState)
        let depthFrame = DepthFrame(
            intrinsics: color.scaled(toWidth: width, height: height), cameraToWorld: pose,
            depth: depth, confidence: confidence, timestamp: frame.timestamp)
        return QuickLidarFrame(
            depth: depthFrame, colorIntrinsics: color, tracking: tracking, image: SendablePixelBuffer(buffer: frame.capturedImage),
            trackingReason: reason)
    }

    static func tracking(_ state: ARCamera.TrackingState) -> (QuickLidarTracking, String?) {
        switch state {
        case .normal: return (.normal, nil)
        case .notAvailable: return (.notAvailable, nil)
        case .limited(let reason):
            switch reason {
            case .initializing: return (.limited, "initializing")
            case .excessiveMotion: return (.limited, "excessive_motion")
            case .insufficientFeatures: return (.limited, "insufficient_features")
            case .relocalizing: return (.limited, "relocalizing")
            @unknown default: return (.limited, "unknown")
            }
        }
    }

    // MARK: The flight recorder (docs/dev/diagnostics.md): tracking changes, at most 4 a second.

    private var trackingLog: (times: [ContinuousClock.Instant], unlogged: Int) = ([], 0)

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let (tracking, reason) = Self.tracking(camera.trackingState)
        let now = ContinuousClock.now
        trackingLog.times.removeAll { $0.duration(to: now) > .seconds(1) }
        guard trackingLog.times.count < 4 else {
            trackingLog.unlogged += 1
            return
        }
        trackingLog.times.append(now)
        var fields: Log.Fields = ["tracking": .string(QuickLidarPipeline.trackingName(tracking))]
        if let reason { fields["reason"] = .string(reason) }
        if trackingLog.unlogged > 0 {
            fields["unlogged"] = .int(trackingLog.unlogged)
            trackingLog.unlogged = 0
        }
        if tracking == .normal {
            Log.quickLidar.info("ql_tracking", "", fields)
        } else {
            Log.quickLidar.warning("ql_tracking", "", fields)
        }
    }
}

/// Sheet 11's «немає»: hatching over the camera where the LiDAR sees a surface in range that the
/// live mesh does not cover yet (no virtual content in the rendered depth). A post-process pass
/// on RealityKit's frame; any thread.
final class CoverageHatch: @unchecked Sendable {
    private let lock = NSLock()
    private var cache: CVMetalTextureCache?
    private var depthTexture: CVMetalTexture?
    private var depthTransform = CGAffineTransform.identity
    private var viewport = CGSize.zero
    private var orientation = UIInterfaceOrientation.portrait
    private var pipeline: (any MTLComputePipelineState)?
    private var failed = false

    func setViewport(_ size: CGSize, orientation: UIInterfaceOrientation) {
        lock.withLock {
            viewport = size
            self.orientation = orientation
        }
    }

    func setDepth(_ map: CVPixelBuffer, frame: ARFrame) {
        lock.lock()
        defer { lock.unlock() }
        guard viewport.width > 0, let cache = cache else { return }
        var texture: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            nil, cache, map, nil, .r32Float, CVPixelBufferGetWidth(map), CVPixelBufferGetHeight(map), 0, &texture)
        depthTexture = texture
        // View → normalised image coordinates.
        depthTransform = frame.displayTransform(for: orientation, viewportSize: viewport).inverted()
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    kernel void hatch(texture2d<float, access::read> source [[texture(0)]],
                      texture2d<float, access::write> target [[texture(1)]],
                      depth2d<float, access::read> scene [[texture(2)]],
                      texture2d<float, access::sample> lidar [[texture(3)]],
                      constant float *P [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
        uint w = target.get_width(), h = target.get_height();
        if (gid.x >= w || gid.y >= h) return;
        float4 color = source.read(gid);
        uint2 sp = uint2(float2(gid) * float2(scene.get_width(), scene.get_height()) / float2(w, h));
        float d = scene.read(sp);
        bool empty = d <= 0.0f || d >= 1.0f;
        if (empty) {
            float2 uv = (float2(gid) + 0.5f) / float2(w, h);
            float2 image = float2(P[0] * uv.x + P[2] * uv.y + P[4], P[1] * uv.x + P[3] * uv.y + P[5]);
            constexpr sampler nearest(coord::normalized, filter::nearest, address::clamp_to_edge);
            float metres = lidar.sample(nearest, image).r;
            float spacing = P[6], line = P[7];
            bool stripe = fmod(float(gid.x + gid.y), spacing) < line;
            if (metres > P[8] && metres < P[9] && stripe) {
                color.rgb = mix(color.rgb, float3(P[10], P[11], P[12]), 0.6f);
            }
        }
        target.write(color, gid);
    }
    """

    func render(_ context: ARView.PostProcessContext) {
        lock.lock()
        let texture = depthTexture.flatMap(CVMetalTextureGetTexture)
        let transform = depthTransform
        let viewport = viewport
        if cache == nil {
            CVMetalTextureCacheCreate(nil, nil, context.device, nil, &cache)
        }
        if pipeline == nil, !failed {
            do {
                let library = try context.device.makeLibrary(source: Self.source, options: nil)
                if let function = library.makeFunction(name: "hatch") {
                    pipeline = try context.device.makeComputePipelineState(function: function)
                }
            } catch {
                failed = true
            }
        }
        let pipeline = pipeline
        lock.unlock()

        let depth = context.sourceDepthTexture
        guard let pipeline, let texture, depth.textureType == .type2D, depth.pixelFormat == .depth32Float,
              let encoder = context.commandBuffer.makeComputeCommandEncoder()
        else {
            copy(context)
            return
        }
        let scale = Float(context.targetColorTexture.width) / Float(max(viewport.width, 1))
        let none = ColorToken.coverageNone.value(in: .capture)
        var values: [Float] = [
            Float(transform.a), Float(transform.b), Float(transform.c), Float(transform.d), Float(transform.tx), Float(transform.ty),
            Float(ControlMetrics.hatchSpacing + ControlMetrics.hatchLineWidth) * scale, Float(ControlMetrics.hatchLineWidth) * scale,
            Float(DistanceHint.range.lowerBound), Float(DistanceHint.range.upperBound),
            Float(none.red), Float(none.green), Float(none.blue),
        ]
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(context.sourceColorTexture, index: 0)
        encoder.setTexture(context.targetColorTexture, index: 1)
        encoder.setTexture(depth, index: 2)
        encoder.setTexture(texture, index: 3)
        values.withUnsafeMutableBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 0) }
        encoder.dispatchThreads(
            MTLSize(width: context.targetColorTexture.width, height: context.targetColorTexture.height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
    }

    private func copy(_ context: ARView.PostProcessContext) {
        guard let blit = context.commandBuffer.makeBlitCommandEncoder() else { return }
        blit.copy(from: context.sourceColorTexture, to: context.targetColorTexture)
        blit.endEncoding()
    }
}
#endif
