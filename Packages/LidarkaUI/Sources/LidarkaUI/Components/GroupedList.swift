import SwiftUI

extension View {
    /// A `List` in the inset-grouped style on tokens (sheets 6, 16; S05, S23–S25): `bg.primary`
    /// behind `bg.elevated` groups. On a wide iPad the groups stay `LayoutMetrics.listMaxWidth`
    /// wide, centred; the list still scrolls edge to edge.
    ///
    ///     List { Section { row.groupedListRow() } header: { ListSectionHeader(Text("Сканування")) } }
    ///         .groupedListStyle()
    public func groupedListStyle() -> some View {
        modifier(GroupedListStyle())
    }

    /// A row of a `groupedListStyle()` list: `bg.elevated`, token separators and text.
    public func groupedListRow() -> some View {
        modifier(GroupedListRow())
    }
}

private struct GroupedListStyle: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var width: CGFloat = 0

    @ViewBuilder
    func body(content: Content) -> some View {
        let list = content
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(.token(.bgPrimary))
            .listSectionSpacing(Spacing.x6)
        if sizeClass == .regular {
            // iPad: centre the groups; the margins follow the width (rotation, Split View).
            list
                .contentMargins(.horizontal, LayoutMetrics.listMargin(width: width), for: .scrollContent)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        } else {
            list
        }
    }
}

private struct GroupedListRow: ViewModifier {
    @Environment(\.tokenTheme) private var theme

    func body(content: Content) -> some View {
        content
            .foregroundStyle(.token(.fgPrimary))
            .listRowBackground(Rectangle().fill(.token(.bgElevated)))
            .listRowSeparatorTint(Color(.separator, theme: theme))
    }
}

/// A section header of a grouped list: footnote in `fg.secondary`, sentence case (sheet 16: «Сканування»).
public struct ListSectionHeader: View {
    let text: Text

    public init(_ text: Text) {
        self.text = text
    }

    public var body: some View {
        text
            .font(Typography.footnote)
            .foregroundStyle(.token(.fgSecondary))
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }
}

#Preview {
    @Previewable @State var autoCapture = true
    List {
        Section {
            Toggle(isOn: $autoCapture) { Text(verbatim: "Автозйомка") }.groupedListRow()
            LabeledContent { Text(verbatim: "На пристрої") } label: { Text(verbatim: "Якість") }.groupedListRow()
        } header: {
            ListSectionHeader(Text(verbatim: "Сканування"))
        }
    }
    .groupedListStyle()
}
