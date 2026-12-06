import Foundation
import MeshCore

/// Spike S-AI-3's yardstick: a space cleanup of a `SyntheticRoom` scan measured against the room's
/// ground truth (the tests' numbers and `lidarka-cleanup --space --synthetic`'s).
public struct SpaceCleanupTruth: Sendable {
    public struct PartArea: Equatable, Sendable {
        public var total: Float = 0
        public var removed: Float = 0
        public var share: Float { total > 0 ? removed / total : 0 }
    }

    /// Per part of the input (debris is `.floater`): its area and how much of it went.
    public var parts: [SyntheticRoom.Part: PartArea] = [:]
    /// The walls', floor's and ceiling's distance to their true planes (area-weighted RMS of the
    /// vertices, metres), away from corners (5 cm), before and after; and of the fills.
    public var rmsBefore: Float = 0
    public var rmsAfter: Float = 0
    public var fillRMS: Float = 0
    /// m² of fills away from the room's planes (the corridor's walls and floor).
    public var fillsElsewhere: Float = 0
    /// Per `room.holes`: covered after the cleanup (none is before).
    public var holesFilled: [Bool] = []
    public var windowFilled = false
    public var doorwayFilled = false
    /// The skirting board's and the frame's faces: mean offset from their wall (metres), before and after.
    public var skirtingBefore: Float = 0
    public var skirtingAfter: Float = 0
    public var frameBefore: Float = 0
    public var frameAfter: Float = 0

    public func removedShare(_ wanted: Set<SyntheticRoom.Part>) -> Float {
        var total: Float = 0, removed: Float = 0
        for (part, area) in parts where wanted.contains(part) {
            total += area.total
            removed += area.removed
        }
        return total > 0 ? removed / total : 0
    }

    public static let furniture: Set<SyntheticRoom.Part> = [.table, .box, .sofa, .skirting, .frame, .corridor]
    public static let structure: Set<SyntheticRoom.Part> = [.floor, .ceiling, .wall]

    public var lines: [String] {
        func percent(_ value: Float) -> String { String(format: "%.1f %%", value * 100) }
        func mm(_ value: Float) -> String { String(format: "%.1f mm", value * 1000) }
        let perPart = SyntheticRoom.Part.allCases.compactMap { part -> String? in
            guard let area = parts[part], area.total > 0 else { return nil }
            return "\(part) \(String(format: "%.2f", area.total)) m² −\(percent(area.share))"
        }
        return [
            "removed per part: " + perPart.joined(separator: ", "),
            "person \(percent(removedShare([.person]))), debris \(percent(removedShare([.floater]))) removed; furniture \(percent(removedShare(Self.furniture))), structure \(percent(removedShare(Self.structure))) removed by mistake",
            "structure RMS to the true planes \(mm(rmsBefore)) → \(mm(rmsAfter)); fills \(mm(fillRMS)) (\(String(format: "%.2f", fillsElsewhere)) m² of them in the corridor)",
            "holes filled \(holesFilled.filter { $0 }.count) / \(holesFilled.count); window \(windowFilled ? "FILLED" : "left open"), doorway \(doorwayFilled ? "FILLED" : "left open")",
            "skirting \(mm(skirtingBefore)) → \(mm(skirtingAfter)) proud, frame \(mm(frameBefore)) → \(mm(frameAfter))",
        ]
    }

    public static func measure(room: SyntheticRoom, scan: SyntheticRoom.Scan, result: SpaceCleanup.Result) -> SpaceCleanupTruth {
        var truth = SpaceCleanupTruth()
        let input = scan.mesh
        let centres = (0..<input.triangleCount).map { t -> SIMD3<Float> in
            let (a, b, c) = input.triangle(t)
            return (a + b + c) / 3
        }
        var part = room.nearestParts(to: Array(centres[..<scan.floaterStart]))
        part += [SyntheticRoom.Part](repeating: .floater, count: input.triangleCount - scan.floaterStart)
        for t in 0..<input.triangleCount {
            let (a, b, c) = input.triangle(t)
            let area = length(cross(b - a, c - a)) / 2
            truth.parts[part[t], default: PartArea()].total += area
            if !result.keep[t] { truth.parts[part[t], default: PartArea()].removed += area }
        }

        // Flatness: kept structure triangles before and after (the cleaned mesh keeps their order).
        func truePlane(_ part: SyntheticRoom.Part, _ p: SIMD3<Float>) -> SyntheticRoom.Plane? {
            room.planes.filter { $0.part == part }.min { abs($0.distance(p)) < abs($1.distance(p)) }
        }
        func awayFromCorners(_ p: SIMD3<Float>, _ plane: SyntheticRoom.Plane) -> Bool {
            !room.planes.contains { $0 != plane && abs($0.distance(p)) < 0.05 }
        }
        var before: (sum: Float, area: Float) = (0, 0), after: (sum: Float, area: Float) = (0, 0)
        var kept = 0
        for t in 0..<input.triangleCount {
            defer { if result.keep[t] { kept += 1 } }
            guard result.keep[t], Self.structure.contains(part[t]), let plane = truePlane(part[t], centres[t]),
                  awayFromCorners(centres[t], plane) else { continue }
            let (a, b, c) = input.triangle(t)
            let area = length(cross(b - a, c - a)) / 2
            before.sum += area * (pow(plane.distance(a), 2) + pow(plane.distance(b), 2) + pow(plane.distance(c), 2)) / 3
            before.area += area
            let (x, y, z) = result.mesh.triangle(kept)
            after.sum += area * (pow(plane.distance(x), 2) + pow(plane.distance(y), 2) + pow(plane.distance(z), 2)) / 3
            after.area += area
        }
        truth.rmsBefore = before.area > 0 ? (before.sum / before.area).squareRoot() : 0
        truth.rmsAfter = after.area > 0 ? (after.sum / after.area).squareRoot() : 0
        var fills: (sum: Float, area: Float) = (0, 0)
        let fillStart = result.mesh.triangleCount - result.addedTriangles
        for t in fillStart..<result.mesh.triangleCount {
            let (a, b, c) = result.mesh.triangle(t)
            let area = length(cross(b - a, c - a)) / 2
            guard let plane = room.planes.min(by: { abs($0.distance((a + b + c) / 3)) < abs($1.distance((a + b + c) / 3)) }),
                  abs(plane.distance((a + b + c) / 3)) < 0.1 else {
                truth.fillsElsewhere += area  // the corridor's: no room plane there
                continue
            }
            fills.sum += area * (pow(plane.distance(a), 2) + pow(plane.distance(b), 2) + pow(plane.distance(c), 2)) / 3
            fills.area += area
        }
        truth.fillRMS = fills.area > 0 ? (fills.sum / fills.area).squareRoot() : 0

        // Holes, the window, the doorway: is their centre covered now?
        func covered(_ p: SIMD3<Float>, normal: SIMD3<Float>) -> Bool {
            for t in 0..<result.mesh.triangleCount {
                let (a, b, c) = result.mesh.triangle(t)
                if covers(a, b, c, p, normal: normal) { return true }
            }
            return false
        }
        truth.holesFilled = room.holes.map { covered($0.centre, normal: $0.normal) }
        if let window = room.window { truth.windowFilled = covered(window.centre, normal: window.normal) }
        let door = SyntheticRoom.doorway
        truth.doorwayFilled = covered(
            SIMD3((door.x.lowerBound + door.x.upperBound) / 2, door.top / 2, SyntheticRoom.size.z / 2), normal: SIMD3(0, 0, -1))

        // Relief: the skirting's and the frame's faces (facing away from their wall).
        func offsets(_ wanted: SyntheticRoom.Part, wall: SyntheticRoom.Plane) -> (Float, Float) {
            var sum: (before: Float, after: Float, area: Float) = (0, 0, 0)
            var kept = 0
            for t in 0..<input.triangleCount {
                defer { if result.keep[t] { kept += 1 } }
                guard result.keep[t], part[t] == wanted else { continue }
                let (a, b, c) = input.triangle(t)
                let n = cross(b - a, c - a)
                guard dot(normalized(n), wall.normal) > 0.9 else { continue }
                let area = length(n) / 2
                let (x, y, z) = result.mesh.triangle(kept)
                sum.before += area * wall.distance((a + b + c) / 3)
                sum.after += area * wall.distance((x + y + z) / 3)
                sum.area += area
            }
            return sum.area > 0 ? (sum.before / sum.area, sum.after / sum.area) : (0, 0)
        }
        (truth.skirtingBefore, truth.skirtingAfter) = offsets(.skirting, wall: room.planes[2])
        (truth.frameBefore, truth.frameAfter) = offsets(.frame, wall: room.planes[3])
        return truth
    }

    /// Whether the triangle covers `p` seen along `normal` (within 3 cm of it).
    static func covers(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ p: SIMD3<Float>, normal: SIMD3<Float>) -> Bool {
        let n = cross(b - a, c - a)
        let size = length(n)
        guard size > 1e-10, abs(dot(n / size, normal)) > 0.5, abs(dot(n / size, p - a)) < 0.03 else { return false }
        let q = p - dot(n / size, p - a) * (n / size)
        let s0 = dot(cross(b - a, q - a), n), s1 = dot(cross(c - b, q - b), n), s2 = dot(cross(a - c, q - c), n)
        // On an edge counts for both triangles (rounding must not drop it from both).
        let slack = 1e-5 * dot(n, n)
        return (s0 >= -slack && s1 >= -slack && s2 >= -slack) || (s0 <= slack && s1 <= slack && s2 <= slack)
    }
}
