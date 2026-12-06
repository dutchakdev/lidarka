import CoreGraphics
import Foundation
import FusionCore
import ImageIO
import MeshCore

/// Keyframe pictures for the on-device models: decoded small, turned upright, and to and from the
/// portable `RGBAImage`.
public enum KeyframePictures {
    /// A keyframe JPEG decoded with its longer side at most `maxSide` pixels, in the keyframe's own
    /// (sensor) orientation: keyframes carry no EXIF orientation.
    public static func decode(_ url: URL, maxSide: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceCreateThumbnailWithTransform: false,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The picture turned upright (`KeyframeOrientation`: `.right` a quarter clockwise, `.left` a
    /// quarter counter-clockwise, `.down` half a turn), scaled so its longer side is at most `maxSide`.
    public static func turnedUpright(_ image: CGImage, orientation: KeyframeOrientation, maxSide: Int = .max) -> CGImage? {
        let scale = min(1, Double(maxSide) / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        let size = orientation.uprightSize(width: width, height: height)
        guard let context = CGContext(
            data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        // Core Graphics' y points up; the turns are the EXIF ones seen on screen.
        switch orientation {
        case .up:
            break
        case .right:
            context.translateBy(x: 0, y: CGFloat(width))
            context.rotate(by: -.pi / 2)
        case .left:
            context.translateBy(x: CGFloat(height), y: 0)
            context.rotate(by: .pi / 2)
        case .down:
            context.translateBy(x: CGFloat(width), y: CGFloat(height))
            context.rotate(by: .pi)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// An `RGBAImage` as a `CGImage` (sRGB, opaque).
    public static func cgImage(_ picture: RGBAImage) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(picture.pixels) as CFData) else { return nil }
        return CGImage(
            width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: picture.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// A `CGImage`'s pixels as an `RGBAImage` (sRGB, top row first).
    public static func rgbaImage(_ image: CGImage) -> RGBAImage? {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        for i in stride(from: 3, to: pixels.count, by: 4) { pixels[i] = 255 }
        return RGBAImage(width: width, height: height, pixels: pixels)
    }
}
