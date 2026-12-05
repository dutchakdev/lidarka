import Testing
@testable import DesignTokens

@Suite("WCAG 2.x contrast")
struct ContrastTests {
    @Test func blackOnWhiteIs21() {
        let ratio = Contrast.ratio(RGBColor(hex: 0x000000), RGBColor(hex: 0xFFFFFF))
        #expect(abs(ratio - 21) < 0.001)
    }

    @Test func sameColourIs1() {
        let grey = RGBColor(hex: 0x777777)
        #expect(abs(Contrast.ratio(grey, grey) - 1) < 0.000_1)
    }

    @Test func ratioIsSymmetric() {
        let a = RGBColor(hex: 0x171717), b = RGBColor(hex: 0xEFF0EB)
        #expect(Contrast.ratio(a, b) == Contrast.ratio(b, a))
    }

    /// #767676 is the lightest grey that passes AA on white (4.54:1, a well-known reference value).
    @Test func referenceGreyOnWhite() {
        let ratio = Contrast.ratio(RGBColor(hex: 0x767676), RGBColor(hex: 0xFFFFFF))
        #expect(abs(ratio - 4.54) < 0.01)
        #expect(ratio >= Contrast.text)
        #expect(Contrast.ratio(RGBColor(hex: 0x777777), RGBColor(hex: 0xFFFFFF)) < Contrast.text)
    }

    @Test func luminanceUsesTheSRGBTransferCurve() {
        // Below the 0.04045 knee the channel is linear (c / 12.92); above it, the 2.4 power curve.
        #expect(abs(RGBColor(hex: 0x0A0A0A).relativeLuminance - (10.0 / 255 / 12.92)) < 0.000_001)
        #expect(abs(RGBColor(hex: 0x808080).relativeLuminance - 0.215_861) < 0.000_01)
    }

    @Test func hexRoundTrips() {
        #expect(RGBColor(hex: 0xC33607).hex == "#C33607")
        #expect(RGBColor(hex: 0x0985FE).hex == "#0985FE")
    }
}
