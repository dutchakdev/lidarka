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

/// What the editor draws over the model (sheet 14): the crop box (hidden edges dashed) with a
/// handle on each face turned to the camera — a grip in the axis colour, an arrow, the axis letter
/// on a disc, dragged along its axis — or the floor plane, or the points marked for «Вирівняти» and
/// «Масштаб» (S18: two points, the line between them and its length). Orbiting brings the other faces
/// round.
/// Positions come from the same projection as the RealityKit camera, so they sit on the model.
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
                ForEach(CropFace.allCases.filter { Self.faces(camera: projection.pose.eye, $0, of: model.box) }) { face in
                    handle(face, projection: projection)
                }
            }
            if let distance = model.pointDistance, model.hasRealSize, drawing.points.count == 2 {
                let (a, b) = (drawing.points[0], drawing.points[1])
                Text(verbatim: ViewerFormat.length(millimetres: distance, units: units, extraDigits: 1))
                    .font(Typography.headline.monospacedDigit())
                    .foregroundStyle(.token(.fgPrimary))
                    .padding(.horizontal, Spacing.x3)
                    .padding(.vertical, Spacing.x2)
                    .glassPanel(in: .capsule)
                    .fixedSize()
                    .position(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - Spacing.x8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: Drawing

    /// Lines and shapes in view coordinates, computed outside the canvas.
    struct Drawing {
        /// Box edges; `hidden` ones (behind the box) are dashed.
        var edges: [(from: CGPoint, to: CGPoint, hidden: Bool)] = []
        /// All edges dashed (the scale tool's outline).
        var dashed = false
        /// From the face's grip to its badge.
        var arrows: [(from: CGPoint, to: CGPoint, color: Color)] = []
        var floor: [CGPoint] = []
        /// Marked points, joined in order; three make a filled triangle.
        var points: [CGPoint] = []
        var lineColor = Color(.fgPrimary, theme: .capture)
        var floorColor = Color(.axisY, theme: .capture)
        var pointColor = Color(.accent, theme: .capture)
        var coreColor = Color(.bgCapture, theme: .capture)

        static let badgeRadius: CGFloat = 12
        static let gripLength: CGFloat = 22
        static let gripWidth: CGFloat = 9
        static let pointRadius: CGFloat = 7

        func draw(in context: inout GraphicsContext) {
            var solid = Path()
            var hidden = Path()
            for edge in edges {
                if edge.hidden || dashed {
                    hidden.move(to: edge.from)
                    hidden.addLine(to: edge.to)
                } else {
                    solid.move(to: edge.from)
                    solid.addLine(to: edge.to)
                }
            }
            context.stroke(solid, with: .color(lineColor.opacity(0.9)), lineWidth: 1.5)
            context.stroke(hidden, with: .color(lineColor.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

            for arrow in arrows {
                let dx = arrow.to.x - arrow.from.x, dy = arrow.to.y - arrow.from.y
                let length = max(hypot(dx, dy), 0.001)
                let direction = CGPoint(x: dx / length, y: dy / length)
                let normal = CGPoint(x: -direction.y, y: direction.x)
                // The grip: a capsule across the arrow, on the face.
                var grip = Path()
                grip.move(to: CGPoint(x: arrow.from.x - normal.x * Self.gripLength / 2, y: arrow.from.y - normal.y * Self.gripLength / 2))
                grip.addLine(to: CGPoint(x: arrow.from.x + normal.x * Self.gripLength / 2, y: arrow.from.y + normal.y * Self.gripLength / 2))
                context.stroke(grip, with: .color(arrow.color), style: StrokeStyle(lineWidth: Self.gripWidth, lineCap: .round))
                // The arrow, ending at the badge's edge.
                let tip = CGPoint(x: arrow.to.x - direction.x * (Self.badgeRadius + 2), y: arrow.to.y - direction.y * (Self.badgeRadius + 2))
                var line = Path()
                line.move(to: arrow.from)
                line.addLine(to: tip)
                let head: CGFloat = 8
                for side in [-1.0, 1.0] {
                    line.move(to: tip)
                    line.addLine(to: CGPoint(
                        x: tip.x - direction.x * head + normal.x * head * 0.7 * side,
                        y: tip.y - direction.y * head + normal.y * head * 0.7 * side))
                }
                context.stroke(line, with: .color(arrow.color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
            if floor.count == 4 {
                var plane = Path()
                plane.addLines(floor)
                plane.closeSubpath()
                context.fill(plane, with: .color(floorColor.opacity(0.28)))
                context.stroke(plane, with: .color(floorColor), lineWidth: 1.5)
            }
            drawPoints(in: &context)
        }

        /// The marks: discs in the accent with a dark core, so they read on light and dark models.
        private func drawPoints(in context: inout GraphicsContext) {
            if points.count > 1 {
                var line = Path()
                line.addLines(points)
                if points.count == 3 {
                    line.closeSubpath()
                    context.fill(line, with: .color(floorColor.opacity(0.28)))
                }
                context.stroke(line, with: .color(coreColor.opacity(0.6)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                context.stroke(line, with: .color(lineColor), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            for point in points {
                let disc = { (radius: CGFloat) in
                    Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
                }
                context.fill(disc(Self.pointRadius + 2), with: .color(coreColor))
                context.fill(disc(Self.pointRadius), with: .color(pointColor))
                context.fill(disc(2), with: .color(coreColor))
            }
        }
    }

    /// A face's handle shows when the face is turned to the camera.
    static func faces(camera eye: SIMD3<Float>, _ face: CropFace, of box: MeshCore.BoundingBox) -> Bool {
        simd_dot(face.direction, eye - face.center(of: box)) > 0
    }

    private func drawing(projection: OrbitProjection) -> Drawing {
        var drawing = Drawing()
        switch model.tool {
        case .crop:
            drawing.edges = edges(of: model.box, projection: projection)
            let box = model.box
            for face in CropFace.allCases where Self.faces(camera: projection.pose.eye, face, of: box) {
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
        case .align:
            drawing.points = model.points.compactMap { projection.project($0) }
        case .scale where model.scaleMethod == .points:
            drawing.points = model.points.compactMap { projection.project($0) }
        case .scale:
            drawing.edges = edges(of: model.bounds, projection: projection)
            drawing.dashed = true
        }
        return drawing
    }

    /// The box's twelve edges on screen. Seen from outside, the three edges at the corner farthest
    /// from the camera are the hidden ones.
    private func edges(of box: MeshCore.BoundingBox, projection: OrbitProjection) -> [(from: CGPoint, to: CGPoint, hidden: Bool)] {
        let points = (0..<8).map { index in
            SIMD3<Float>(
                index & 1 == 0 ? box.min.x : box.max.x,
                index & 2 == 0 ? box.min.y : box.max.y,
                index & 4 == 0 ? box.min.z : box.max.z)
        }
        let eye = projection.pose.eye
        let inside = (0..<3).allSatisfy { eye[$0] >= box.min[$0] && eye[$0] <= box.max[$0] }
        let farthest = inside ? nil : points.indices.max { simd_distance(points[$0], eye) < simd_distance(points[$1], eye) }
        let corners = points.map { projection.project($0) }
        let pairs = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        return pairs.compactMap { a, b in
            guard let from = corners[a], let to = corners[b] else { return nil }
            return (from, to, a == farthest || b == farthest)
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
                .accessibilityValue(Text(verbatim: model.measure(
                    box.size[face.axis.rawValue], of: model.bounds.size[face.axis.rawValue], units: units)))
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
