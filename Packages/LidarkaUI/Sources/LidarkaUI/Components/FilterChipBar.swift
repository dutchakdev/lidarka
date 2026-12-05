import SwiftUI

/// One filter of a `FilterChipBar`: «Усі · 24».
public struct FilterChip<ID: Hashable>: Identifiable {
    public let id: ID
    public let title: Text
    public let count: Int?

    public init(id: ID, title: Text, count: Int? = nil) {
        self.id = id
        self.title = title
        self.count = count
    }
}

/// Horizontal filter chips with optional counters (sheet 3, S04). The selected chip is `accent`.
public struct FilterChipBar<ID: Hashable>: View {
    @Binding var selection: ID
    let chips: [FilterChip<ID>]

    public init(selection: Binding<ID>, chips: [FilterChip<ID>]) {
        _selection = selection
        self.chips = chips
    }

    public var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.x2) {
                ForEach(chips) { chip in
                    let isSelected = chip.id == selection
                    Button {
                        selection = chip.id
                    } label: {
                        HStack(spacing: Spacing.x1) {
                            chip.title
                            if let count = chip.count {
                                Text(verbatim: "·").accessibilityHidden(true)
                                Text(count, format: .number).monospacedDigit()
                            }
                        }
                    }
                    .buttonStyle(ChipStyle(isSelected: isSelected))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, Spacing.screenMargin)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}

private struct ChipStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.subheadlineEmphasized)
            .lineLimit(1)
            .foregroundStyle(.token(isSelected ? .fgOnAccent : .fgPrimary))
            .padding(.horizontal, Spacing.x4)
            .frame(minHeight: ControlMetrics.compactHeight)
            .background(.token(fill(isPressed: configuration.isPressed)), in: .capsule)
            .padding(.vertical, (ControlMetrics.touchTarget - ControlMetrics.compactHeight) / 2)
            .contentShape(.rect)
    }

    private func fill(isPressed: Bool) -> ColorToken {
        if isSelected { return isPressed ? .accentPressed : .accent }
        return isPressed ? .separator : .bgSecondary
    }
}

#Preview {
    @Previewable @State var selection = 0
    FilterChipBar(selection: $selection, chips: [
        FilterChip(id: 0, title: Text(verbatim: "Усі"), count: 24),
        FilterChip(id: 1, title: Text(verbatim: "Об'єкти")),
        FilterChip(id: 2, title: Text(verbatim: "Великі")),
        FilterChip(id: 3, title: Text(verbatim: "Ділянки")),
        FilterChip(id: 4, title: Text(verbatim: "Приміщення")),
    ])
    .background(.token(.bgPrimary))
}
