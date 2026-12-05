import SwiftUI

/// The type scale: system text styles only (SF Pro, Dynamic Type), no arbitrary point sizes.
/// Numbers take `.monospacedDigit()`; technical values (triangle counts, formats, pipeline version)
/// take the `mono` styles (SF Mono).
public enum Typography {
    /// Screen titles, «Скани» (sheet 3).
    public static var largeTitle: Font { Font.largeTitle.bold() }
    public static var title2: Font { Font.title2.bold() }
    /// Empty and interrupt states (sheets 5, 17).
    public static var title3: Font { Font.title3.bold() }
    /// Card titles, buttons.
    public static var headline: Font { Font.headline }
    public static var body: Font { Font.body }
    public static var callout: Font { Font.callout }
    public static var subheadline: Font { Font.subheadline }
    /// Chips, banner titles, picker segments.
    public static var subheadlineEmphasized: Font { Font.subheadline.weight(.semibold) }
    public static var footnote: Font { Font.footnote }
    /// Badges.
    public static var footnoteEmphasized: Font { Font.footnote.weight(.semibold) }
    public static var caption: Font { Font.caption }
    public static var captionEmphasized: Font { Font.caption.weight(.semibold) }
    /// Technical values (sheet 6: «248 316», «1.2.0 · Максимум»).
    public static var mono: Font { Font.system(.body, design: .monospaced) }
    public static var monoFootnote: Font { Font.system(.footnote, design: .monospaced) }
}

/// Motion: system springs (brief §10.8). Callers pass `nil` under Reduce Motion.
public enum Motion {
    public static var standard: Animation { Animation.smooth }
    public static var snappy: Animation { Animation.snappy }
    /// The skeleton shimmer; never runs under Reduce Motion.
    public static var shimmer: Animation { Animation.linear(duration: 1.4).repeatForever(autoreverses: false) }
}

extension View {
    /// A token shadow (`Elevation`): black at the token's opacity.
    public func elevation(_ shadow: ShadowToken) -> some View {
        self.shadow(color: .black.opacity(shadow.opacity), radius: shadow.radius, y: shadow.y)
    }
}
