/// The three themes (design brief §10.1). Light and dark follow the system appearance; capture is the
/// camera's own theme: always dark, the most contrast over a live image.
public enum Theme: String, CaseIterable, Sendable {
    case light
    case dark
    case capture
}

/// A colour per theme.
public struct ThemedColor: Hashable, Sendable {
    public let light: RGBColor
    public let dark: RGBColor
    public let capture: RGBColor

    public init(light: UInt32, dark: UInt32, capture: UInt32) {
        self.light = RGBColor(hex: light)
        self.dark = RGBColor(hex: dark)
        self.capture = RGBColor(hex: capture)
    }

    /// The same value in every theme.
    public init(_ all: UInt32) { self.init(light: all, dark: all, capture: all) }

    public subscript(theme: Theme) -> RGBColor {
        switch theme {
        case .light: light
        case .dark: dark
        case .capture: capture
        }
    }
}

/// Semantic colour tokens. Screens never use a colour that is not one of these.
///
/// Values are sampled from `design/lidarka-design-v1.pdf` (sheet numbers in the comments; method in
/// docs/dev/design-system.md) or derived from them to meet WCAG AA (`ContrastRequirement.all`).
public enum ColorToken: String, CaseIterable, Sendable {
    // Backgrounds
    case bgPrimary = "bg.primary"
    case bgSecondary = "bg.secondary"
    case bgElevated = "bg.elevated"
    case bgCapture = "bg.capture"
    // Text
    case fgPrimary = "fg.primary"
    case fgSecondary = "fg.secondary"
    case fgTertiary = "fg.tertiary"
    case fgOnAccent = "fg.onAccent"
    case fgOnWarning = "fg.onWarning"
    // Accent (monochrome brand)
    case accent
    case accentPressed = "accent.pressed"
    // Lines
    case separator
    case strokeSubtle = "stroke.subtle"
    // Semantics
    case stateWarning = "state.warning"
    case stateWarningFill = "state.warning.fill"
    case stateDanger = "state.danger"
    case stateSuccess = "state.success"
    case stateInfo = "state.info"
    // Surface coverage: brightness plus pattern (none is hatched), never red versus green
    case coverageGood = "coverage.good"
    case coveragePartial = "coverage.partial"
    case coverageNone = "coverage.none"
    // Axes: always shown with the letters X / Y / Z
    case axisX = "axis.x"
    case axisY = "axis.y"
    case axisZ = "axis.z"

    public func value(in theme: Theme) -> RGBColor { themed[theme] }

    public var themed: ThemedColor {
        switch self {
        // Sheets 3 (light) and 4 (dark); capture: sheets 2 and 17 (solid backdrop), 8 (pill track),
        // 9 (secondary button).
        case .bgPrimary: ThemedColor(light: 0xF8F8F6, dark: 0x0F0F0F, capture: 0x1A1A18)
        case .bgSecondary: ThemedColor(light: 0xEFF0EB, dark: 0x171717, capture: 0x3D3D3B)
        case .bgElevated: ThemedColor(light: 0xFFFFFF, dark: 0x1F1F1D, capture: 0x30302E)
        // Sheets 2, 17: behind the camera, permission and interrupt screens, whatever the theme.
        case .bgCapture: ThemedColor(0x1A1A18)

        // Sheets 1, 3, 16 (light), 4 (dark), 8, 9, 17 (capture).
        case .fgPrimary: ThemedColor(light: 0x171717, dark: 0xF8F8F6, capture: 0xFFFFFF)
        case .fgSecondary: ThemedColor(light: 0x61615F, dark: 0xA3A49F, capture: 0xC4C4C2)
        // Light and dark: derived (the design has two text levels), the lightest grey that is still
        // AA on bg.secondary. Capture: sheet 9.
        case .fgTertiary: ThemedColor(light: 0x6B6B68, dark: 0x8A8B86, capture: 0xA9A9A7)
        // Sheets 1, 3 (light), 4 (dark), 9 (capture).
        case .fgOnAccent: ThemedColor(light: 0xFFFFFF, dark: 0x171717, capture: 0x171717)
        // Sheets 8, 19: dark text on the orange chip.
        case .fgOnWarning: ThemedColor(0x171717)

        // Sheets 1, 3 (light), 4 (dark), 2, 9 (capture). Light and dark = AccentColor in the app's assets.
        case .accent: ThemedColor(light: 0x171717, dark: 0xF8F8F6, capture: 0xFFFFFF)
        // Derived: one step towards the surface.
        case .accentPressed: ThemedColor(light: 0x3A3A38, dark: 0xD6D6D3, capture: 0xD6D6D3)

        // Sheets 12, 16 (light), 4 (dark: progress track); capture derived.
        case .separator: ThemedColor(light: 0xE7E7E7, dark: 0x393937, capture: 0x474745)
        // Sheet 16 (light: cache segment), sheet 8 (capture: glass chip); dark derived.
        case .strokeSubtle: ThemedColor(light: 0xD3D4CE, dark: 0x4A4A47, capture: 0x575852)

        // Icons and text: sheet 17 (light), sheet 8 (dark and capture, = the chip's orange).
        case .stateWarning: ThemedColor(light: 0xC33607, dark: 0xF2980E, capture: 0xF2980E)
        // Sheets 8, 19: the orange chip «Повільніше», always with fg.onWarning.
        case .stateWarningFill: ThemedColor(0xF2980E)
        // Sheets 3, 17 (light), 4 (dark), 9 (capture).
        case .stateDanger: ThemedColor(light: 0xC90618, dark: 0xF34942, capture: 0xFC423B)
        // The brand keeps colour for warning, danger and axes only (docs/05-design-review.md):
        // success and info are monochrome and told apart by their symbol.
        case .stateSuccess: ThemedColor(light: 0x171717, dark: 0xF8F8F6, capture: 0xFFFFFF)
        case .stateInfo: ThemedColor(light: 0x171717, dark: 0xF8F8F6, capture: 0xFFFFFF)

        // Sheet 11 legend: «знято» · «частково» · «немає» (hatch lines). Drawn over the camera.
        case .coverageGood: ThemedColor(0xEFEFEF)
        case .coveragePartial: ThemedColor(0x959691)
        case .coverageNone: ThemedColor(0xA5A6A0)

        // Dark and capture: sheet 14 (≈ system red / green / blue). Light: Apple's increased-contrast
        // system colours, so the gizmo still reads on a light viewer background.
        case .axisX: ThemedColor(light: 0xD70015, dark: 0xEE4A41, capture: 0xEE4A41)
        case .axisY: ThemedColor(light: 0x248A3D, dark: 0x2FD159, capture: 0x2FD159)
        case .axisZ: ThemedColor(light: 0x0040DD, dark: 0x0985FE, capture: 0x0985FE)
        }
    }
}
