import CoreGraphics

/// Widths for laying screens out on iPhone and iPad. Not measured from the PDF (it has no iPad
/// layouts); derived from the brief (S02 «картки ~560 pt», S04 «3–5 колонок») and the iPad review.
///
/// Every maximum here is wider than any iPhone screen (440 pt at most, portrait only), so a
/// `frame(maxWidth:)` with one of them changes iPad layouts and leaves iPhone ones as they are.
public enum LayoutMetrics {
    /// The narrowest library card in the iPad grid: 3 columns on an 11″ iPad in portrait, 4 on a
    /// 13″ and in landscape.
    public static let cardMinWidth = 240.0
    /// The same at accessibility text sizes, so titles keep a few words per line.
    public static let cardMinWidthAccessibility = 360.0
    /// The most library columns: wider screens get bigger cards, not a fifth column.
    public static let gridMaxColumns = 4
    /// Centred content on wide screens: onboarding cards, sheets' text, full-width buttons, the
    /// viewer's bars.
    public static let readableWidth = 560.0
    /// The widest grouped list (settings, about, storage, details): a row's label and value stay
    /// within one glance.
    public static let listMaxWidth = 640.0
    /// A thumbnail at the start of a list row (S24 «Найбільші»).
    public static let rowThumbnail = 44.0

    /// How many grid columns of at least `minimum` fit in `width`, from 1 to `gridMaxColumns`.
    public static func gridColumns(width: CGFloat, minimum: CGFloat, spacing: CGFloat) -> Int {
        guard width > 0, minimum > 0, width.isFinite else { return 1 }
        let fit = Int(((width + spacing) / (minimum + spacing)).rounded(.down))
        return min(max(fit, 1), gridMaxColumns)
    }

    /// Side margins of a list `width` wide in a regular size class: its content centred in
    /// `listMaxWidth`, never closer to the edges than `Spacing.screenMargin`.
    public static func listMargin(width: CGFloat) -> CGFloat {
        max(((width - listMaxWidth) / 2).rounded(.down), CGFloat(Spacing.screenMargin))
    }
}
