import SwiftUI
import UIKit

/// A colour token as a `ShapeStyle`: resolves to light, dark or capture from the environment.
///
///     Text("Скани").foregroundStyle(.token(.fgPrimary))
///     .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
public struct TokenStyle: ShapeStyle {
    public let token: ColorToken

    public init(_ token: ColorToken) {
        self.token = token
    }

    public func resolve(in environment: EnvironmentValues) -> Color {
        Color(token, theme: environment.tokenTheme)
    }
}

extension ShapeStyle where Self == TokenStyle {
    /// The token's colour in the current theme (light / dark / capture).
    public static func token(_ token: ColorToken) -> TokenStyle {
        TokenStyle(token)
    }
}

extension Color {
    /// The token's colour in one theme. The only place colour values enter SwiftUI.
    public init(_ token: ColorToken, theme: Theme) {
        let value = token.value(in: theme)
        self.init(.sRGB, red: value.red, green: value.green, blue: value.blue)
    }

    /// For APIs that take a `Color` (`tint`, `listRowSeparatorTint`): follows light / dark through
    /// the trait collection. It cannot see `captureTheme()`; read `\.tokenTheme` and use
    /// `Color(_:theme:)` there.
    public static func token(_ token: ColorToken) -> Color {
        Color(uiColor: UIColor { traits in
            let value = token.value(in: traits.userInterfaceStyle == .dark ? .dark : .light)
            return UIColor(red: value.red, green: value.green, blue: value.blue, alpha: 1)
        })
    }
}
