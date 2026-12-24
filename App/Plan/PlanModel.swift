import Foundation
import MeshCore
import Observation
import ScanCore
import UIKit

/// The plan's state: the model turned square to the sheet (`PlanMaker`), the side it is seen from, the
/// cut, and the files. Drawing runs off the main actor, one at a time; the latest choice wins.
@MainActor @Observable
final class PlanModel {
    enum Phase: Equatable {
        case loading
        case ready
        /// The model can't be read as a mesh.
        case failed
    }

    enum Format: String, CaseIterable, Identifiable, Sendable {
        case png, pdf, dxf

        var id: Self { self }
    }

    let viewer: ViewerModel
    private(set) var phase: Phase = .loading
    /// nil while the first one is drawn, or when the cut leaves nothing.
    private(set) var plan: ModelPlan?
    private(set) var isDrawing = false
    var side: PlanSide = .top {
        didSet { if side != oldValue { redraw() } }
    }
    /// Each side's own cut, meters from the far end (`PlanMaker.depth`); none: the whole model.
    private var cuts: [PlanSide: Float] = [:]
    var showsPicture = true
    var format: Format = .pdf

    @ObservationIgnored private var maker: PlanMaker?
    @ObservationIgnored private var texture: RGBAImage?
    @ObservationIgnored private var isWanted = false
    @ObservationIgnored private var drawingTask: Task<Void, Never>?
    @ObservationIgnored private let folder = FileManager.default.temporaryDirectory
        .appending(path: "plan-\(UUID().uuidString)", directoryHint: .isDirectory)

    init(viewer: ViewerModel) {
        self.viewer = viewer
    }

    var hasRealSize: Bool { viewer.facts.hasRealSize }
    var name: String { viewer.item?.manifest.name ?? "" }

    var cut: Float? {
        get { cuts[side] }
        set {
            guard cuts[side] != newValue else { return }
            cuts[side] = newValue
            redraw()
        }
    }

    /// The model's depth along the view: how far a cut can go.
    var depth: Float { maker?.depth(side) ?? 0 }

    // MARK: Loading

    private struct Prepared: Sendable {
        var maker: PlanMaker
        var texture: RGBAImage?
    }

    /// Reads the viewer's model. Called again after the editor saved another version.
    func load() async {
        phase = .loading
        plan = nil
        guard case .mesh(let mesh)? = try? await viewer.loadedGeometry(),
              let prepared = await Task.detached(priority: .userInitiated, operation: { Self.prepare(mesh) }).value
        else {
            Log.viewer.warning("plan_unavailable")
            phase = .failed
            return
        }
        maker = prepared.maker
        texture = prepared.texture
        cuts = [:]
        for side in PlanSide.allCases {
            cuts[side] = prepared.maker.suggestedCut(side, isMetric: hasRealSize)
        }
        phase = .ready
        redraw()
    }

    /// 2K of texture: a printed A4 shows no more.
    nonisolated private static func prepare(_ mesh: TriangleMesh) -> Prepared? {
        guard let maker = PlanMaker(mesh) else { return nil }
        let texture = mesh.uvs == nil ? nil : mesh.material?.baseColorTexture
            .flatMap { ImageCoding.cgImage(from: $0.data, maxPixelSide: 2_048) }
            .flatMap(ImageCoding.rgba)
        return Prepared(maker: maker, texture: texture)
    }

    /// Turns the cut on where it is most use (a storey's height, else the middle), or off.
    func setCut(_ isOn: Bool) {
        cut = isOn ? maker?.suggestedCut(side, isMetric: hasRealSize) ?? depth / 2 : nil
    }

    // MARK: Drawing

    private func redraw() {
        isWanted = true
        guard !isDrawing, maker != nil else { return }
        isDrawing = true
        drawingTask = Task {
            while isWanted, let maker {
                isWanted = false
                let (side, cut, texture) = (side, cut, texture)
                let made = await Task.detached(priority: .userInitiated) {
                    maker.plan(side, cut: cut, texture: texture)
                }.value
                // An older side's drawing never shows under the new side's name.
                if side == self.side { plan = made }
            }
            isDrawing = false
        }
    }

    /// Waits until the drawing shows the latest side and cut.
    func waitUntilDrawn() async {
        while isDrawing { await drawingTask?.value }
    }

    func drawing(_ plan: ModelPlan, units: UnitsSetting) -> PlanDrawing {
        PlanDrawing(
            plan: plan, showsPicture: showsPicture,
            dimensions: hasRealSize ? PlanDrawing.Dimensions(
                width: PlanFormat.length(meters: plan.width, units: units),
                height: PlanFormat.length(meters: plan.height, units: units)) : nil,
            area: hasRealSize && plan.side == .top ? plan.room.flatMap { PlanFormat.area(squareMeters: $0.area, units: units) } : nil)
    }

    // MARK: Files

    /// Writes the plan in the chosen format and returns the file. A cut still being drawn is waited for:
    /// the file shows what its title says.
    func export(units: UnitsSetting, now: Date = AppClock.now) async throws -> URL {
        await waitUntilDrawn()
        try Task.checkCancellation()
        guard let plan else { throw CocoaError(.fileWriteUnknown) }
        let (format, hasRealSize, folder) = (format, hasRealSize, folder)
        let drawing = drawing(plan, units: units)
        let view = [String(localized: PlanL10n.view(of: plan.side)), cut.map { cutText($0, units: units) }]
            .compactMap { $0 }.joined(separator: " · ")
        let sheet = PlanSheet(planWidth: plan.width, planHeight: plan.height, isMetric: hasRealSize)
        let title = PlanDrawing.Title(
            name: name, view: view,
            scale: sheet?.scale.map { "\(String(localized: PlanL10n.sheetScale($0))) · A4" } ?? String(localized: PlanL10n.notToScale),
            origin: "\(now.formatted(.dateTime.day().month(.abbreviated).year())) · Lidarka")
        let fileName = "\(ExportFileName.make(from: name))-plan-\(plan.side.rawValue).\(format.rawValue)"
        return try await Task.detached(priority: .userInitiated) {
            let data: Data? = switch format {
            case .png: PlanRenderer.image(drawing, longest: 1_000, scale: 3).pngData()
            case .pdf: sheet.map { PlanRenderer.pdf(drawing, sheet: $0, title: title) }
            case .dxf: DXFWriter.write(plan, isMetric: hasRealSize)
            }
            guard let data else { throw ImageCoding.Failure.unencodable }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: fileName)
            try data.write(to: url, options: .atomic)
            return url
        }.value
    }

    /// «Розріз на висоті 1,20 м»; without a real size, as a share of the model.
    func cutText(_ cut: Float, units: UnitsSetting) -> String {
        let value = hasRealSize
            ? PlanFormat.length(meters: Double(cut), units: units)
            : Double(depth > 0 ? cut / depth : 0).formatted(.percent.precision(.fractionLength(0)))
        return String(localized: side == .top ? PlanL10n.cutHeight(value) : PlanL10n.cutDepth(value))
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Lengths and areas on a plan.
enum PlanFormat {
    /// «4,20 м», «144 мм»: rooms read in meters even when the person's unit is millimetres.
    static func length(meters: Double, units: UnitsSetting) -> String {
        let isLong = meters >= 1 && (units == .millimetres || units == .centimetres)
        let shown = isLong ? UnitsSetting.metres : units
        let style = FloatingPointFormatStyle<Double>.number.precision(
            isLong || units == .metres ? .fractionLength(2) : .fractionLength(0...units.fractionDigits))
        return (meters * 1_000 / shown.millimetres).formatted(style) + " " + shown.symbol
    }

    /// «13,0 м²» (square feet with inches); nil for less than a square meter: not a room.
    static func area(squareMeters: Double, units: UnitsSetting) -> String? {
        guard squareMeters >= 1 else { return nil }
        let square = Measurement(value: squareMeters, unit: UnitArea.squareMeters)
        return (units == .inches ? square.converted(to: .squareFeet) : square)
            .formatted(.measurement(
                width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1))))
    }
}
