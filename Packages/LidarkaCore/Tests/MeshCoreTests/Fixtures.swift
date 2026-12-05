import Foundation
@testable import MeshCore

/// Meshes and images shared by the MeshCore tests.
enum Fixtures {
    /// A valid 4×4 RGB PNG (a terracotta/cream checkerboard), 81 bytes.
    static let png = Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x04, 0x08, 0x02, 0x00, 0x00, 0x00, 0x26, 0x93, 0x09,
        0x29, 0x00, 0x00, 0x00, 0x18, 0x49, 0x44, 0x41, 0x54, 0x78, 0xDA, 0x63, 0xB8, 0xD9, 0x13, 0xF5,
        0xE9, 0xD9, 0x0D, 0x08, 0xC9, 0x00, 0x67, 0x01, 0x49, 0x06, 0x9C, 0x32, 0x00, 0x9F, 0x59, 0x23,
        0x79, 0xAD, 0x30, 0x4A, 0x17, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60,
        0x82,
    ])

    /// The start of a baseline JPEG, 640 × 480: SOI, an APP0 (JFIF) segment, then SOF0.
    static let jpegHeader = Data([
        0xFF, 0xD8,
        0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00,
        0xFF, 0xC0, 0x00, 0x11, 0x08, 0x01, 0xE0, 0x02, 0x80, 0x03, 0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01,
        0xFF, 0xD9,
    ])

    static func pngTexture() throws -> MeshTexture {
        try MeshTexture(encoded: png)
    }

    /// A 10 cm cube centred at (0, 0.05, 0) — standing on the floor, as a capture would be: 24
    /// vertices (4 per face, face normals, the full texture per face), 12 counter-clockwise
    /// triangles, a "ceramic" material with the PNG.
    static func cube(textured: Bool = true) throws -> TriangleMesh {
        let half: Float = 0.05
        let lift = SIMD3<Float>(0, half, 0)
        // (normal, u, v) with u × v = normal, so (−u−v, +u−v, +u+v, −u+v) is counter-clockwise from outside.
        let faces: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
            ([1, 0, 0], [0, 1, 0], [0, 0, 1]), ([-1, 0, 0], [0, 0, 1], [0, 1, 0]),
            ([0, 1, 0], [0, 0, 1], [1, 0, 0]), ([0, -1, 0], [1, 0, 0], [0, 0, 1]),
            ([0, 0, 1], [1, 0, 0], [0, 1, 0]), ([0, 0, -1], [0, 1, 0], [1, 0, 0]),
        ]
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        for (normal, u, v) in faces {
            let base = UInt32(positions.count)
            for (su, sv) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                positions.append((normal + u * su + v * sv) * half + lift)
                normals.append(normal)
                uvs.append(SIMD2((su + 1) / 2, (sv + 1) / 2))
            }
            indices += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
        let material = textured ? MeshMaterial(name: "ceramic", baseColorTexture: try pngTexture()) : nil
        return try TriangleMesh(
            positions: positions, indices: indices, normals: textured ? normals : nil,
            uvs: textured ? uvs : nil, material: material)
    }

    /// A UV sphere with a bumpy surface, like a scanned vase: `rings` × `segments` quads, a UV
    /// seam (the first column repeated with u = 1), triangle fans at the poles, smooth normals and,
    /// optionally, a material whose "texture" is `textureBytes` long (a PNG signature, then noise).
    static func bumpySphere(
        rings: Int = 100, segments: Int = 200, radius: Float = 0.12,
        center: SIMD3<Float> = [0.02, 0.15, -0.01], textureBytes: Int = 0
    ) throws -> TriangleMesh {
        var generator = LinearCongruential(seed: 7)
        let bumps = (0...rings).map { _ in (0..<segments).map { _ in 1 + 0.01 * (generator.unit() - 0.5) } }
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        for ring in 0...rings {
            let theta = Float.pi * Float(ring) / Float(rings)
            for segment in 0...segments {
                let phi = 2 * Float.pi * Float(segment % segments) / Float(segments)  // the seam column repeats column 0 exactly
                // Poles and the seam reuse the same bump, so duplicated vertices coincide exactly.
                let bump = (ring == 0 || ring == rings) ? 1 : bumps[ring][segment % segments]
                let direction = SIMD3<Float>(sin(theta) * cos(phi), cos(theta), -sin(theta) * sin(phi))
                let pole = ring == 0 ? SIMD3<Float>(0, 1, 0) : ring == rings ? SIMD3<Float>(0, -1, 0) : direction
                positions.append(center + pole * radius * bump)
                normals.append(pole)
                uvs.append(SIMD2(Float(segment) / Float(segments), 1 - Float(ring) / Float(rings)))
            }
        }
        let columns = UInt32(segments + 1)
        var indices: [UInt32] = []
        for ring in 0..<UInt32(rings) {
            for segment in 0..<UInt32(segments) {
                let a = ring * columns + segment, b = a + columns, c = b + 1, d = a + 1
                if ring != 0 { indices += [a, b, d] }
                if ring != UInt32(rings) - 1 { indices += [d, b, c] }
            }
        }
        var material: MeshMaterial?
        if textureBytes > 0 {
            var image = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
            image.append(contentsOf: (8..<textureBytes).map { _ in UInt8(truncatingIfNeeded: generator.next()) })
            material = MeshMaterial(
                name: "scan", baseColorTexture: try MeshTexture(data: image, format: .png, pixelWidth: 4096, pixelHeight: 4096))
        }
        return try TriangleMesh(positions: positions, indices: indices, normals: normals, uvs: uvs, material: material)
    }

    /// Six times the signed volume: positive when triangles wind counter-clockwise from outside.
    static func signedVolume(_ mesh: TriangleMesh) -> Float {
        (0..<mesh.triangleCount).reduce(0) { total, index in
            let (a, b, c) = mesh.triangle(index)
            let cross = SIMD3<Float>(b.y * c.z - b.z * c.y, b.z * c.x - b.x * c.z, b.x * c.y - b.y * c.x)
            return total + (a * cross).sum()
        }
    }
}

/// A tiny deterministic generator (Knuth's MMIX constants), so fixtures are identical everywhere.
struct LinearCongruential {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 33
    }

    /// A Float in [0, 1).
    mutating func unit() -> Float {
        Float(next() % 1_000_000) / 1_000_000
    }
}

/// Little-endian reads for parsing writer output.
extension Data {
    func uint16(at offset: Int) -> UInt16 {
        self[startIndex + offset..<startIndex + offset + 2].enumerated().reduce(0) { $0 | UInt16($1.element) << (8 * $1.offset) }
    }

    func uint32(at offset: Int) -> UInt32 {
        self[startIndex + offset..<startIndex + offset + 4].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) }
    }

    func float(at offset: Int) -> Float {
        Float(bitPattern: uint32(at: offset))
    }

    func bytes(_ offset: Int, _ count: Int) -> Data {
        Data(self[startIndex + offset..<startIndex + offset + count])
    }

    var text: String { String(decoding: self, as: UTF8.self) }
}
