import ImageIO
import LidarkaUI
import ScanCore
import SwiftUI

/// A scan's `thumbnail.jpg`, decoded off the main actor at the size the card needs and kept in a
/// memory cache, so a library of hundreds of scans scrolls without decoding full JPEGs. Without a
/// thumbnail the card shows the mode's symbol.
struct ScanThumbnail: View {
    let url: URL?
    let mode: CaptureMode

    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: mode.symbol)
                    .font(Typography.title2)
                    .foregroundStyle(.token(.fgTertiary))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
        .task(id: url) {
            image = await ThumbnailCache.shared.image(at: url)
        }
    }
}

/// Decoded thumbnails by file path. Main-actor bound; the decoding itself runs detached.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    /// Big enough for a card on a 3× screen.
    nonisolated private static let maxPixelSize = 720

    private let cache = NSCache<NSString, Box>()

    private init() {
        cache.countLimit = 300
    }

    func image(at url: URL?) async -> CGImage? {
        guard let url else { return nil }
        let key = url.path as NSString
        if let box = cache.object(forKey: key) { return box.image }
        let decoded = await Task.detached(priority: .utility) {
            Self.decode(url, maxPixelSize: Self.maxPixelSize)
        }.value
        guard let image = decoded?.image else { return nil }
        cache.setObject(Box(image), forKey: key)
        return image
    }

    /// Drops everything (after a scan is deleted or its thumbnail rewritten).
    func removeAll() {
        cache.removeAllObjects()
    }

    nonisolated private static func decode(_ url: URL, maxPixelSize: Int) -> Decoded? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map(Decoded.init)
    }

    /// A decoded image crossing from the decoding task: immutable once made.
    private struct Decoded: @unchecked Sendable {
        let image: CGImage
    }

    private final class Box {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }
}
