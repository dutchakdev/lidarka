import SwiftUI
import Testing
import UIKit
@testable import LidarkaUI

/// One way to look at the gallery: a theme and a text size.
struct RenderVariant: Sendable, CustomTestStringConvertible {
    let appearance: ComponentGallery.Appearance
    /// AX5, the largest Dynamic Type size, instead of the default (Large).
    let isAccessibility5: Bool

    var typeSize: DynamicTypeSize { isAccessibility5 ? .accessibility5 : .large }
    var testDescription: String { "\(appearance.rawValue), \(isAccessibility5 ? "AX5" : "default size")" }

    static let all: [RenderVariant] = ComponentGallery.Appearance.allCases.flatMap { appearance in
        [false, true].map { RenderVariant(appearance: appearance, isAccessibility5: $0) }
    }
}

/// The spec's acceptance check: every gallery section renders through `ImageRenderer` in light, dark
/// (and capture), at the default size and at AX5, without crashing and with a non-empty image.
@MainActor
@Suite("Gallery renders every section")
struct GalleryRenderTests {
    /// The design's base frame: iPhone 16/17 Pro, 402 pt wide (brief §5).
    static let width: CGFloat = 402

    static func render(_ section: GallerySection, _ variant: RenderVariant) -> UIImage? {
        let view = GallerySectionView(section)
            .frame(width: width)
            .background(.token(variant.appearance == .capture ? .bgCapture : .bgPrimary))
            .environment(\.colorScheme, variant.appearance == .light ? .light : .dark)
            .captureTheme(variant.appearance == .capture)
            .dynamicTypeSize(variant.typeSize)
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        return renderer.uiImage
    }

    @Test(arguments: GallerySection.allCases, RenderVariant.all)
    func rendersWithoutCrashing(_ section: GallerySection, _ variant: RenderVariant) throws {
        let image = try #require(Self.render(section, variant))
        #expect(image.size.width > 0)
        #expect(image.size.height > 0)
    }

    /// Dynamic Type reaches the components: at AX5 the text-heavy sections grow.
    @Test(arguments: [GallerySection.typography, .banners, .interruptRows, .deviceCapabilities])
    func largeTypeGrowsTheLayout(_ section: GallerySection) throws {
        let regular = try #require(Self.render(section, RenderVariant(appearance: .light, isAccessibility5: false)))
        let large = try #require(Self.render(section, RenderVariant(appearance: .light, isAccessibility5: true)))
        #expect(large.size.height > regular.size.height * 1.5)
    }

    @Test func everySectionHasATitle() {
        for section in GallerySection.allCases {
            #expect(!section.title.isEmpty)
        }
        #expect(Set(GallerySection.allCases.map(\.title)).count == GallerySection.allCases.count)
    }
}
