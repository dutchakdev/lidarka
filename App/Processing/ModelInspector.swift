import Foundation
import ScanCore
#if !targetEnvironment(simulator)
import RealityKit
#endif

/// Reads a finished model's facts for its `ModelEntry`. Never fails: what cannot be read is left out.
protocol ModelInspecting: Sendable {
    @MainActor func inspect(_ url: URL) async -> ProcessedModelMetrics
}

/// Textures from the USDZ archive (`USDZArchive`); triangles and size through RealityKit, as the
/// S1 lab measured them. Files over `meshLoadLimit` are not loaded whole (memory right after a
/// reconstruction is the scarcest it gets).
struct USDZModelInspector: ModelInspecting {
    static let meshLoadLimit: Int64 = 300_000_000

    @MainActor func inspect(_ url: URL) async -> ProcessedModelMetrics {
        var metrics = ProcessedModelMetrics()
        metrics.largestTextureSide = await Task.detached(priority: .utility) {
            try? USDZArchive.contents(of: url).largestTextureSide
        }.value
        #if !targetEnvironment(simulator)
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        guard bytes > 0, bytes <= Self.meshLoadLimit, let entity = try? await Entity(contentsOf: url) else { return metrics }
        var triangles = 0
        var pending: [Entity] = [entity]
        while let next = pending.popLast() {
            pending.append(contentsOf: next.children)
            guard let model = next.components[ModelComponent.self] else { continue }
            for mesh in model.mesh.contents.models {
                for part in mesh.parts {
                    triangles += (part.triangleIndices?.count ?? 0) / 3
                }
            }
        }
        metrics.triangles = triangles > 0 ? triangles : nil
        let extents = entity.visualBounds(recursive: true, relativeTo: nil, excludeInactive: false).extents
        metrics.extentsMetres = [Double(extents.x), Double(extents.y), Double(extents.z)]
        #endif
        return metrics
    }
}
