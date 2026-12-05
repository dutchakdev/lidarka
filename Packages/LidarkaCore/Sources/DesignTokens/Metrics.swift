// Points, as Double so the module stays Foundation-only; SwiftUI converts Double to CGFloat implicitly.
// Measured on design/lidarka-design-v1.pdf rendered at 144 dpi (1 pt of the 402 pt frame = 1.5 px).

/// The 4 pt grid (design brief §10.3).
public enum Spacing {
    public static let base = 4.0

    public static let x1 = 4.0
    public static let x2 = 8.0
    public static let x3 = 12.0
    public static let x4 = 16.0
    public static let x5 = 20.0
    public static let x6 = 24.0
    public static let x8 = 32.0
    public static let x10 = 40.0
    public static let x12 = 48.0

    /// Screen side margins: iPhone (sheet 3: 16 pt), roomy iPhone layouts, iPad.
    public static let screenMargin = 16.0
    public static let screenMarginWide = 20.0
    public static let screenMarginPad = 24.0
    /// Inside a card and between grid cards (sheet 3: 12 pt).
    public static let cardPadding = 12.0
    public static let gridGap = 12.0

    public static let scale = [x1, x2, x3, x4, x5, x6, x8, x10, x12, screenMargin, screenMarginWide,
                               screenMarginPad, cardPadding, gridGap]
}

/// Corner radii (concentric shapes, iOS 26). Buttons, chips and badges are capsules: no number.
public enum Radius {
    /// Cards and list groups (sheet 3: ≈ 21 pt; brief: 20–24 pt).
    public static let card = 20.0
    /// Large panels and sheets (sheet 9: ≈ 28 pt).
    public static let panel = 28.0
    /// Thumbnails inside cards (sheet 12: ≈ 14 pt).
    public static let thumbnail = 14.0
    /// Legend swatches.
    public static let swatch = 3.0
}

/// Control sizes, in points.
public enum ControlMetrics {
    /// Minimum touch target (HIG; brief §10.3).
    public static let touchTarget = 44.0
    /// Minimum for primary actions in the camera (brief §10.3).
    public static let captureTouchTarget = 56.0
    /// Round icon buttons (sheets 2, 3, 9).
    public static let circleIcon = 44.0
    /// Primary and secondary buttons, regular size (sheet 1: 52 pt).
    public static let buttonHeight = 52.0
    /// Chips and compact buttons, drawn 32 pt tall, padded to `touchTarget` (sheets 3, 5).
    public static let compactHeight = 32.0
    /// The floating «Сканувати» capsule (sheet 3: 64 pt; brief: ≥ 64 pt).
    public static let scanButtonHeight = 64.0
    /// The shutter (sheet 7: 80 pt; brief: 72–80 pt).
    public static let shutter = 80.0
    /// The capture progress ring (sheet 8: ≈ 76 pt) and its small toolbar variant (sheet 3).
    public static let progressRing = 76.0
    public static let progressRingSmall = 36.0
    /// The circled icon of a full-screen state (sheets 2, 17: ≈ 72 pt).
    public static let heroIcon = 72.0
    /// The width of an empty state's illustration (sheet 5: ≈ 120 pt with its shadow).
    public static let illustration = 120.0
    /// Line weights.
    public static let progressBar = 4.0
    public static let storageBar = 12.0
    public static let ringStroke = 4.0
    /// The hatch pattern for raw data and «no coverage» (sheets 6, 11, 16).
    public static let hatchSpacing = 4.0
    public static let hatchLineWidth = 1.5
}

/// A drop shadow; the colour is black at `opacity`.
public struct ShadowToken: Hashable, Sendable {
    public let opacity: Double
    public let radius: Double
    public let y: Double
}

public enum Elevation {
    /// Round buttons over content (sheet 3, the sun button).
    public static let raised = ShadowToken(opacity: 0.08, radius: 8, y: 2)
    /// Floating capsules (sheet 3, «Сканувати»).
    public static let floating = ShadowToken(opacity: 0.18, radius: 16, y: 6)
}
