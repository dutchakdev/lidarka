import CoreGraphics
import Testing
@testable import LidarkaUI

@Suite("Layout metrics")
struct LayoutMetricsTests {
    /// An iPad Pro 13″ is 1032 × 1376 pt, an 11″ 834 × 1210; the grid sits between 16 pt margins.
    @Test func theLibraryGridHasThreeOrFourColumns() {
        func columns(_ screen: CGFloat, accessibility: Bool = false) -> Int {
            let minimum = accessibility ? LayoutMetrics.cardMinWidthAccessibility : LayoutMetrics.cardMinWidth
            return LayoutMetrics.gridColumns(
                width: screen - 2 * CGFloat(Spacing.screenMargin), minimum: CGFloat(minimum),
                spacing: CGFloat(Spacing.gridGap))
        }
        #expect(columns(834) == 3)
        #expect(columns(1210) == 4)
        #expect(columns(1032) == 4)
        // The 13″ in landscape would fit five.
        #expect(columns(1376) == 4)
        // Never a fifth column, however wide.
        #expect(columns(2752) == LayoutMetrics.gridMaxColumns)
        // Accessibility sizes: fewer, wider cards.
        #expect(columns(1032, accessibility: true) == 2)
        #expect(columns(1376, accessibility: true) == 3)
        // Not measured yet, or narrower than one card: one column.
        #expect(LayoutMetrics.gridColumns(width: 0, minimum: 240, spacing: 12) == 1)
        #expect(LayoutMetrics.gridColumns(width: 200, minimum: 240, spacing: 12) == 1)
    }

    @Test func aWideListIsCentredInTheListWidth() {
        let maxWidth = CGFloat(LayoutMetrics.listMaxWidth)
        let screenMargin = CGFloat(Spacing.screenMargin)
        #expect(LayoutMetrics.listMargin(width: 1032) == (1032 - maxWidth) / 2)
        #expect(LayoutMetrics.listMargin(width: 1376) == (1376 - maxWidth) / 2)
        // A list that fits keeps the screen margin.
        #expect(LayoutMetrics.listMargin(width: 600) == screenMargin)
        #expect(LayoutMetrics.listMargin(width: 0) == screenMargin)
    }

    /// The rule that keeps iPhone layouts as they are: every iPad maximum is wider than an iPhone.
    @Test func iPadMaximumsAreWiderThanAnyIPhone() {
        let widestIPhone = 440.0
        #expect(LayoutMetrics.readableWidth > widestIPhone)
        #expect(LayoutMetrics.listMaxWidth > widestIPhone)
    }
}
