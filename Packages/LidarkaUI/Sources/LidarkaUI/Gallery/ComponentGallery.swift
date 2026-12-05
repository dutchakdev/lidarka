import SwiftUI

/// Every token and component in every state, with switches for light / dark / capture and for
/// Dynamic Type up to AX5. Opened from the app's internal tools menu (TestFlight builds).
/// The chrome is English and not localized (`Text(verbatim:)`); component copy follows the device
/// language.
public struct ComponentGallery: View {
    public enum Appearance: String, CaseIterable, Identifiable, Sendable {
        case light, dark, capture

        public var id: Self { self }
    }

    @State private var appearance: Appearance = .light
    @State private var typeSizeStep = Double(DynamicTypeSize.allCases.firstIndex(of: .large) ?? 3)

    public init() {}

    private var typeSize: DynamicTypeSize {
        let sizes = DynamicTypeSize.allCases
        return sizes[min(max(Int(typeSizeStep), 0), sizes.count - 1)]
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.x10) {
                ForEach(GallerySection.allCases) { section in
                    GallerySectionView(section)
                }
            }
            .padding(.vertical, Spacing.x6)
        }
        .background(.token(appearance == .capture ? .bgCapture : .bgPrimary))
        .environment(\.colorScheme, appearance == .light ? .light : .dark)
        .captureTheme(appearance == .capture)
        .dynamicTypeSize(typeSize)
        .safeAreaInset(edge: .top, spacing: 0) { controls }
    }

    private var controls: some View {
        VStack(spacing: Spacing.x2) {
            Picker(selection: $appearance) {
                ForEach(Appearance.allCases) { item in
                    Text(verbatim: item.rawValue.capitalized).tag(item)
                }
            } label: {
                Text(verbatim: "Theme")
            }
            .pickerStyle(.segmented)

            HStack(spacing: Spacing.x3) {
                Image(systemName: "textformat.size")
                    .accessibilityHidden(true)
                Slider(value: $typeSizeStep, in: 0...Double(DynamicTypeSize.allCases.count - 1), step: 1) {
                    Text(verbatim: "Dynamic Type")
                }
                Text(verbatim: typeSize.galleryName)
                    .font(Typography.monoFootnote)
                    .frame(minWidth: Spacing.x12, alignment: .trailing)
            }
        }
        .padding(.horizontal, Spacing.screenMargin)
        .padding(.vertical, Spacing.x2)
        .background(.bar)
    }
}

extension DynamicTypeSize {
    var galleryName: String {
        switch self {
        case .xSmall: "XS"
        case .small: "S"
        case .medium: "M"
        case .large: "L"
        case .xLarge: "XL"
        case .xxLarge: "XXL"
        case .xxxLarge: "XXXL"
        case .accessibility1: "AX1"
        case .accessibility2: "AX2"
        case .accessibility3: "AX3"
        case .accessibility4: "AX4"
        case .accessibility5: "AX5"
        @unknown default: "?"
        }
    }
}

#Preview {
    NavigationStack {
        ComponentGallery()
            .navigationTitle(Text(verbatim: "Components"))
            .navigationBarTitleDisplayMode(.inline)
    }
}
