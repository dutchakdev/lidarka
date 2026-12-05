import Foundation

/// An opaque sRGB colour, channels in 0...1. Tokens are data here; LidarkaUI turns them into
/// SwiftUI colours, a future Mac companion into its own.
public struct RGBColor: Hashable, Sendable, CustomStringConvertible {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        precondition([red, green, blue].allSatisfy { (0...1).contains($0) }, "sRGB channels are 0...1")
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// `RGBColor(hex: 0xF8F8F6)`: the notation the design PDF is sampled in.
    public init(hex: UInt32) {
        precondition(hex <= 0xFF_FFFF, "hex is RRGGBB")
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }

    /// `#RRGGBB`, upper case.
    public var hex: String {
        let channels = [red, green, blue].map { Int(($0 * 255).rounded()) }
        return "#" + channels.map { String($0, radix: 16, uppercase: true).leftPadded(to: 2) }.joined()
    }

    public var description: String { hex }

    /// WCAG 2.x relative luminance: linearised sRGB, Rec. 709 weights.
    public var relativeLuminance: Double {
        func linear(_ c: Double) -> Double {
            c <= 0.040_45 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}

private extension String {
    func leftPadded(to width: Int) -> String {
        count >= width ? self : String(repeating: "0", count: width - count) + self
    }
}
