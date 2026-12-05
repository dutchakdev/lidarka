import Testing
@testable import DesignTokens

@Suite("Palette: every text and UI pair meets WCAG AA in light, dark and capture")
struct PaletteTests {
    @Test(arguments: ContrastRequirement.all)
    func meetsMinimum(_ requirement: ContrastRequirement) {
        let ratio = requirement.ratio
        #expect(
            ratio >= requirement.minimum,
            "\(requirement): \(requirement.foregroundValue.hex) on \(requirement.backgroundValue.hex) is \(ratio)")
    }

    /// The matrix must not silently lose a pair: every text colour on every surface, in every theme.
    @Test func everyTextColourIsCheckedOnEverySurfaceInEveryTheme() {
        let text: [ColorToken] = [.fgPrimary, .fgSecondary, .fgTertiary]
        let surfaces: [ColorToken] = [.bgPrimary, .bgSecondary, .bgElevated]
        for theme in Theme.allCases {
            for fg in text {
                for bg in surfaces {
                    #expect(
                        ContrastRequirement.all.contains {
                            $0.foreground == fg && $0.background == bg && $0.theme == theme
                                && $0.minimum >= Contrast.text
                        },
                        "missing text pair \(fg.rawValue) on \(bg.rawValue) in \(theme)")
                }
            }
            for (fg, bg) in [(ColorToken.fgOnAccent, ColorToken.accent), (.fgOnAccent, .accentPressed),
                             (.fgOnWarning, .stateWarningFill)] {
                #expect(
                    ContrastRequirement.all.contains {
                        $0.foreground == fg && $0.background == bg && $0.theme == theme && $0.minimum >= Contrast.text
                    },
                    "missing text pair \(fg.rawValue) on \(bg.rawValue) in \(theme)")
            }
        }
    }

    @Test func stateColoursAreCheckedInEveryTheme() {
        let states: [ColorToken] = [.stateWarning, .stateDanger, .stateSuccess, .stateInfo]
        for theme in Theme.allCases {
            for state in states {
                #expect(ContrastRequirement.all.contains { $0.foreground == state && $0.theme == theme })
            }
        }
    }

    @Test func accentMatchesTheBrand() {
        // docs/05-design-review.md: monochrome accent, kept in sync with AccentColor in the app's assets.
        #expect(ColorToken.accent.value(in: .light).hex == "#171717")
        #expect(ColorToken.accent.value(in: .dark).hex == "#F8F8F6")
    }

    @Test func captureIsAlwaysDark() {
        for token in [ColorToken.bgPrimary, .bgSecondary, .bgElevated, .bgCapture] {
            #expect(token.value(in: .capture).relativeLuminance < 0.05, "\(token.rawValue) is light in capture")
        }
        for theme in Theme.allCases {
            #expect(ColorToken.bgCapture.value(in: theme).relativeLuminance < 0.05)
        }
    }

    /// Coverage is told apart by brightness (and by pattern for `none`), never by red versus green.
    @Test func coverageIsGreyscale() {
        for token in [ColorToken.coverageGood, .coveragePartial, .coverageNone] {
            for theme in Theme.allCases {
                let c = token.value(in: theme)
                let spread = max(c.red, c.green, c.blue) - min(c.red, c.green, c.blue)
                #expect(spread < 0.05, "\(token.rawValue) is not neutral in \(theme)")
            }
        }
        let good = ColorToken.coverageGood.value(in: .capture)
        let partial = ColorToken.coveragePartial.value(in: .capture)
        #expect(Contrast.ratio(good, partial) >= 2, "good and partial must differ in brightness")
    }

    @Test func tokenNamesAreUnique() {
        #expect(Set(ColorToken.allCases.map(\.rawValue)).count == ColorToken.allCases.count)
    }
}
