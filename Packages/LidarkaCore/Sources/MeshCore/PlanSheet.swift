import Foundation

/// A plan on an A4 page: which way the page lies, the standard scale that fits, and the drawing's
/// place. Millimetres of paper from the page's top-left corner, y down.
public struct PlanSheet: Equatable, Sendable {
    /// The scales drawings are made at, largest drawing first.
    public static let standardScales = [1, 2, 5, 10, 20, 25, 50, 100, 200, 250, 500, 1_000, 2_000, 5_000, 10_000]

    public static let margin = 12.0
    /// Room for a dimension line: above the drawing and on its right.
    public static let dimensionBand = 14.0
    /// The title block at the bottom.
    public static let titleHeight = 18.0
    /// Between the drawing and the title block's line.
    public static let titleGap = 5.0
    private static let shortSide = 210.0, longSide = 297.0

    public var pageWidth: Double
    public var pageHeight: Double
    /// `50` for 1:50. nil: the model's size is unknown (or larger than any scale here), so the drawing
    /// fills the page and measures nothing.
    public var scale: Int?
    /// Paper millimetres per meter of the model.
    public var millimetresPerMeter: Double
    public var left: Double
    public var top: Double
    public var width: Double
    public var height: Double

    /// The page for a drawing of `planWidth` × `planHeight` meters: upright or on its side, whichever
    /// shows it larger. nil for a drawing without a size.
    public init?(planWidth: Double, planHeight: Double, isMetric: Bool) {
        guard max(planWidth, planHeight) > 0, planWidth >= 0, planHeight >= 0, planWidth.isFinite, planHeight.isFinite else {
            return nil
        }
        let pages = [(Self.shortSide, Self.longSide), (Self.longSide, Self.shortSide)].map { page in
            Self.fit(planWidth, planHeight, page: page, isMetric: isMetric)
        }
        // A tie stays upright.
        let best = pages[1].factor > pages[0].factor ? pages[1] : pages[0]
        pageWidth = best.page.0
        pageHeight = best.page.1
        scale = best.scale
        millimetresPerMeter = best.factor
        width = planWidth * best.factor
        height = planHeight * best.factor
        left = Self.margin + (best.room.0 - width) / 2
        top = Self.margin + Self.dimensionBand + (best.room.1 - height) / 2
    }

    private static func fit(
        _ width: Double, _ height: Double, page: (Double, Double), isMetric: Bool
    ) -> (page: (Double, Double), room: (Double, Double), factor: Double, scale: Int?) {
        let room = (page.0 - 2 * margin - dimensionBand, page.1 - 2 * margin - dimensionBand - titleGap - titleHeight)
        let largest = min(width > 0 ? room.0 / width : .infinity, height > 0 ? room.1 / height : .infinity)
        // 1:N draws a meter as 1000 / N mm. A hair of tolerance: a drawing exactly as large as the room fits.
        guard isMetric, let scale = standardScales.first(where: { 1_000 / Double($0) <= largest * (1 + 1e-9) }) else {
            return (page, room, largest, nil)
        }
        return (page, room, 1_000 / Double(scale), scale)
    }
}
