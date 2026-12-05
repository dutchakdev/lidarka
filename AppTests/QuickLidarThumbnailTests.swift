import CoreGraphics
import Foundation
import FusionCore
import ImageIO
import MeshCore
import Testing
@testable import Lidarka

/// The library card's picture of a Quick LiDAR scan: a keyframe in the sensor's orientation,
/// turned the way its pose says the device was held (`KeyframeOrientation`).
@MainActor
@Suite("Quick LiDAR: the thumbnail")
struct QuickLidarThumbnailTests {
    /// A 4×2 keyframe with the world's top (red) on the edge `orientation` names, the rest blue.
    static func keyframe(topFor orientation: KeyframeOrientation) -> RGBAImage? {
        let width = 4, height = 2
        var pixels: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width {
                let isTop = switch orientation {
                case .up: y == 0
                case .down: y == height - 1
                case .right: x == 0
                case .left: x == width - 1
                }
                pixels += isTop ? [255, 0, 0, 255] : [0, 0, 255, 255]
            }
        }
        return RGBAImage(width: width, height: height, pixels: pixels)
    }

    @Test(arguments: KeyframeOrientation.allCases)
    func eachOrientationTurnsTheWorldsTopUp(_ orientation: KeyframeOrientation) throws {
        let image = try #require(Self.keyframe(topFor: orientation).flatMap { ImageCoding.cgImage($0) })
        let upright = try #require(QuickLidarModelWriter.rotated(image, CGImagePropertyOrientation(orientation)))
        let turned = try #require(ImageCoding.rgba(upright))
        let quarter = orientation == .right || orientation == .left
        #expect(turned.width == (quarter ? 2 : 4) && turned.height == (quarter ? 4 : 2))
        for y in 0..<turned.height {
            for x in 0..<turned.width {
                let red = turned.pixels[(y * turned.width + x) * 4]
                #expect((red > 127) == (y == 0), "\(orientation) at \(x), \(y)")
            }
        }
    }

    @Test func aLevelCameraKeepsTheSensorsLandscape() throws {
        let root = QuickLidarFixtures.temporaryDirectory("quick-lidar-thumbnail")
        defer { try? FileManager.default.removeItem(at: root) }
        let capture = root.appending(path: "capture", directoryHint: .isDirectory)
        try LidarReplayEngineTests.writeCapture(into: capture)
        let thumbnail = root.appending(path: "thumbnail.jpg")
        #expect(QuickLidarModelWriter.writeThumbnail(capture: capture, to: thumbnail))
        // The orbit's camera keeps the world's up: no turn (portrait would be 240×320).
        let colour = QuickLidarFixtures.colour
        #expect(CaptureFixtures.pixelSize(of: thumbnail) == CGSize(width: colour.width, height: colour.height))
    }

    @Test func noKeyframesNoThumbnail() throws {
        let root = QuickLidarFixtures.temporaryDirectory("quick-lidar-thumbnail-empty")
        defer { try? FileManager.default.removeItem(at: root) }
        let capture = root.appending(path: "capture", directoryHint: .isDirectory)
        try LidarReplayEngineTests.writeCapture(into: capture, frames: 0)
        let thumbnail = root.appending(path: "thumbnail.jpg")
        #expect(!QuickLidarModelWriter.writeThumbnail(capture: capture, to: thumbnail))
        #expect(!FileManager.default.fileExists(atPath: thumbnail.path))
    }
}
