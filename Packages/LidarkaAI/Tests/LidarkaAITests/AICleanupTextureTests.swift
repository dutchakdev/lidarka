import Foundation
import FusionCore
import MeshCore
import Testing
@testable import LidarkaAI

/// AI cleanup's new model, through ImageIO: the texture the device writes holds the object's
/// pixels and none of the room's (`CutOutTexture`, tested on Linux on raw pixels).
@Suite("AI cleanup: the saved texture, through ImageIO")
struct AICleanupTextureTests {
    static let object = SIMD3<UInt8>(200, 40, 30)
    static let room = SIMD3<UInt8>(30, 40, 200)

    /// The object's chart in the top left quarter, the room everywhere else.
    static func atlas(size: Int = 128) -> RGBAImage {
        var image = RGBAImage(width: size, height: size, fill: room)
        for y in 0..<(size / 2) {
            for x in 0..<(size / 2) { image.setTexel(x, y, object) }
        }
        return image
    }

    static func mesh(_ texture: MeshTexture?) throws -> TriangleMesh {
        try TriangleMesh(
            positions: [SIMD3(0, 0, 0), SIMD3(0.1, 0, 0), SIMD3(0.1, 0.1, 0), SIMD3(0, 0.1, 0)],
            indices: [0, 1, 2, 0, 2, 3],
            uvs: [SIMD2(0.1, 0.6), SIMD2(0.4, 0.6), SIMD2(0.4, 0.9), SIMD2(0.1, 0.9)],
            material: texture.map { MeshMaterial(name: "scan", baseColorTexture: $0) })
    }

    /// Near the room's blue (JPEG moves colours a little).
    static func looksLikeRoom(_ colour: SIMD3<UInt8>) -> Bool {
        abs(Int(colour.x) - Int(room.x)) < 40 && abs(Int(colour.y) - Int(room.y)) < 40 && abs(Int(colour.z) - Int(room.z)) < 40
    }

    @Test(arguments: [MeshTexture.Format.png, .jpeg])
    func theRoomIsNotInTheSavedTexture(_ format: MeshTexture.Format) throws {
        let source = try #require(AICleanupRunner.encode(Self.atlas(), as: format, quality: 0.9))
        let before = try Self.mesh(try MeshTexture(encoded: source))
        let decodedBefore = try #require(AICleanupRunner.decode(source))
        let roomBefore = (0..<(decodedBefore.width * decodedBefore.height)).filter {
            Self.looksLikeRoom(decodedBefore.texel($0 % decodedBefore.width, $0 / decodedBefore.width))
        }
        #expect(!roomBefore.isEmpty, "the test would not see the room")

        let (after, note) = AICleanupRunner.keepingOnlyItsOwnTexture(before)
        guard case .rebuilt(let from, let to, let kept, _) = note else {
            Issue.record("texture not rebuilt: \(note)")
            return
        }
        #expect(from == 128 && to < 64 && kept > 0)
        let texture = try #require(after.material?.baseColorTexture)
        #expect(texture.format == format)
        let image = try #require(AICleanupRunner.decode(texture.data))
        let texels = (0..<(image.width * image.height)).map { image.texel($0 % image.width, $0 / image.width) }
        #expect(!texels.contains(where: Self.looksLikeRoom))
        // The triangles still land on the object.
        let uvs = try #require(after.uvs)
        let centre = (uvs[0] + uvs[1] + uvs[2]) / 3
        let colour = image.color(atUV: centre)
        #expect(abs(Int(colour.x) - Int(Self.object.x)) < 30 && abs(Int(colour.z) - Int(Self.object.z)) < 30)
    }

    @Test func anUnreadableTextureIsDroppedNotKept() throws {
        // A PNG signature with nothing readable after its size.
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13]
        bytes += Array("IHDR".utf8) + [0, 0, 0, 64, 0, 0, 0, 64, 8, 2, 0, 0, 0, 0, 0, 0, 0]
        let broken = try MeshTexture(encoded: Data(bytes))
        let (after, note) = AICleanupRunner.keepingOnlyItsOwnTexture(try Self.mesh(broken))
        #expect(note == .dropped)
        #expect(after.material?.baseColorTexture == nil)
        #expect(after.triangleCount == 2)
    }

    @Test func aModelWithoutATextureIsLeftAsItIs() throws {
        let mesh = try Self.mesh(nil)
        let (after, note) = AICleanupRunner.keepingOnlyItsOwnTexture(mesh)
        #expect(note == .untextured)
        #expect(after == mesh)
    }
}
