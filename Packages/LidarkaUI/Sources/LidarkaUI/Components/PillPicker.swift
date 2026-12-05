import SwiftUI

/// A segmented choice of two to four short options (sheets 8, 11, 13; S09, S12, S16): «Авто · Ручна»,
/// «Текстура · Глина · Сітка · Точність». The selected segment is `accent`; in the capture theme
/// that makes it white on the dark track.
public struct PillPicker<Value: Hashable>: View {
    public struct Option: Identifiable {
        public let value: Value
        public let title: Text

        public var id: Value { value }

        public init(_ value: Value, title: Text) {
            self.value = value
            self.title = title
        }
    }

    @Binding var selection: Value
    let options: [Option]

    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(selection: Binding<Value>, options: [Option]) {
        _selection = selection
        self.options = options
    }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                let isSelected = option.value == selection
                Button {
                    withAnimation(reduceMotion ? nil : Motion.snappy) { selection = option.value }
                } label: {
                    option.title
                        .font(Typography.subheadlineEmphasized)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(.token(isSelected ? .fgOnAccent : .fgPrimary))
                        .padding(.horizontal, Spacing.x4)
                        .frame(minHeight: ControlMetrics.touchTarget - 2 * Spacing.x1)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(.token(.accent))
                                    .matchedGeometryEffect(id: "selection", in: namespace)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(Spacing.x1)
        .background(.token(.bgSecondary), in: .capsule)
        .accessibilityElement(children: .contain)
    }
}

#Preview {
    @Previewable @State var mode = 0
    @Previewable @State var view = 0
    VStack(spacing: Spacing.x6) {
        PillPicker(selection: $mode, options: [
            .init(0, title: Text(verbatim: "Авто")), .init(1, title: Text(verbatim: "Ручна")),
        ])
        PillPicker(selection: $view, options: [
            .init(0, title: Text(verbatim: "Текстура")), .init(1, title: Text(verbatim: "Глина")),
            .init(2, title: Text(verbatim: "Сітка")), .init(3, title: Text(verbatim: "Точність")),
        ])
        .captureTheme()
        .padding(Spacing.x4)
        .background(.token(.bgCapture))
    }
    .padding(Spacing.x4)
}
