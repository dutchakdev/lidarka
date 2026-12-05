import Testing
@testable import DesignTokens

@Suite("Spacing, radii and control sizes")
struct MetricsTests {
    @Test func spacingIsOnTheFourPointGrid() {
        for value in Spacing.scale {
            #expect(value.truncatingRemainder(dividingBy: Spacing.base) == 0, "\(value) is off the 4 pt grid")
        }
        #expect(Spacing.base == 4)
        #expect(Spacing.screenMargin == 16)
        #expect(Spacing.screenMarginWide == 20)
    }

    @Test func cardsUseTheBriefsRadius() {
        #expect((20...24).contains(Radius.card))
        #expect(Radius.panel > Radius.card)
        #expect(Radius.thumbnail < Radius.card)
    }

    @Test func touchTargetsAreLargeEnough() {
        #expect(ControlSize.touchTarget >= 44)
        #expect(ControlSize.captureTouchTarget >= 56)
        #expect(ControlSize.circleIcon >= ControlSize.touchTarget)
        #expect(ControlSize.buttonHeight >= ControlSize.touchTarget)
        #expect(ControlSize.scanButtonHeight >= 64)
        #expect((72...80).contains(ControlSize.shutter))
        #expect(ControlSize.progressRing >= ControlSize.captureTouchTarget)
        // Visually compact controls get their 44 pt from invisible padding: the gap must be even.
        #expect((ControlSize.touchTarget - ControlSize.compactHeight).truncatingRemainder(dividingBy: 2) == 0)
    }

    @Test func shadowsAreSubtle() {
        for shadow in [Elevation.raised, Elevation.floating] {
            #expect((0...0.3).contains(shadow.opacity))
            #expect(shadow.radius > 0)
        }
    }
}
