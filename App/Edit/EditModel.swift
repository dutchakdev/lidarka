import Foundation
import LidarkaUI
import MeshCore
import Observation
import ScanCore
import simd

/// The editor's state (S17): a chain of `MeshEdit`s over the untouched source mesh with undo / redo,
/// the crop box being dragged, the floor height, the points marked on the model («Вирівняти»,
/// «Масштаб») and the scale input. «Готово» writes the result as a new model version
/// (`models/<quality>-N.usdz`); the original stays.
@MainActor @Observable
final class EditModel {
    enum Tool: String, CaseIterable, Identifiable {
        case crop, floor, align, scale

        var id: Self { self }
    }

    /// «Масштаб»: how the real size is given.
    enum ScaleMethod: String, CaseIterable, Identifiable {
        /// Two points on the model and what a tape says between them.
        case points
        /// The whole model's size along one axis.
        case size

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
        /// The three floor points are almost on one line: they say nothing about the floor.
        case pointsOnALine
    }

    let item: LibraryScan
    let library: ScanLibrary
    private(set) var phase: Phase = .loading
    private(set) var source: TriangleMesh?
    private(set) var mesh: TriangleMesh?
    private(set) var history = EditHistory()
    /// The current model's bounds (meters).
    private(set) var bounds = MeshCore.BoundingBox(min: .zero, max: .zero)
    var tool: Tool {
        didSet { if tool != oldValue { points = [] } }
    }
    /// The crop box while handles move; equals `bounds` when nothing is pending.
    var box = MeshCore.BoundingBox(min: .zero, max: .zero)
    /// The floor cut's height (meters, world Y).
    var floorHeight: Float = 0
    private(set) var detectedFloor: Float?
    var scaleMethod: ScaleMethod = .points {
        didSet { if scaleMethod != oldValue { points = [] } }
    }
    var scaleAxis: ModelAxis = .y
    /// Marked on the model's surface: up to two for «Масштаб», three for «Вирівняти». Any edit clears
    /// them: they belong to the model as it was.
    private(set) var points: [SIMD3<Float>] = []
    private(set) var isWorking = false
    var refusal: Refusal?

    let camera = OrbitCamera()
    let scene = ViewerScene()
    @ObservationIgnored private var visual: ModelVisual?
    @ObservationIgnored private var floorTask: Task<Void, Never>?

    init(item: LibraryScan, library: ScanLibrary, tool: Tool = .crop) {
        self.item = item
        self.library = library
        self.tool = tool
    }

    var hasChanges: Bool { !history.isEmpty }
    var canUndo: Bool { history.canUndo && !isWorking }
    var canRedo: Bool { history.canRedo && !isWorking }

    /// Whether the model's millimetres are real: measured, or set here from a real distance.
    var hasRealSize: Bool {
        item.availableModel?.hasRealSize != false || history.setsScale
    }

    /// How many points the current tool takes; 0 when a tap marks nothing.
    var pointLimit: Int {
        switch tool {
        case .align: 3
        case .scale: scaleMethod == .points ? 2 : 0
        case .crop, .floor: 0
        }
    }

    /// The straight distance between the two scale points, millimetres in the model's own size.
    var pointDistance: Double? {
        guard tool == .scale, points.count == 2 else { return nil }
        return Double(simd_distance(points[0], points[1])) * 1_000
    }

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
            frameModel(keepingDirection: false)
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
        guard abs(factor - 1) > 1e-4 || !hasRealSize else { return }
        await apply(.scale(factor: factor, pivot: base))
    }

    // MARK: Points

    /// Marks the point of the model under a tap (view coordinates). With every point placed, the
    /// nearest one moves there. False when the tap missed the model.
    @discardableResult
    func mark(at location: CGPoint) -> Bool {
        guard !isWorking, pointLimit > 0, let mesh, let ray = camera.projection.ray(through: location),
              let distance = MeshRaycast.nearestHit(in: mesh, origin: ray.origin, direction: ray.direction)
        else { return false }
        mark(ray.origin + ray.direction * distance)
        return true
    }

    func mark(_ point: SIMD3<Float>) {
        guard pointLimit > 0 else { return }
        if points.count < pointLimit {
            points.append(point)
        } else if let nearest = points.indices.min(by: { simd_distance(points[$0], point) < simd_distance(points[$1], point) }) {
            points[nearest] = point
        }
    }

    func clearPoints() {
        points = []
    }

    /// Scales the model so the two marked points are `millimetres` apart, about the centre of its base.
    func scalePoints(toMillimetres millimetres: Double) async {
        guard points.count == 2,
              let factor = KnownDistance.scaleFactor(from: points[0], to: points[1], millimetres: millimetres)
        else { return }
        // The exact size is worth recording even when the model already has it: the size becomes real.
        guard abs(factor - 1) > 1e-6 || !hasRealSize else { return }
        await apply(.scale(factor: factor, pivot: base))
    }

    /// Turns the model so the plane through the three marked points is level and under it.
    func levelToPoints() async {
        guard points.count == 3 else { return }
        guard let rotation = GroundAlignment.rotation(points[0], points[1], points[2], centre: bounds.center) else {
            refusal = .pointsOnALine
            points = []
            return
        }
        guard rotation.angle > 1e-4 else {
            points = []
            return
        }
        await apply(.rotate(rotation, pivot: bounds.center))
    }

    /// A quarter turn about an axis through the model's centre.
    func quarterTurn(about axis: ModelAxis) async {
        var direction = SIMD3<Float>.zero
        direction[axis.rawValue] = 1
        await apply(.rotate(Rotation(axis: direction, angle: .pi / 2), pivot: bounds.center))
    }

    /// The centre of the model's base: scaling about it leaves the model standing where it was.
    private var base: SIMD3<Float> {
        SIMD3(bounds.center.x, bounds.min.y, bounds.center.z)
    }

    func undo() async {
        guard canUndo, let source, let edit = history.applied.last else { return }
        history.undo()
        await recompute(from: source, reframes: edit.changesFraming)
    }

    func redo() async {
        guard canRedo, let source else { return }
        history.redo()
        await recompute(from: source, reframes: history.applied.last?.changesFraming == true)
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
        let newEntry = Self.entry(
            for: mesh, editing: entry, scale: history.scaleFactor, setsScale: history.setsScale, now: Date())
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
    nonisolated static let pipelineSuffix = ModelStep.edit.rawValue

    /// The manifest entry of an edited version: same quality, `<pipeline>+edit`, measured again. A
    /// model of unknown size stays so until the editor sets its scale.
    nonisolated static func entry(
        for mesh: TriangleMesh, editing source: ModelEntry, scale: Float, setsScale: Bool = false, now: Date
    ) -> ModelEntry {
        let size = mesh.bounds?.size ?? .zero
        let pipeline = source.pipelineVersion(after: .edit)
        return ModelEntry(
            path: "", quality: source.quality, pipelineVersion: pipeline, createdAt: now,
            triangles: mesh.triangleCount,
            dimensionsMillimetres: Dimensions(x: Double(size.x) * 1_000, y: Double(size.y) * 1_000, z: Double(size.z) * 1_000),
            accuracyMillimetres: source.accuracyMillimetres.map { $0 * Double(scale) },
            textureSize: source.textureSize,
            scale: setsScale && !source.hasRealSize ? .reference : source.scale)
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
        show(result, reframes: edit.changesFraming)
    }

    private func recompute(from source: TriangleMesh, reframes: Bool) async {
        isWorking = true
        defer { isWorking = false }
        let history = history
        let result = await Task.detached(priority: .userInitiated) { history.apply(to: source).compacted() }.value
        show(result, reframes: reframes)
    }

    /// `reframes`: the model turned or changed its size, so the camera finds it again.
    private func show(_ result: TriangleMesh, reframes: Bool) {
        mesh = result
        points = []
        try? visual?.update(result)
        Task { await scene.updateShadow() }
        adopt(result)
        if reframes { frameModel(keepingDirection: true) }
    }

    /// The whole model with a little room around it for the crop box and its handles.
    private func frameModel(keepingDirection: Bool) {
        guard let visual else { return }
        let aspect = camera.viewSize.height > 0 ? Float(camera.viewSize.width / camera.viewSize.height) : 0.5
        let padding = (visual.bounds.max - visual.bounds.min) * 0.15
        let lower = visual.bounds.min - padding, upper = visual.bounds.max + padding
        if keepingDirection {
            camera.reframe(min: lower, max: upper, aspect: aspect)
        } else {
            camera.frame(min: lower, max: upper, aspect: aspect)
        }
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
