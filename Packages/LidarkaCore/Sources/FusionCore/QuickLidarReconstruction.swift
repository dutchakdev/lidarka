import Foundation
import MeshCore

/// Quick LiDAR's finalize, the portable steps: fused voxels → welded surface → clean → without
/// mirrors' reflections → simplified → smooth normals → texture plan. The app adds the decoding and
/// encoding of images and the file.
public enum QuickLidarReconstruction {
    public struct GeometryOptions: Sendable {
        public var minWeight: Float
        public var targetTriangles: Int
        public var cleanup: MeshCleanup.Options
        /// The mirror filter's numbers; nil keeps reflections.
        public var mirrors: MirrorPolicy?

        public init(
            minWeight: Float = QuickLidarPolicy.minExtractionWeight, targetTriangles: Int = 150_000, cleanup: MeshCleanup.Options = .init(),
            mirrors: MirrorPolicy? = QuickLidarPolicy.mirrors
        ) {
            self.minWeight = minWeight
            self.targetTriangles = targetTriangles
            self.cleanup = cleanup
            self.mirrors = mirrors
        }

        public static func `for`(_ detail: QuickLidarDetail) -> GeometryOptions {
            GeometryOptions(targetTriangles: QuickLidarPolicy.targetTriangles(detail))
        }
    }

    /// What geometry produced, for the logs and the S2 report.
    public struct GeometryReport: Equatable, Sendable {
        public var extractedTriangles = 0
        public var removedComponents = 0
        public var finalTriangles = 0
        public var simplificationError: Float = 0
        /// What the mirror filter found and removed (before simplification).
        public var mirrors = MirrorFilter.Report()
        public var mirrorSeconds: Double = 0

        public init() {}
    }

    /// The final surface: metres, world axes (Y up), welded, with vertex normals. Empty when nothing
    /// was fused. `cameras` are the capture's camera poses: without them mirrors stay.
    public static func geometry(
        from field: VoxelField, options: GeometryOptions, cameras: [RigidTransform] = []
    ) -> (mesh: TriangleMesh, report: GeometryReport) {
        var report = GeometryReport()
        let extracted = MarchingCubes.extract(field, options: .init(minWeight: options.minWeight))
        report.extractedTriangles = extracted.triangleCount
        guard extracted.triangleCount > 0 else { return (extracted, report) }
        let cleaned = MeshCleanup.clean(extracted, options: options.cleanup)
        report.removedComponents = cleaned.removedComponents
        var mesh = cleaned.mesh
        if let policy = options.mirrors, !cameras.isEmpty {
            let clock = ContinuousClock()
            let start = clock.now
            let filtered = MirrorFilter.filter(mesh, cameras: cameras, voxelSize: field.voxelSize, policy: policy)
            report.mirrors = filtered.report
            if filtered.report.removedTriangles > 0 {
                // What was attached only to a reflection floats now.
                let again = MeshCleanup.clean(filtered.mesh, options: options.cleanup)
                report.removedComponents += again.removedComponents
                mesh = again.mesh
            }
            let elapsed = clock.now - start
            report.mirrorSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
        }
        if mesh.triangleCount > options.targetTriangles {
            // Borders stay free: a scan's far surface is many small pieces, nearly all border; locked,
            // they leave only the object itself to collapse and it vanishes (a box on a wide floor did).
            let simplified = MeshSimplifier.simplify(mesh, targetTriangles: options.targetTriangles, options: .init(lockBorder: false))
            mesh = simplified.mesh
            report.simplificationError = simplified.relativeError
        }
        mesh = MeshCleanup.withVertexNormals(mesh)
        report.finalTriangles = mesh.triangleCount
        return (mesh, report)
    }

    /// The mesh's size in millimetres (x, y, z), for the manifest.
    public static func dimensionsMillimetres(_ mesh: TriangleMesh) -> SIMD3<Double>? {
        guard let bounds = mesh.bounds else { return nil }
        let size = bounds.size
        return SIMD3(Double(size.x), Double(size.y), Double(size.z)) * 1000
    }
}
