// Screens import LidarkaUI only: the token values (Spacing, Radius, ControlMetrics, ColorToken…) come with it.
@_exported import DesignTokens
import SwiftUI

extension EnvironmentValues {
    /// Set by `captureTheme()`: components below draw with the capture palette.
    @Entry public var isCaptureTheme: Bool = false

    /// The token theme in this environment: capture when set, otherwise the system appearance.
    public var tokenTheme: Theme {
        isCaptureTheme ? .capture : (colorScheme == .dark ? .dark : .light)
    }
}

extension View {
    /// The camera's theme for this subtree: always dark, the most contrast over a live image.
    /// System controls inside follow it too (dark color scheme).
    public func captureTheme(_ isOn: Bool = true) -> some View {
        modifier(CaptureThemeModifier(isOn: isOn))
    }
}

private struct CaptureThemeModifier: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        if isOn {
            content
                .environment(\.isCaptureTheme, true)
                .environment(\.colorScheme, .dark)
        } else {
            content.environment(\.isCaptureTheme, false)
        }
    }
}
