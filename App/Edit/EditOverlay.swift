import LidarkaUI
import MeshCore
import SwiftUI
import simd

/// One face of the crop box: its axis and side.
enum CropFace: String, CaseIterable, Identifiable {
    case left, right, bottom, top, back, front

    var id: Self { self }

    var axis: ModelAxis {
        switch self {
        case .left, .right: .x
        case .bottom, .top: .y
        case .back, .front: .z
        }
    }

    /// +1 for the face on the axis's positive side.
    var sign: Float {
        switch self {
        case .right, .top, .front: 1
        case .left, .bottom, .back: -1
        }
    }

    /// The outward direction, a unit vector.
    var direction: SIMD3<Float> {
        var vector = SIMD3<Float>.zero
        vector[axis.rawValue] = sign
        return vector
    }

    func center(of box: MeshCore.BoundingBox) -> SIMD3<Float> {
        var point = box.center
        point[axis.rawValue] = sign > 0 ? box.max[axis.rawValue] : box.min[axis.rawValue]
        return point
    }

    /// The box with this face moved outwards by `distance` (meters; negative moves it in), kept
    /// inside `limits` and at least `minimum` thick.
    func moving(_ box: MeshCore.BoundingBox, by distance: Float, within limits: MeshCore.BoundingBox, minimum: Float) -> MeshCore.BoundingBox {
        var result = box
        let index = axis.rawValue
        if sign > 0 {
            result.max[index] = min(max(box.max[index] + distance, box.min[index] + minimum), limits.max[index])
        } else {
            result.min[index] = max(min(box.min[index] - distance, box.max[index] - minimum), limits.min[index])
        }
        return result
    }
}

/// What the editor draws over the model (sheet 14): the crop box with a handle per face (axis
/// colour and letter, dragged along its axis), or the floor plane. Positions come from the same
/// projection as the RealityKit camera, so they sit on the model.
struct EditOverlay: View {
    let model: EditModel
    let units: UnitsSetting

    @State private var lastTranslation: CGSize = .zero

    var body: some View {
        let projection = model.camera.projection
        let drawing = self.drawing(projection: projection)
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                drawing.draw(in: &context)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            if model.tool == .crop, !model.isWorking {
                ForEach(CropFace.allCases) { face in
                    handle(face, projection: projection)
                }
            }
        }
    }

    // MARK: Drawing

    /// Lines and shapes in view coordinates, computed outside the canvas.
    struct Drawing {
        var edges: [(CGPoint, CGPoint)] = []
        var dashed = false
        var arrows: [(from: CGPoint, to: CGPoint, color: Color)] = []
        var floor: [CGPoint] = []
        var lineColor = Color(.fgPrimary, theme: .capture)
        var floorColor = Color(.axisY, theme: .capture)

        func draw(in context: inout GraphicsContext) {
            var path = Path()
            for (from, to) in edges {
                path.move(to: from)
                path.addLine(to: to)
            }
            context.stroke(
                path, with: .color(lineColor.opacity(dashed ? 0.5 : 0.9)),
                style: StrokeStyle(lineWidth: 1.5, dash: dashed ? [4, 4] : []))
            for arrow in arrows {
                var line = Path()
                line.move(to: arrow.from)
                line.addLine(to: arrow.to)
                context.stroke(line, with: .color(arrow.color), lineWidth: 2.5)
                let grip = CGRect(x: arrow.from.x - 5, y: arrow.from.y - 5, width: 10, height: 10)
                context.fill(Path(ellipseIn: grip), with: .color(arrow.color))
            }
            if floor.count == 4 {
                var plane = Path()
                plane.addLines(floor)
                plane.closeSubpath()
                context.fill(plane, with: .color(floorColor.opacity(0.28)))
                context.stroke(plane, with: .color(floorColor), lineWidth: 1.5)
            }
        }
    }

    private func drawing(projection: OrbitProjection) -> Drawing {
        var drawing = Drawing()
        switch model.tool {
        case .crop:
            drawing.edges = edges(of: model.box, projection: projection)
            let box = model.box
            for face in CropFace.allCases {
                let start = face.center(of: box)
                guard let from = projection.project(start),
                      let to = projection.project(start + face.direction * arrowLength(box))
                else { continue }
                drawing.arrows.append((from, to, Color(face.axis.token, theme: .capture)))
            }
        case .floor:
            let bounds = model.bounds
            let margin = bounds.size * 0.08
            let y = model.floorHeight
            drawing.floor = [
                SIMD3(bounds.min.x - margin.x, y, bounds.min.z - margin.z),
                SIMD3(bounds.max.x + margin.x, y, bounds.min.z - margin.z),
                SIMD3(bounds.max.x + margin.x, y, bounds.max.z + margin.z),
                SIMD3(bounds.min.x - margin.x, y, bounds.max.z + margin.z),
            ].compactMap { projection.project($0) }
        case .scale:
            drawing.edges = edges(of: model.bounds, projection: projection)
            drawing.dashed = true
        }
        return drawing
    }

    private func edges(of box: MeshCore.BoundingBox, projection: OrbitProjection) -> [(CGPoint, CGPoint)] {
        let corners = (0..<8).map { index -> CGPoint? in
            let point = SIMD3<Float>(
                index & 1 == 0 ? box.min.x : box.max.x,
                index & 2 == 0 ? box.min.y : box.max.y,
                index & 4 == 0 ? box.min.z : box.max.z)
            return projection.project(point)
        }
        let pairs = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        return pairs.compactMap { a, b in
            guard let from = corners[a], let to = corners[b] else { return nil }
            return (from, to)
        }
    }

    private func arrowLength(_ box: MeshCore.BoundingBox) -> Float {
        max(simd_length(box.size) * 0.12, 0.01)
    }

    // MARK: Handles

    @ViewBuilder
    private func handle(_ face: CropFace, projection: OrbitProjection) -> some View {
        let box = model.box
        let tip = face.center(of: box) + face.direction * arrowLength(box)
        if let point = projection.project(tip) {
            AxisBadge(face.axis, filled: true)
                .frame(width: ControlMetrics.touchTarget, height: ControlMetrics.touchTarget)
                .contentShape(.circle)
                .position(point)
                .gesture(drag(face, projection: projection))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(ViewerL10n.title(of: face)))
                .accessibilityValue(Text(verbatim: ViewerFormat.length(
                    millimetres: Double(box.size[face.axis.rawValue]) * 1_000, units: units)))
                .accessibilityHint(Text(ViewerL10n.cropHandleHint))
                .accessibilityAdjustableAction { direction in
                    let step = max(model.bounds.size[face.axis.rawValue] * 0.05, 0.001)
                    let distance: Float = direction == .increment ? step : -step
                    model.box = face.moving(model.box, by: distance, within: model.bounds, minimum: minimumThickness(face))
                    Task { await model.commitCrop() }
                }
        }
    }

    private func drag(_ face: CropFace, projection: OrbitProjection) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let delta = CGSize(
                    width: value.translation.width - lastTranslation.width,
                    height: value.translation.height - lastTranslation.height)
                lastTranslation = value.translation
                let distance = projection.worldDistance(along: face.direction, at: face.center(of: model.box), for: delta)
                model.box = face.moving(model.box, by: distance, within: model.bounds, minimum: minimumThickness(face))
            }
            .onEnded { _ in
                lastTranslation = .zero
                Task { await model.commitCrop() }
            }
    }

    /// The box never gets thinner than 2 % of the model (or a millimetre).
    private func minimumThickness(_ face: CropFace) -> Float {
        max(model.bounds.size[face.axis.rawValue] * 0.02, 0.001)
    }
}
