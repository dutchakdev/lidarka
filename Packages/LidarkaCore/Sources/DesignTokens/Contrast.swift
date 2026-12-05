/// WCAG 2.x contrast (success criteria 1.4.3 and 1.4.11).
public enum Contrast {
    /// Body text and labels: at least 4.5:1 (AA).
    public static let text = 4.5
    /// Icons, progress fills, focus and state indicators: at least 3:1 (AA, non-text contrast).
    public static let ui = 3.0

    /// `(L1 + 0.05) / (L2 + 0.05)`, the lighter colour on top: 1...21, order-independent.
    public static func ratio(_ a: RGBColor, _ b: RGBColor) -> Double {
        let la = a.relativeLuminance, lb = b.relativeLuminance
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

/// One foreground-on-background pair the palette promises, in one theme. `all` is the contract the
/// tests check; a component may put a colour only on a background listed here for it.
public struct ContrastRequirement: Hashable, Sendable, CustomStringConvertible {
    public enum Kind: String, Sendable {
        /// Text: `Contrast.text`.
        case text
        /// A non-text UI element (icon, fill, indicator): `Contrast.ui`.
        case ui
    }

    public let foreground: ColorToken
    public let background: ColorToken
    public let theme: Theme
    public let kind: Kind

    public var minimum: Double { kind == .text ? Contrast.text : Contrast.ui }
    public var foregroundValue: RGBColor { foreground.value(in: theme) }
    public var backgroundValue: RGBColor { background.value(in: theme) }
    public var ratio: Double { Contrast.ratio(foregroundValue, backgroundValue) }

    public var description: String { "\(foreground.rawValue) on \(background.rawValue) (\(theme), \(kind))" }
}

extension ContrastRequirement {
    /// Every promised pair. The rules (docs/dev/design-system.md, «Правила»):
    /// - `fg.*` text reads on every surface (`bg.primary`, `bg.secondary`, `bg.elevated`) in every theme;
    /// - `fg.onAccent` reads on `accent` and `accent.pressed`; `fg.onWarning` on `state.warning.fill`;
    /// - `accent` as a fill (buttons, selected chips, progress) stands out from every surface;
    /// - state colours are text on `bg.primary` and `bg.elevated` (light, dark) and on the capture
    ///   backdrop; elsewhere they are icons only;
    /// - coverage reads over the capture backdrop; axes over the theme's own background.
    public static let all: [ContrastRequirement] = {
        var pairs: [ContrastRequirement] = []
        func add(_ fg: [ColorToken], on bg: [ColorToken], _ kind: Kind, in themes: [Theme] = Theme.allCases) {
            for theme in themes {
                for f in fg {
                    for b in bg { pairs.append(.init(foreground: f, background: b, theme: theme, kind: kind)) }
                }
            }
        }
        let surfaces: [ColorToken] = [.bgPrimary, .bgSecondary, .bgElevated]
        let states: [ColorToken] = [.stateWarning, .stateDanger, .stateSuccess, .stateInfo]

        add([.fgPrimary, .fgSecondary, .fgTertiary], on: surfaces, .text)
        add([.fgPrimary, .fgSecondary, .fgTertiary], on: [.bgCapture], .text, in: [.capture])
        add([.fgOnAccent], on: [.accent, .accentPressed], .text)
        add([.fgOnWarning], on: [.stateWarningFill], .text)
        add([.accent], on: surfaces, .ui)

        add(states, on: [.bgPrimary, .bgElevated], .text, in: [.light, .dark])
        add(states, on: [.bgSecondary], .ui, in: [.light, .dark])
        add(states, on: [.bgPrimary, .bgCapture], .text, in: [.capture])
        add(states, on: [.bgSecondary, .bgElevated], .ui, in: [.capture])

        add([.coverageGood, .coveragePartial, .coverageNone], on: [.bgCapture], .ui, in: [.capture])
        add([.axisX, .axisY, .axisZ], on: [.bgPrimary, .bgElevated], .ui)
        return pairs
    }()
}
