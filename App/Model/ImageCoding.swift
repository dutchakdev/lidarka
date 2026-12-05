import CoreGraphics
import Foundation
import ImageIO
import MeshCore
import UniformTypeIdentifiers

/// Pixels for the Apple layer: decoding textures, resizing them for export (S20 «Текстура»),
/// encoding, and RGBA buffers for MeshCore (point-cloud colours, the demo). MeshCore never
/// touches pixels; this does, with ImageIO and Core Graphics.
enum ImageCoding {
    enum Failure: Error, Equatable {
        case undecodable
        case unencodable
    }

    /// The image at full size.
    static func cgImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// The image with its longest side at most `maxPixelSide`, decoded at that size (ImageIO's
    /// thumbnailer never holds the full-size bitmap).
    static func cgImage(from data: Data, maxPixelSide: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSide,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// JPEG (quality 0.9: textures are photos) or PNG bytes.
    static func encode(_ image: CGImage, as format: MeshTexture.Format, quality: Double = 0.9) -> Data? {
        let type: UTType = format == .png ? .png : .jpeg
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else {
            return nil
        }
        let properties: [CFString: Any] = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: quality] : [:]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// A texture as `MeshTexture`: PNG when the image has alpha, JPEG otherwise.
    static func texture(from image: CGImage) throws -> MeshTexture {
        let format: MeshTexture.Format = hasAlpha(image) ? .png : .jpeg
        guard let data = encode(image, as: format) else { throw Failure.unencodable }
        return try MeshTexture(encoded: data)
    }

    /// The texture at the size the export asks for: unchanged when it is already small enough
    /// (`TextureSize.targetPixelSize` never enlarges), otherwise decoded at the target size and
    /// re-encoded in its own format.
    static func resized(_ texture: MeshTexture, to size: TextureSize) throws -> MeshTexture {
        let target = size.targetPixelSize(width: texture.pixelWidth, height: texture.pixelHeight)
        guard target.width != texture.pixelWidth || target.height != texture.pixelHeight else { return texture }
        guard let image = cgImage(from: texture.data, maxPixelSide: max(target.width, target.height)) else {
            throw Failure.undecodable
        }
        guard let data = encode(image, as: texture.format) else { throw Failure.unencodable }
        return try MeshTexture(encoded: data)
    }

    /// The mesh with its base-colour texture resized for `size`.
    static func resizingTexture(of mesh: TriangleMesh, to size: TextureSize) throws -> TriangleMesh {
        guard var material = mesh.material, let texture = material.baseColorTexture else { return mesh }
        material.baseColorTexture = try resized(texture, to: size)
        var result = mesh
        result.material = material
        return result
    }

    /// 8-bit RGBA, top row first, colours in sRGB (what MeshCore's `RGBAImage` expects).
    static func rgba(_ image: CGImage) -> RGBAImage? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return RGBAImage(width: width, height: height, pixels: pixels)
    }

    /// An image from RGBA pixels (top row first).
    static func cgImage(_ image: RGBAImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(image.pixels) as CFData)
        else { return nil }
        return CGImage(
            width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: image.width * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// A JPEG thumbnail of at most `maxPixelSide`, for a scan's `thumbnail.jpg`.
    static func thumbnailJPEG(_ image: CGImage, maxPixelSide: Int = 720) -> Data? {
        guard let data = encode(image, as: .png),
              let small = cgImage(from: data, maxPixelSide: maxPixelSide)
        else { return nil }
        return encode(small, as: .jpeg, quality: 0.85)
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
    }
}
