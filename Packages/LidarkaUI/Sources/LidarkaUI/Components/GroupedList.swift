import SwiftUI

extension View {
    /// A `List` in the inset-grouped style on tokens (sheets 6, 16; S05, S23–S25): `bg.primary`
    /// behind `bg.elevated` groups.
    ///
    ///     List { Section { row.groupedListRow() } header: { ListSectionHeader(Text("Сканування")) } }
    ///         .groupedListStyle()
    public func groupedListStyle() -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(.token(.bgPrimary))
            .listSectionSpacing(Spacing.x6)
    }

    /// A row of a `groupedListStyle()` list: `bg.elevated`, token separators and text.
    public func groupedListRow() -> some View {
        modifier(GroupedListRow())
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
