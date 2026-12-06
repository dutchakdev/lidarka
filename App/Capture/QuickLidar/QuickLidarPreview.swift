import FusionCore
import LidarkaUI
import Metal
import RealityKit
import UIKit

/// The live mesh over the camera (S12): a `LowLevelMesh` the GPU rewrites from the fused volume
/// (`MetalFusionEngine.encodePreview`), ten times a second (twice as slow when the phone is hot),
/// over every voxel or, once the scene outgrows the buffer, every 2nd or 4th.
/// Two parts, two colours: «знято» (`coverage.good`) and «частково» (`coverage.partial`), lit so
/// the shape reads; the sheet's hatched «немає» is drawn on the camera by `CoverageHatch`.
@MainActor
final class QuickLidarPreview {
    let entity: ModelEntity
    let capacity: Int
    private let mesh: LowLevelMesh
    private let engine: MetalFusionEngine
    private let counters: any MTLBuffer
    private var isUpdating = false
    /// The last extraction's triangles, for the internal diagnostics: shown, left out once the
    /// buffer is full, and its stride.
    private(set) var triangles = MetalFusionEngine.PreviewCounts()
    /// The next extraction's stride (`QuickLidarPolicy.previewStride`): coarser as the scene outgrows
    /// the buffer, so it is drawn whole.
    private(set) var stride = 1
    private var extracting = 1
    /// Extractions finished, for the internal diagnostics (≥ 10 Hz is spike S2's bar).
    private(set) var updates = 0

    init(engine: MetalFusionEngine, capacity: Int = QuickLidarPolicy.previewTriangleCapacity) throws {
        self.engine = engine
        self.capacity = capacity
        let attributes = [
            LowLevelMesh.Attribute(semantic: .position, format: .float3, offset: 0),
            LowLevelMesh.Attribute(semantic: .normal, format: .float3, offset: 12),
        ]
        let descriptor = LowLevelMesh.Descriptor(
            vertexCapacity: capacity * 3,
            vertexAttributes: attributes,
            vertexLayouts: [LowLevelMesh.Layout(bufferIndex: 0, bufferStride: 24)],
            indexCapacity: capacity * 3,
            indexType: .uint32)
        mesh = try LowLevelMesh(descriptor: descriptor)
        // Triangle soup: index i is vertex i, written once.
        mesh.withUnsafeMutableIndices { raw in
            let indices = raw.bindMemory(to: UInt32.self)
            for i in indices.indices { indices[i] = UInt32(i) }
        }
        guard let counters = engine.device.makeBuffer(length: MetalFusionEngine.previewCountersLength, options: .storageModeShared) else {
            throw MetalFusionEngine.SetupError.allocation
        }
        self.counters = counters
        let resource = try MeshResource(from: mesh)
        entity = ModelEntity(mesh: resource, materials: [Self.material(.coverageGood), Self.material(.coveragePartial)])
        entity.name = "Quick LiDAR live mesh"
    }

    /// Matte and lit; both sides drawn, so a surface seen from behind (the inside of a box, a
    /// wall from the other side) still shows.
    private static func material(_ token: ColorToken) -> PhysicallyBasedMaterial {
        let value = token.value(in: .capture)
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: UIColor(red: value.red, green: value.green, blue: value.blue, alpha: 1))
        material.roughness = 0.9
        material.metallic = 0.0
        material.faceCulling = .none
        return material
    }

    /// Re-extracts the mesh unless the last extraction is still running.
    func update() {
        guard !isUpdating, let commandBuffer = engine.queue.makeCommandBuffer() else { return }
        isUpdating = true
        commandBuffer.label = "Quick LiDAR preview"
        let vertices = mesh.replace(bufferIndex: 0, using: commandBuffer)
        extracting = engine.encodePreview(into: commandBuffer, vertices: vertices, capacity: capacity, counters: counters, stride: stride)
        commandBuffer.addCompletedHandler { [weak self] _ in
            Task { @MainActor in self?.extractionFinished() }
        }
        commandBuffer.commit()
    }

    private func extractionFinished() {
        isUpdating = false
        updates += 1
        triangles = MetalFusionEngine.previewCounts(counters, capacity: capacity, stride: extracting)
        stride = QuickLidarPolicy.previewStride(current: extracting, wanted: triangles.wanted, capacity: capacity)
        let good = triangles.good, partial = triangles.partial
        // Wide bounds: the volume's extent is known on the fusion queue only, and culling a scan
        // the camera stands inside would hide it.
        let bounds = BoundingBox(min: SIMD3(repeating: -100), max: SIMD3(repeating: 100))
        // The new vertices show from the command buffer's completion, these ranges a hop later.
        // Meanwhile the old ranges cover whole slots of the new buffer: a whole triangle (maybe in
        // the other part's colour) or a zeroed, degenerate one, never a sliver.
        mesh.parts.replaceAll([
            LowLevelMesh.Part(indexOffset: 0, indexCount: good * 3, topology: .triangle, materialIndex: 0, bounds: bounds),
            LowLevelMesh.Part(
                indexOffset: (capacity - partial) * 3 * MemoryLayout<UInt32>.stride, indexCount: partial * 3,
                topology: .triangle, materialIndex: 1, bounds: bounds),
        ])
    }

    /// Hides or shows the mesh (S12 «Обмежити» edits the box over the bare camera).
    func setVisible(_ isVisible: Bool) {
        entity.isEnabled = isVisible
    }
}
