import Foundation
import LidarkaUI
import MeshCore
import Observation
import ScanCore
import simd

/// The editor's state (S17, basic): a chain of `MeshEdit`s over the untouched source mesh with
/// undo / redo, the crop box being dragged, the floor height and the scale input. «Готово» writes
/// the result as a new model version (`models/<quality>-N.usdz`); the original stays.
@MainActor @Observable
final class EditModel {
    enum Tool: String, CaseIterable, Identifiable {
        case crop, floor, scale

        var id: Self { self }
    }

    enum Phase: Equatable {
        case loading
        case ready
        /// The model could not be read for editing.
        case failed
        case saving
    }

    /// Why an edit was not applied.
    enum Refusal: Equatable {
        /// Nothing of the model would remain.
        case nothingLeft
    }

    let item: LibraryScan
    let library: ScanLibrary
    private(set) var phase: Phase = .loading
    private(set) var source: TriangleMesh?
    private(set) var mesh: TriangleMesh?
    private(set) var history = EditHistory()
    /// The current model's bounds (meters).
    private(set) var bounds = MeshCore.BoundingBox(min: .zero, max: .zero)
    var tool: Tool = .crop
    /// The crop box while handles move; equals `bounds` when nothing is pending.
    var box = MeshCore.BoundingBox(min: .zero, max: .zero)
    /// The floor cut's height (meters, world Y).
    var floorHeight: Float = 0
    private(set) var detectedFloor: Float?
    var scaleAxis: ModelAxis = .y
    private(set) var isWorking = false
    var refusal: Refusal?

    let camera = OrbitCamera()
    let scene = ViewerScene()
    @ObservationIgnored private var visual: ModelVisual?
    @ObservationIgnored private var floorTask: Task<Void, Never>?

    init(item: LibraryScan, library: ScanLibrary) {
        self.item = item
        self.library = library
    }

    var hasChanges: Bool { !history.isEmpty }
    var canUndo: Bool { history.canUndo && !isWorking }
    var canRedo: Bool { history.canRedo && !isWorking }

    /// The range the floor slider covers: the lowest third of the model.
    var floorRange: ClosedRange<Float> {
        let low = bounds.min.y
        let high = bounds.min.y + max(bounds.size.y * 0.35, 0.001)
        return low...high
    }

    /// The crop box differs from the model's bounds (a drag is pending).
    var hasPendingCrop: Bool {
        simd_length(box.min - bounds.min) > 1e-5 || simd_length(box.max - bounds.max) > 1e-5
    }

    // MARK: Loading

    func load(from viewer: ViewerModel) async {
        do {
            guard case .mesh(let loaded) = try await viewer.loadedGeometry(), loaded.triangleCount > 0 else {
                phase = .failed
                return
            }
            source = loaded
            mesh = loaded
            let visual = try await SceneFactory.visual(for: loaded)
            visual.apply(.texture)
            self.visual = visual
            await scene.show(visual)
            let aspect = camera.viewSize.height > 0 ? Float(camera.viewSize.width / camera.viewSize.height) : 0.5
            // A little room around the box and its handles.
            let padding = (visual.bounds.max - visual.bounds.min) * 0.15
            camera.frame(min: visual.bounds.min - padding, max: visual.bounds.max + padding, aspect: aspect)
            adopt(loaded)
            phase = .ready
        } catch {
            phase = .failed
        }
    }

    // MARK: Tools

    /// Crops to the dragged box (a handle was released).
    func commitCrop() async {
        guard hasPendingCrop else { return }
        await apply(.crop(box))
    }

    func resetCrop() {
        box = bounds
    }

    /// «Прибрати підлогу»: cuts away everything below the floor height.
    func removeFloor() async {
        // Half a millimetre above the plane, so the floor's own triangles go with it.
        let plane = Plane(normal: SIMD3(0, 1, 0), point: SIMD3(0, floorHeight + 0.0005, 0))
        await apply(.cut(plane))
    }

    /// Scales the model so its size along `scaleAxis` becomes `millimetres`, about the centre of
    /// its base (it stays on the floor).
    func scale(toMillimetres millimetres: Double) async {
        let current = Double(bounds.size[scaleAxis.rawValue]) * 1_000
        guard current > 0, millimetres > 0, millimetres.isFinite else { return }
        let factor = Float(millimetres / current)
        guard abs(factor - 1) > 1e-4 else { return }
        let pivot = SIMD3(bounds.center.x, bounds.min.y, bounds.center.z)
        await apply(.scale(factor: factor, pivot: pivot))
    }

    func undo() async {
        guard canUndo, let source else { return }
        history.undo()
        await recompute(from: source)
    }

    func redo() async {
        guard canRedo, let source else { return }
        history.redo()
        await recompute(from: source)
    }

    // MARK: Saving

    /// «Готово»: the edited mesh as a new USDZ model of the scan. Returns false when nothing changed.
    func save() async throws -> Bool {
        guard hasChanges, let mesh, let entry = item.availableModel else { return false }
        phase = .saving
        defer { if phase == .saving { phase = .ready } }
        let title = item.manifest.name
        let library = library
        let id = item.id
        let scaleFactor = history.applied.reduce(Float(1)) { product, edit in
            if case .scale(let factor, _) = edit { return product * factor }
            return product
        }
        let newEntry = Self.entry(for: mesh, editing: entry, scale: scaleFactor, now: Date())
        try await Task.detached(priority: .userInitiated) {
            let data = try USDZWriter.archive(mesh, name: title, baseName: ExportFileName.make(from: title))
            let file = FileManager.default.temporaryDirectory.appending(path: "edit-\(UUID().uuidString).usdz")
            try data.write(to: file, options: .atomic)
            do {
                _ = try library.addModel(to: id, moving: file, entry: newEntry)
            } catch {
                try? FileManager.default.removeItem(at: file)
                throw error
            }
        }.value
        return true
    }

    /// Appended once to the pipeline version of an edited model (`on-device-1+edit`).
    nonisolated static let pipelineSuffix = "+edit"

    /// The manifest entry of an edited version: same quality, `<pipeline>+edit`, measured again.
    nonisolated static func entry(for mesh: TriangleMesh, editing source: ModelEntry, scale: Float, now: Date) -> ModelEntry {
        let size = mesh.bounds?.size ?? .zero
        let pipeline = source.pipelineVersion.hasSuffix(pipelineSuffix) ? source.pipelineVersion : source.pipelineVersion + pipelineSuffix
        return ModelEntry(
            path: "", quality: source.quality, pipelineVersion: pipeline, createdAt: now,
            triangles: mesh.triangleCount,
            dimensionsMillimetres: Dimensions(x: Double(size.x) * 1_000, y: Double(size.y) * 1_000, z: Double(size.z) * 1_000),
            accuracyMillimetres: source.accuracyMillimetres.map { $0 * Double(scale) },
            textureSize: source.textureSize)
    }

    // MARK: Applying

    private func apply(_ edit: MeshEdit) async {
        guard let mesh, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        let result = await Task.detached(priority: .userInitiated) { edit.apply(to: mesh).compacted() }.value
        guard result.triangleCount > 0 else {
            refusal = .nothingLeft
            box = bounds
            return
        }
        history.push(edit)
        show(result)
    }

    private func recompute(from source: TriangleMesh) async {
        isWorking = true
        defer { isWorking = false }
        let history = history
        let result = await Task.detached(priority: .userInitiated) { history.apply(to: source).compacted() }.value
        show(result)
    }

    private func show(_ result: TriangleMesh) {
        mesh = result
        try? visual?.update(result)
        Task { await scene.updateShadow() }
        adopt(result)
    }

    /// New bounds: the box snaps to them, the floor is looked for again.
    private func adopt(_ mesh: TriangleMesh) {
        bounds = mesh.bounds ?? bounds
        box = bounds
        floorTask?.cancel()
        floorHeight = bounds.min.y
        detectedFloor = nil
        floorTask = Task { [weak self] in
            let height = await Task.detached(priority: .utility) { FloorDetector.floorHeight(in: mesh) }.value
            guard !Task.isCancelled, let self else { return }
            self.detectedFloor = height
            if let height { self.floorHeight = min(max(height, self.floorRange.lowerBound), self.floorRange.upperBound) }
        }
    }
}
