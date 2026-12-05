import Foundation
import MeshCore

/// The texture bake's pixel access on MeshCore's `RGBAImage` (row-major, top row first): keyframes
/// decoded by the app (ImageIO) and the atlas being baked. Encoding is the app's job.
extension RGBAImage {
    /// A new opaque image filled with one colour.
    public init(width: Int, height: Int, fill: SIMD3<UInt8>) {
        precondition(width > 0 && height > 0, "image size")
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for offset in Swift.stride(from: 0, to: pixels.count, by: 4) {
            pixels[offset] = fill.x
            pixels[offset + 1] = fill.y
            pixels[offset + 2] = fill.z
        }
        self.init(width: width, height: height, pixels: pixels)!
    }

    @inline(__always)
    public func texel(_ x: Int, _ y: Int) -> SIMD3<UInt8> {
        let offset = (y * width + x) * 4
        return SIMD3(pixels[offset], pixels[offset + 1], pixels[offset + 2])
    }

    @inline(__always)
    public mutating func setTexel(_ x: Int, _ y: Int, _ color: SIMD3<UInt8>) {
        let offset = (y * width + x) * 4
        pixels[offset] = color.x
        pixels[offset + 1] = color.y
        pixels[offset + 2] = color.z
        pixels[offset + 3] = 255
    }

    /// Bilinear sample at continuous pixel coordinates (pixel centres at integers), clamped to the
    /// edges (a crop near the border must not wrap around like a renderer's UV lookup).
    @inline(__always)
    public func sample(x: Float, y: Float) -> SIMD3<Float> {
        let cx = min(max(x.isFinite ? x : 0, 0), Float(width - 1))
        let cy = min(max(y.isFinite ? y : 0, 0), Float(height - 1))
        let x0 = Int(cx), y0 = Int(cy)
        let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
        let fx = cx - Float(x0), fy = cy - Float(y0)
        func value(_ x: Int, _ y: Int) -> SIMD3<Float> {
            let c = texel(x, y)
            return SIMD3(Float(c.x), Float(c.y), Float(c.z))
        }
        let top = value(x0, y0) * (1 - fx) + value(x1, y0) * fx
        let bottom = value(x0, y1) * (1 - fx) + value(x1, y1) * fx
        return top * (1 - fy) + bottom * fy
    }
}
