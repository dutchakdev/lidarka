import Foundation
import LidarkaUI
import MeshCore
import Observation
import ScanCore
import simd

/// What the info chip and VoiceOver say about the model (S16).
struct ModelFacts: Equatable, Sendable {
    /// nil without a real size too.
    var dimensionsMillimetres: Dimensions?
    /// False for a model from photos until its scale is set: no millimetres anywhere.
    var hasRealSize = true
    var triangles: Int?
    /// For a point cloud instead of triangles.
    var points: Int?
    var fileBytes: Int64?
    /// Only with `accuracyMethod`: a number nothing measured isn't shown.
    var accuracyMillimetres: Double?
    var accuracyMethod: AccuracyBadge.Method?
}

/// The viewer's state (S16): the scan's best model shown in RealityKit, its facts, the display
/// mode and the orbit camera. The geometry (`TriangleMesh` or point cloud) is read for the editor,
/// export and the double tap — for a USDZ in the background after the model is on screen.
@MainActor @Observable
final class ViewerModel {
    enum Phase: Equatable {
        case loading
        case ready
        /// The scan or its model file is gone.
        case missing
        /// The model file could not be read.
        case corrupted
    }

    let id: UUID
    let library: ScanLibrary
    private(set) var item: LibraryScan?
    private(set) var phase: Phase = .loading
    private(set) var facts = ModelFacts()
    /// In meters, as shown: a USDZ authored in other units is scaled to match what RealityKit draws.
    private(set) var geometry: ImportedGeometry?
    private(set) var isPointCloud = false
    var mode: ViewerMode = .texture {
        didSet { scene.visual?.apply(mode) }
    }
    var isInfoExpanded = true

    let camera = OrbitCamera()
    let scene = ViewerScene()

    @ObservationIgnored private var geometryTask: Task<ImportedGeometry, any Error>?
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored let workDirectory: URL

    init(id: UUID, library: ScanLibrary) {
        self.id = id
        self.library = library
        workDirectory = FileManager.default.temporaryDirectory.appending(
            path: "viewer-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    var model: ModelEntry? { item?.availableModel }
    var modelURL: URL? { item?.modelURL }
    var canEdit: Bool { phase == .ready && !isPointCloud && item?.isBusy == false }
    /// «План» draws any mesh.
    var canPlan: Bool { phase == .ready && !isPointCloud && item != nil }
    /// AR Quick Look takes the USDZ: every mesh model is one (imports are converted).
    var canShowAR: Bool {
        phase == .ready && !isPointCloud && modelURL.map { ModelFileFormat.detect($0) == .usdz } == true
    }

    // MARK: Loading

    /// Reads the scan and shows its best model. Called again after an edit saved a new version.
    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        geometryTask?.cancel()
        geometryTask = nil
        geometry = nil
        phase = .loading

        let library = library, id = id
        let fetched = await Task.detached(priority: .userInitiated) { try? library.item(id) }.value
        guard generation == loadGeneration else { return }
        item = fetched
        guard let fetched, let entry = fetched.availableModel, let url = fetched.modelURL else {
            Log.viewer.warning("viewer_missing", "", ["scan": .string(id.uuidString), "found": .bool(fetched != nil)])
            phase = .missing
            return
        }
        let started = ContinuousClock.now

        do {
            let visual: ModelVisual
            if ModelFileFormat.detect(url) == .usdz {
                visual = try await SceneFactory.visual(loadingUSDZ: url)
                isPointCloud = false
                startGeometryLoad(url, renderedBounds: visual.bounds)
            } else {
                let loaded = try await Self.readGeometry(url, workDirectory: workDirectory, renderedBounds: nil)
                guard generation == loadGeneration else { return }
                geometry = loaded
                geometryTask = Task { () throws -> ImportedGeometry in loaded }
                switch loaded {
                case .mesh(let mesh):
                    isPointCloud = false
                    visual = try await SceneFactory.visual(for: mesh)
                case .pointCloud(let cloud):
                    isPointCloud = true
                    if mode == .wireframe { mode = .texture }
                    visual = try await SceneFactory.visual(for: cloud)
                }
            }
            guard generation == loadGeneration else { return }
            visual.apply(mode)
            await scene.show(visual, shadow: !isPointCloud)
            let aspect = camera.viewSize.height > 0 ? Float(camera.viewSize.width / camera.viewSize.height) : 0.5
            camera.frame(min: visual.bounds.min, max: visual.bounds.max, aspect: aspect)
            facts = Self.facts(entry: entry, mode: fetched.manifest.mode, url: url, bounds: visual.bounds, geometry: geometry)
            Log.viewer.info("viewer_loaded", "", [
                "scan": .string(id.uuidString), "ext": .string(url.pathExtension.lowercased()),
                "point_cloud": .bool(isPointCloud), "seconds": .seconds(AppUptime.seconds(started.duration(to: .now))),
            ])
            phase = .ready
        } catch {
            guard generation == loadGeneration else { return }
            Log.viewer.error("viewer_load_failed", error: error, [
                "scan": .string(id.uuidString), "ext": .string(url.pathExtension.lowercased()),
            ])
            phase = .corrupted
        }
    }

    /// The mesh for the editor and export (waits for the background read of a USDZ).
    func loadedGeometry() async throws -> ImportedGeometry {
        if let geometry { return geometry }
        guard let geometryTask else { throw ModelLoadError.empty }
        return try await geometryTask.value
    }

    /// Removes the viewer's temporary files.
    func close() {
        geometryTask?.cancel()
        try? FileManager.default.removeItem(at: workDirectory)
    }

    /// The point on the model under `point` (view coordinates), for the double tap.
    func hit(at point: CGPoint) -> SIMD3<Float>? {
        guard case .mesh(let mesh) = geometry, let ray = camera.projection.ray(through: point),
              let distance = MeshRaycast.nearestHit(in: mesh, origin: ray.origin, direction: ray.direction)
        else { return nil }
        return ray.origin + ray.direction * distance
    }

    private func startGeometryLoad(_ url: URL, renderedBounds: MeshCore.BoundingBox) {
        let workDirectory = workDirectory
        let generation = loadGeneration
        let task = Task.detached(priority: .utility) {
            try Self.readGeometrySync(url, workDirectory: workDirectory, renderedBounds: renderedBounds)
        }
        geometryTask = task
        Task { [weak self] in
            guard let loaded = try? await task.value, let self, generation == self.loadGeneration else { return }
            self.geometry = loaded
            if self.facts.triangles == nil, case .mesh(let mesh) = loaded {
                self.facts.triangles = mesh.triangleCount
            }
        }
    }

    nonisolated private static func readGeometry(
        _ url: URL, workDirectory: URL, renderedBounds: MeshCore.BoundingBox?
    ) async throws -> ImportedGeometry {
        try await Task.detached(priority: .userInitiated) {
            try readGeometrySync(url, workDirectory: workDirectory, renderedBounds: renderedBounds)
        }.value
    }

    /// Reads the model file; a mesh read by Model I/O is scaled to the size RealityKit renders.
    nonisolated private static func readGeometrySync(
        _ url: URL, workDirectory: URL, renderedBounds: MeshCore.BoundingBox?
    ) throws -> ImportedGeometry {
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        let geometry = try ModelFileLoader.mesh(at: url, workDirectory: workDirectory)
        guard let renderedBounds, case .mesh(let mesh) = geometry, let bounds = mesh.bounds else { return geometry }
        let scale = bounds.uniformScale(to: renderedBounds)
        return scale == 1 ? geometry : .mesh(mesh.scaled(by: scale, about: .zero))
    }

    nonisolated static func facts(
        entry: ModelEntry, mode: CaptureMode, url: URL, bounds: MeshCore.BoundingBox, geometry: ImportedGeometry?
    ) -> ModelFacts {
        var facts = ModelFacts()
        let size = bounds.size
        facts.hasRealSize = entry.hasRealSize
        if entry.hasRealSize {
            facts.dimensionsMillimetres = entry.dimensionsMillimetres
                ?? Dimensions(x: Double(size.x) * 1_000, y: Double(size.y) * 1_000, z: Double(size.z) * 1_000)
        }
        switch geometry {
        case .pointCloud(let cloud):
            facts.points = cloud.count
        case .mesh(let mesh):
            facts.triangles = entry.triangles ?? mesh.triangleCount
        case nil:
            facts.triangles = entry.triangles
        }
        let fileSize: Int? = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        facts.fileBytes = fileSize.map { Int64($0) }
        if let method = mode.accuracyMethod(of: entry.quality), let accuracy = entry.accuracyMillimetres {
            facts.accuracyMillimetres = accuracy
            facts.accuracyMethod = method
        }
        return facts
    }
}
