/// Widths for laying screens out on iPhone and iPad. Not measured from the PDF (it has no iPad
/// layouts); derived from the brief (S02 «картки ~560 pt», S04 «3–5 колонок»).
public enum LayoutMetrics {
    /// The narrowest library card in the adaptive iPad grid: 3 columns on an 11″ iPad in portrait,
    /// 4–5 on a 13″.
    public static let cardMinWidth = 240.0
    /// The same at accessibility text sizes, so titles keep a few words per line.
    public static let cardMinWidthAccessibility = 360.0
    /// Centred content on wide screens: onboarding cards, sheets' text.
    public static let readableWidth = 560.0
    /// A thumbnail at the start of a list row (S24 «Найбільші»).
    public static let rowThumbnail = 44.0
}
