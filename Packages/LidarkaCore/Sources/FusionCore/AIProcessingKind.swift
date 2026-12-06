import Foundation
import MeshCore

/// What the single «AI-обробка» action does with a scan (spike S-AI-2b): cut out the one object it is
/// of («Вирізати предмет», `ObjectCleanup`), or clean a space (a room, spike S-AI-3).
///
/// `decide(…)` reads the object cleanup's own pass — it is fast, and a space is exactly what it finds
/// no single subject in — and the camera path. A scan is of an **object** when all four hold, else of a
/// **space**:
///
/// 1. **One subject** (`oneSubject`): the cleanup found one thing in an instance in at least
///    `ObjectCleanup.Options.minSubjectShare` (50 %) of all keyframes, by its focus or its consensus.
///    A room's furniture is each in view for a part of the scan only.
/// 2. **Looked at** (`lookedAt`): some of it is near the picture's middle (within `centreRadius` of the
///    picture's diagonal) in at least `minLookedAtShare` of all keyframes. An object scan keeps it in
///    the middle; walking past or panning across a room keeps things at the edges.
/// 3. **Walked around** (`walkedAround`): it was seen from directions at least `minViewSpread` apart
///    (the widest angle between two cameras that see it, at its centre). One scans an object by going
///    around or along it; turning on the spot or panning from one place sees everything from one side.
/// 4. **From outside** (`fromOutside`): the camera stood inside the subject's footprint in fewer than
///    `maxInsideShare` of the keyframes. A «subject» around the camera is a space.
///
/// The subject's size against the scan's extent is reported but decides nothing on its own: a scan cut
/// down with «Обмежити» is all object, and a sofa fills half of a room scan.
public enum AIProcessingKind: String, Codable, CaseIterable, Sendable {
    case object
    case space

    /// The thresholds.
    public struct Rules: Codable, Equatable, Sendable {
        public var minLookedAtShare: Float
        /// Of the picture's diagonal: 0.25 is a disc across half of the picture's height.
        public var centreRadius: Float
        /// Degrees.
        public var minViewSpread: Float
        public var maxInsideShare: Float

        public init(minLookedAtShare: Float = 0.5, centreRadius: Float = 0.25, minViewSpread: Float = 30, maxInsideShare: Float = 0.5) {
            self.minLookedAtShare = minLookedAtShare
            self.centreRadius = centreRadius
            self.minViewSpread = minViewSpread
            self.maxInsideShare = maxInsideShare
        }
    }

    /// The subject's size class, from its box's diagonal: what the owner calls small (≤ 20 cm: a ring
    /// box, a cup), medium (a vase, a shoe, a backpack) and large (≥ 0.8 m: a chair, a sofa).
    public enum SizeClass: String, Codable, CaseIterable, Sendable {
        case small, medium, large

        public init(diagonal: Float) {
            self = diagonal < 0.2 ? .small : diagonal < 0.8 ? .medium : .large
        }
    }

    /// The numbers the decision reads.
    public struct Evidence: Codable, Equatable, Sendable {
        public var keyframes = 0
        /// The object cleanup's outcome and where its target came from.
        public var outcome = ObjectCleanup.Outcome.votedOut
        public var subjectSource = ObjectCleanup.TargetSource.none
        /// The share of all keyframes that found the subject in an instance (the focus', else the
        /// consensus'; the best candidate's when there is no subject), and the share it needs.
        public var subjectShare: Float = 0
        public var subjectNeeded: Float = 0.5
        /// Whether the cleanup kept a subject; the rest is about it and zero when not.
        public var subjectFound = false
        /// Keyframes whose picture's middle shows some of it.
        public var lookedAtShare: Float = 0
        /// Keyframes that show any of it.
        public var visibleShare: Float = 0
        /// The widest angle between two directions it was seen from, at its centre (degrees).
        public var viewSpread: Float = 0
        /// Keyframes whose camera stood inside its footprint (X, Z).
        public var insideShare: Float = 0
        /// Its size (box diagonal, metres) and class, the whole scan's size, and the cameras' median
        /// distance to its centre.
        public var subjectSize: Float?
        public var sizeClass: SizeClass?
        public var sceneSize: Float = 0
        public var viewDistance: Float?
        /// The camera path alone: how far the cameras spread (RMS from their mean, metres) and the
        /// horizontal span of their headings (degrees, 360 for a full turn).
        public var pathSpread: Float = 0
        public var headingSpan: Float = 0

        public init() {}
    }

    public enum Rule: String, Codable, CaseIterable, Sendable {
        case oneSubject = "one_subject"
        case lookedAt = "looked_at"
        case walkedAround = "walked_around"
        case fromOutside = "from_outside"
    }

    /// One rule's verdict on the evidence.
    public struct Check: Codable, Equatable, Sendable {
        public var rule: Rule
        public var passed: Bool
        public var value: Float
        public var threshold: Float

        /// For the lab and the developer (English).
        public var line: String {
            let mark = passed ? "✓" : "✗"
            func percent(_ share: Float) -> String { String(format: "%.0f %%", share * 100) }
            switch rule {
            case .oneSubject:
                return "\(mark) one subject: found in \(percent(value)) of keyframes (needs \(percent(threshold)))"
            case .lookedAt:
                return "\(mark) looked at: in the picture's middle in \(percent(value)) of keyframes (needs \(percent(threshold)))"
            case .walkedAround:
                return "\(mark) walked around: seen from \(String(format: "%.0f", value))° apart (needs \(String(format: "%.0f", threshold))°)"
            case .fromOutside:
                return "\(mark) from outside: the camera inside it in \(percent(value)) of keyframes (at most \(percent(threshold)))"
            }
        }
    }

    public struct Decision: Codable, Equatable, Sendable {
        /// What runs: the override's choice, else the rules'.
        public var kind: AIProcessingKind
        /// What the rules said.
        public var automatic: AIProcessingKind
        public var manual: Bool
        /// The rules in order; after a failed «one subject» the others are not checked.
        public var checks: [Check]
        public var evidence: Evidence

        /// The decision for the lab: a headline and a line per rule, then the numbers.
        public var lines: [String] {
            var lines = ["route: \(kind.rawValue)" + (manual ? " (manual; automatic: \(automatic.rawValue))" : " (automatic)")]
            lines += checks.map { "  " + $0.line }
            let e = evidence
            var numbers = "  "
            if e.subjectFound {
                numbers += String(format: "subject in view in %.0f %% of keyframes", e.visibleShare * 100)
                if let size = e.subjectSize {
                    numbers += String(format: ", %.2f m across (%@) in a scan %.1f m across", size, e.sizeClass?.rawValue ?? "?", e.sceneSize)
                }
                if let distance = e.viewDistance { numbers += String(format: ", seen from %.2f m", distance) }
                numbers += "; "
            }
            numbers += String(format: "cameras spread %.2f m, headings over %.0f°", e.pathSpread, e.headingSpan)
            lines.append(numbers)
            return lines
        }
    }

    /// The rules on the evidence, and an override (the lab's manual choice) on top.
    public static func decide(_ evidence: Evidence, override: AIProcessingKind? = nil, rules: Rules = Rules()) -> Decision {
        var checks = [Check(rule: .oneSubject, passed: evidence.subjectFound, value: evidence.subjectShare, threshold: evidence.subjectNeeded)]
        if evidence.subjectFound {
            checks.append(Check(rule: .lookedAt, passed: evidence.lookedAtShare >= rules.minLookedAtShare, value: evidence.lookedAtShare, threshold: rules.minLookedAtShare))
            checks.append(Check(rule: .walkedAround, passed: evidence.viewSpread >= rules.minViewSpread, value: evidence.viewSpread, threshold: rules.minViewSpread))
            checks.append(Check(rule: .fromOutside, passed: evidence.insideShare <= rules.maxInsideShare, value: evidence.insideShare, threshold: rules.maxInsideShare))
        }
        let automatic: AIProcessingKind = checks.allSatisfy(\.passed) ? .object : .space
        return Decision(kind: override ?? automatic, automatic: automatic, manual: override != nil, checks: checks, evidence: evidence)
    }

    /// The evidence and the decision in one go, from the object cleanup's run.
    public static func decide(
        mesh: TriangleMesh, views: [ObjectCleanupView], result: ObjectCleanup.Result, options: ObjectCleanup.Options = .init(),
        override: AIProcessingKind? = nil, rules: Rules = Rules()
    ) -> Decision {
        decide(evidence(mesh: mesh, views: views, result: result, options: options, rules: rules), override: override, rules: rules)
    }

    /// Gathers the evidence: the cleanup's report, and each keyframe's view of what it kept (the mesh
    /// rendered small; the kept triangles are the subject).
    public static func evidence(
        mesh: TriangleMesh, views: [ObjectCleanupView], result: ObjectCleanup.Result, options: ObjectCleanup.Options = .init(),
        rules: Rules = Rules()
    ) -> Evidence {
        let report = result.report
        var evidence = Evidence()
        let n = views.count
        evidence.keyframes = n
        evidence.outcome = report.outcome
        evidence.subjectSource = report.targetSource
        evidence.subjectNeeded = options.minSubjectShare
        let share = { (count: Int) in n > 0 ? Float(count) / Float(n) : 0 }
        switch report.targetSource {
        case .consensus: evidence.subjectShare = report.consensus?.coverage ?? 0
        case .point: evidence.subjectShare = share(report.viewsUsed)
        case .none: evidence.subjectShare = max(share(report.focusViewsUsed), report.consensus?.coverage ?? 0)
        default: evidence.subjectShare = share(report.focusViewsUsed)
        }
        evidence.sceneSize = mesh.bounds.map { length($0.size) } ?? 0
        let poses = views.map(\.cameraToWorld)
        (evidence.pathSpread, evidence.headingSpan) = path(poses)
        evidence.subjectFound = report.outcome == .kept && report.targetSource != .none
        guard evidence.subjectFound, n > 0, result.keep.count == mesh.triangleCount else { return evidence }

        // The subject: what was kept, its box and its area-weighted centre.
        var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)
        var weighted = SIMD3<Float>.zero, weight: Float = 0
        for t in 0..<mesh.triangleCount where result.keep[t] {
            let (a, b, c) = mesh.triangle(t)
            low = pointwiseMin(low, pointwiseMin(a, pointwiseMin(b, c)))
            high = pointwiseMax(high, pointwiseMax(a, pointwiseMax(b, c)))
            let area = length(cross(b - a, c - a)) / 2
            weighted += (a + b + c) / 3 * area
            weight += area
        }
        guard weight > 0 else { return evidence }
        let centre = weighted / weight
        evidence.subjectSize = length(high - low)
        evidence.sizeClass = SizeClass(diagonal: length(high - low))

        // Per keyframe, from a small render: whether it shows the subject, and near the middle.
        let keep = result.keep
        var looked = 0, visible = 0, inside = 0
        var directions: [SIMD3<Float>] = []
        var distances: [Float] = []
        ObjectCleanup.forEachView(n) { i -> (visible: Bool, centred: Bool) in
            let view = views[i]
            let width = 64, height = max(1, (64 * view.intrinsics.height + view.intrinsics.width / 2) / max(1, view.intrinsics.width))
            let small = view.intrinsics.scaled(toWidth: width, height: height)
            let raster = MeshRasterizer.render(mesh, cameraToWorld: view.cameraToWorld, intrinsics: small)
            let radius = rules.centreRadius * Float(width * width + height * height).squareRoot()
            var seen = false, centred = false
            for y in 0..<height {
                for x in 0..<width {
                    let t = raster.triangle[y * width + x]
                    guard t >= 0, keep[Int(t)] else { continue }
                    seen = true
                    let dx = Float(x) - small.cx, dy = Float(y) - small.cy
                    if dx * dx + dy * dy <= radius * radius {
                        centred = true
                        break
                    }
                }
                if centred { break }
            }
            return (seen, centred)
        } consume: { i, outcome in
            let eye = views[i].cameraToWorld.translation
            if eye.x >= low.x && eye.x <= high.x && eye.z >= low.z && eye.z <= high.z { inside += 1 }
            guard outcome.visible else { return }
            visible += 1
            if outcome.centred { looked += 1 }
            let offset = eye - centre
            let distance = length(offset)
            if distance > 1e-4 {
                directions.append(offset / distance)
                distances.append(distance)
            }
        }
        evidence.lookedAtShare = share(looked)
        evidence.visibleShare = share(visible)
        evidence.insideShare = share(inside)
        var widest: Float = 1
        for i in directions.indices {
            for j in directions.indices where j > i {
                widest = min(widest, dot(directions[i], directions[j]))
            }
        }
        evidence.viewSpread = directions.count >= 2 ? acosf(max(-1, min(1, widest))) * 180 / .pi : 0
        if !distances.isEmpty {
            distances.sort()
            evidence.viewDistance = distances[distances.count / 2]
        }
        return evidence
    }

    /// The camera path's spread (RMS distance from the cameras' mean, metres) and the horizontal span
    /// of the headings (degrees: 360 minus the widest gap between two of them).
    static func path(_ poses: [RigidTransform]) -> (spread: Float, headingSpan: Float) {
        guard !poses.isEmpty else { return (0, 0) }
        let mean = poses.reduce(SIMD3<Float>.zero) { $0 + $1.translation } / Float(poses.count)
        let spread = (poses.reduce(Float(0)) { $0 + dot($1.translation - mean, $1.translation - mean) } / Float(poses.count)).squareRoot()
        let headings = poses.compactMap { pose -> Float? in
            let f = pose.forward
            guard f.x * f.x + f.z * f.z > 1e-4 else { return nil }
            return atan2f(f.z, f.x) * 180 / .pi
        }.sorted()
        guard headings.count >= 2 else { return (spread, 0) }
        var gap = headings[0] + 360 - headings[headings.count - 1]
        for i in 1..<headings.count { gap = max(gap, headings[i] - headings[i - 1]) }
        return (spread, 360 - gap)
    }
}
