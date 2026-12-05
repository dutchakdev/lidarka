import Foundation
import Testing
@testable import MeshCore

@Suite("Demo model: the vase")
struct DemoModelTests {
    static let vase = DemoModel.vase()

    @Test func sizeAndCounts() throws {
        let vase = Self.vase
        let bounds = try #require(vase.bounds)
        #expect(bounds.min.y == 0 && abs(bounds.max.y - 0.246) < 1e-6)
        // 144 mm at the widest, centred on the Y axis.
        #expect(bounds.size.x > 0.14 && bounds.size.x < 0.15 && bounds.size.z > 0.14 && bounds.size.z < 0.15)
        #expect(abs(bounds.center.x) < 1e-3 && abs(bounds.center.z) < 1e-3)
        #expect(vase.triangleCount == 31_104)
        #expect(vase.triangleCount >= 20_000 && vase.triangleCount <= 40_000)
    }

    @Test func normalsUVsAndTexture() throws {
        let vase = Self.vase
        let normals = try #require(vase.normals)
        #expect(normals.allSatisfy { abs(vectorLength($0) - 1) < 1e-5 })
        let uvs = try #require(vase.uvs)
        #expect(uvs.allSatisfy { $0.x >= 0 && $0.x <= 1 && $0.y >= 0 && $0.y <= 1 })
        let texture = try #require(vase.material?.baseColorTexture)
        #expect(vase.material?.name == "glaze")
        #expect(texture.format == .png && texture.pixelWidth == 512 && texture.pixelHeight == 256)
        #expect(texture.data == PNGEncoder.encode(DemoModel.glaze()))
        // The glaze is opaque, terracotta at the foot and cream higher up.
        let glaze = DemoModel.glaze()
        #expect(glaze.isOpaque)
        func average(_ v: Float) -> SIMD3<Float> {
            (0..<64).reduce(SIMD3<Float>.zero) { sum, step in
                let color = glaze.color(atUV: [Float(step) / 64, v])
                return sum + SIMD3(Float(color.x), Float(color.y), Float(color.z)) / 64
            }
        }
        let foot = average(0.01), body = average(0.4)
        #expect(foot.x > foot.z + 60 && body.x > 200 && body.y > 200 && body.z > 190, "foot \(foot), body \(body)")
    }

    @Test func closedAndFacingOut() throws {
        let vase = Self.vase
        // Welded by position, every edge has exactly two triangles, one in each direction.
        var index: [SIMD3<Float>: UInt32] = [:]
        let welded = vase.indices.map { vertex -> UInt32 in
            let position = vase.positions[Int(vertex)]
            if let existing = index[position] { return existing }
            index[position] = UInt32(index.count)
            return UInt32(index.count - 1)
        }
        var directed: [UInt64: Int] = [:]
        for triangle in stride(from: 0, to: welded.count, by: 3) {
            for corner in 0..<3 {
                let a = welded[triangle + corner], b = welded[triangle + (corner + 1) % 3]
                #expect(a != b)
                directed[UInt64(a) << 32 | UInt64(b), default: 0] += 1
            }
        }
        #expect(directed.values.allSatisfy { $0 == 1 })
        #expect(directed.keys.allSatisfy { directed[$0 >> 32 | ($0 & 0xFFFF_FFFF) << 32] == 1 })
        // Positive volume: the triangles wind counter-clockwise from outside. 4 mm walls and a
        // 6 mm bottom hold about 0.4 l of clay.
        let volume = Fixtures.signedVolume(vase) / 6
        #expect(volume > 0.0003 && volume < 0.0012, "volume \(volume) m³")
        // The vertex normals agree with the faces.
        let normals = vase.normals!
        for triangle in 0..<vase.triangleCount {
            let (a, b, c) = vase.triangle(triangle)
            let face = vectorCross(b - a, c - a)
            let corner = Int(vase.indices[triangle * 3])
            #expect(vectorDot(face, normals[corner]) > 0)
        }
    }

    @Test func closedBottom() throws {
        let vase = Self.vase
        // Something down-facing covers the base at y = 0, something up-facing the inside at 6 mm.
        let downAtZero = (0..<vase.triangleCount).filter { index in
            let (a, b, c) = vase.triangle(index)
            return a.y == 0 && b.y == 0 && c.y == 0 && vectorCross(b - a, c - a).y < 0
        }
        let upInside = (0..<vase.triangleCount).filter { index in
            let (a, b, c) = vase.triangle(index)
            return a.y == 0.006 && b.y == 0.006 && c.y == 0.006 && vectorCross(b - a, c - a).y > 0
        }
        #expect(downAtZero.count == 96 && upInside.count == 96)
    }

    @Test func deterministic() {
        #expect(DemoModel.vase() == Self.vase)
        #expect(DemoModel.glaze() == DemoModel.glaze())
    }

    @Test func exportsInEveryFormat() throws {
        for format in ExportFormat.allCases where format.hasPortableWriter {
            let files = try MeshExporter.export(Self.vase, format: format, options: ExportOptions(), title: "Керамічна ваза")
            #expect(!files.isEmpty && files.allSatisfy { !$0.data.isEmpty }, "\(format)")
        }
    }
}
