import Foundation

/// What one run of «AI-обробка» (AI cleanup) did, as facts the app words for people: which way it
/// went (`AIProcessingKind`), whether a new model version comes out of it, and for a space what
/// changed. Read from the cleanup's own report, so the screen never claims more than it did.
public struct AICleanupSummary: Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        /// «Вирізати предмет»: only the object is left.
        case cutOut = "cut_out"
        /// «Очистити простір»: people, clutter or bumps went.
        case cleaned
        /// A space with nothing to clean: the model stays as it was.
        case nothingToClean = "nothing_to_clean"
        /// Neither one object nor a room's walls and floor: the model stays as it was.
        case nothingFound = "nothing_found"
    }

    public var route: AIProcessingKind
    public var outcome: Outcome
    /// The object: the share of the model's area that went around it.
    public var removedShare: Float = 0
    /// The space: what changed.
    public var peopleRemoved = false
    public var movingThingsRemoved = false
    public var surfacesStraightened = false
    public var holesFilled = 0
    public var looseBitsRemoved = false

    public init(route: AIProcessingKind, outcome: Outcome) {
        self.route = route
        self.outcome = outcome
    }

    /// «Вирізати предмет».
    public init(object report: ObjectCleanup.Report) {
        self.init(route: .object, outcome: report.outcome == .kept && report.keptTriangles > 0 ? .cutOut : .nothingFound)
        let area = report.keptArea + report.removedArea
        removedShare = area > 0 ? report.removedArea / area : 0
    }

    /// «Очистити простір».
    public init(space report: SpaceCleanup.Report) {
        let outcome: Outcome = switch report.outcome {
        case .cleaned: .cleaned
        case .unchanged: .nothingToClean
        case .noStructure: .nothingFound
        }
        self.init(route: .space, outcome: outcome)
        guard outcome == .cleaned else { return }
        peopleRemoved = report.personTriangles > 0
        movingThingsRemoved = report.transientTriangles > 0
        surfacesStraightened = report.snappedVertices > 0
        holesFilled = report.holesFilled
        looseBitsRemoved = report.floaters > 0
    }

    /// A new model version comes out of the run.
    public var savesModel: Bool { outcome == .cutOut || outcome == .cleaned }
}
