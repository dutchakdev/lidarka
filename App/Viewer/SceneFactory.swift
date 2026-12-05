import CoreGraphics
import Foundation
import LidarkaUI
import MeshCore
import RealityKit
import simd
import UIKit

/// How the viewer draws the model (S16): its texture, clay (the shape alone) or the triangle edges.
/// «Точність» waits for per-vertex accuracy data (not in v1.0).
enum ViewerMode: String, CaseIterable, Identifiable, Sendable {
    case texture, clay, wireframe

    var id: Self { self }
}

/// The model in a RealityKit scene with the materials each `ViewerMode` needs. The original
/// materials stay as loaded (a USDZ keeps its own); clay and wireframe replace them part by part.
@MainActor
final class ModelVisual {
    /// The model's root; add it to the scene.
    let entity: Entity
    /// World bounds in meters.
    private(set) var bounds: MeshCore.BoundingBox
    private let parts: [(entity: Entity, materials: [any RealityKit.Material])]
    private(set) var mode: ViewerMode = .texture

    init(entity: Entity) {
        self.entity = entity
        var parts: [(Entity, [any RealityKit.Material])] = []
        Self.collectParts(of: entity, into: &parts)
        self.parts = parts
        let box = entity.visualBounds(relativeTo: nil)
        bounds = MeshCore.BoundingBox(min: box.min, max: box.max)
    }

    func apply(_ mode: ViewerMode) {
        self.mode = mode
        for part in parts {
            guard var model = part.entity.components[ModelComponent.self] else { continue }
            let count = max(part.materials.count, 1)
            switch mode {
            case .texture: model.materials = part.materials
            case .clay: model.materials = Array(repeating: SceneFactory.clayMaterial, count: count)
            case .wireframe: model.materials = Array(repeating: SceneFactory.wireframeMaterial, count: count)
            }
            part.entity.components.set(model)
        }
    }

    /// Replaces the geometry of a single-mesh visual (the editor's model after an edit); the
    /// materials stay, so the texture is not decoded again.
    func update(_ mesh: TriangleMesh) throws {
        guard let part = parts.first, var model = part.entity.components[ModelComponent.self] else { return }
        model.mesh = try MeshResource.generate(from: [SceneFactory.descriptor(for: mesh, name: part.entity.name)])
        part.entity.components.set(model)
        let box = entity.visualBounds(relativeTo: nil)
        bounds = MeshCore.BoundingBox(min: box.min, max: box.max)
    }

    private static func collectParts(of entity: Entity, into parts: inout [(Entity, [any RealityKit.Material])]) {
        if let model = entity.components[ModelComponent.self] {
            parts.append((entity, model.materials))
        }
        for child in entity.children {
            collectParts(of: child, into: &parts)
        }
    }
}

/// Builds the viewer's and the editor's RealityKit content: the model from a `TriangleMesh`, a
/// USDZ or a point cloud; the light rig; the contact shadow.
@MainActor
enum SceneFactory {
    /// «Глина»: neutral grey, rough, not metal: the shape without the texture.
    static var clayMaterial: SimpleMaterial {
        SimpleMaterial(color: UIColor(white: 0.74, alpha: 1), roughness: 0.8, isMetallic: false)
    }

    /// «Сітка»: the triangles' edges, drawn as lines by the GPU (`triangleFillMode`, iOS 18+).
    static var wireframeMaterial: UnlitMaterial {
        var material = UnlitMaterial(color: uiColor(.fgSecondary, theme: .capture))
        material.triangleFillMode = .lines
        return material
    }

    /// A mesh with its texture (PBR base colour, rough, not metal), or plain clay without one.
    static func visual(for mesh: TriangleMesh, name: String = "model") async throws -> ModelVisual {
        let resource = try MeshResource.generate(from: [descriptor(for: mesh, name: name)])
        var material: any RealityKit.Material = clayMaterial
        if let texture = mesh.material?.baseColorTexture, mesh.uvs != nil,
           let image = await decodedImage(texture.data, maxPixelSide: 4_096) {
            let textureResource = try await TextureResource(
                image: image.cgImage, withName: nil, options: TextureResource.CreateOptions(semantic: .color))
            var pbr = PhysicallyBasedMaterial()
            pbr.baseColor = PhysicallyBasedMaterial.BaseColor(texture: MaterialParameters.Texture(textureResource))
            pbr.roughness = 0.9
            pbr.metallic = 0.0
            material = pbr
        }
        let entity = ModelEntity(mesh: resource, materials: [material])
        entity.name = name
        return ModelVisual(entity: entity)
    }

    /// A USDZ as RealityKit loads it: its own materials, its own units (RealityKit applies the
    /// stage's `metersPerUnit`).
    static func visual(loadingUSDZ url: URL) async throws -> ModelVisual {
        let entity = try await Entity(contentsOf: url)
        return ModelVisual(entity: entity)
    }

    /// A point cloud as small tetrahedra (RealityKit draws no points), coloured through a palette
    /// texture, unlit (the colours are the capture's).
    static func visual(for cloud: PointCloud) async throws -> ModelVisual {
        let display = try PointCloudDisplay.mesh(for: cloud)
        let resource = try MeshResource.generate(from: [descriptor(for: display.mesh, name: "points")])
        var material: any RealityKit.Material = clayMaterial
        if let palette = display.palette, let image = ImageCoding.cgImage(palette) {
            let texture = try await TextureResource(
                image: image, withName: nil,
                options: TextureResource.CreateOptions(semantic: .color, mipmapsMode: .none))
            var unlit = UnlitMaterial()
            unlit.color = UnlitMaterial.BaseColor(texture: MaterialParameters.Texture(texture))
            material = unlit
        }
        let entity = ModelEntity(mesh: resource, materials: [material])
        entity.name = "points"
        return ModelVisual(entity: entity)
    }

    /// The mesh's buffers for RealityKit. Normals are computed when the mesh has none.
    nonisolated static func descriptor(for mesh: TriangleMesh, name: String) -> MeshDescriptor {
        let mesh = mesh.normals == nil ? mesh.withComputedNormals() : mesh
        var descriptor = MeshDescriptor(name: name)
        descriptor.positions = MeshBuffers.Positions(mesh.positions)
        if let normals = mesh.normals {
            descriptor.normals = MeshBuffers.Normals(normals)
        }
        if let uvs = mesh.uvs {
            descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        }
        descriptor.primitives = .triangles(mesh.indices)
        return descriptor
    }

    /// Soft light from above and the front, the way the design shows the model: a bright
    /// environment (image-based light from a generated sky gradient) plus a key light for the
    /// shape. Without the environment (it failed to build) the key and fill lights alone.
    static func lightRig(for model: Entity) async -> Entity {
        let rig = Entity()
        rig.name = "lights"

        let key = DirectionalLight()
        key.light = DirectionalLightComponent(color: .white, intensity: 2_400)
        key.look(at: .zero, from: SIMD3<Float>(-0.6, 1.2, 1), relativeTo: nil)
        rig.addChild(key)

        let fill = DirectionalLight()
        fill.light = DirectionalLightComponent(color: .white, intensity: 700)
        fill.look(at: .zero, from: SIMD3<Float>(0.8, 0.3, -0.9), relativeTo: nil)
        rig.addChild(fill)

        if let sky = skyGradient(),
           let environment = try? await EnvironmentResource(equirectangular: sky, withName: nil) {
            let probe = Entity()
            probe.components.set(ImageBasedLightComponent(source: .single(environment), intensityExponent: 0.4))
            rig.addChild(probe)
            receiveLight(from: probe, on: model)
        }
        return rig
    }

    /// The soft shadow under the model (sheet 13): a dark disc with a radial opacity falloff on the
    /// model's floor.
    static func contactShadow(under bounds: MeshCore.BoundingBox) async -> Entity? {
        let size = bounds.size
        let width = max(size.x, size.z) * 1.25
        guard width > 0, width.isFinite, let opacity = radialFalloff() else { return nil }
        guard let texture = try? await TextureResource(
            image: opacity, withName: nil, options: TextureResource.CreateOptions(semantic: .raw))
        else { return nil }
        var material = UnlitMaterial(color: .black)
        material.blending = .transparent(opacity: .init(scale: 0.55, texture: MaterialParameters.Texture(texture)))
        let plane = ModelEntity(mesh: .generatePlane(width: width, depth: width * 0.62), materials: [material])
        plane.name = "shadow"
        plane.position = SIMD3(bounds.center.x, bounds.min.y - 0.0005, bounds.center.z)
        return plane
    }

    static func uiColor(_ token: ColorToken, theme: Theme) -> UIColor {
        let value = token.value(in: theme)
        return UIColor(red: value.red, green: value.green, blue: value.blue, alpha: 1)
    }

    // MARK: Helpers

    /// A decoded image that may cross actors (Core Graphics images are immutable).
    struct DecodedImage: @unchecked Sendable {
        let cgImage: CGImage
    }

    /// Decodes off the main actor: a 4K JPEG takes tens of milliseconds.
    private static func decodedImage(_ data: Data, maxPixelSide: Int) async -> DecodedImage? {
        await Task.detached(priority: .userInitiated) {
            ImageCoding.cgImage(from: data, maxPixelSide: maxPixelSide).map(DecodedImage.init)
        }.value
    }

    private static func receiveLight(from probe: Entity, on entity: Entity) {
        if entity.components[ModelComponent.self] != nil {
            entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: probe))
        }
        for child in entity.children {
            receiveLight(from: probe, on: child)
        }
    }

    /// A 2:1 equirectangular sky: bright above, a warm grey horizon, dark ground.
    private static func skyGradient() -> CGImage? {
        let width = 64, height = 32
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            let t = Double(row) / Double(height - 1)  // 0 top … 1 bottom
            let value: Double
            if t < 0.5 {
                value = 0.95 - 0.35 * (t / 0.5)
            } else {
                value = 0.6 - 0.45 * ((t - 0.5) / 0.5)
            }
            let byte = UInt8(max(0, min(255, value * 255)))
            for column in 0..<width {
                let index = (row * width + column) * 4
                pixels[index] = byte
                pixels[index + 1] = byte
                pixels[index + 2] = UInt8(max(0, min(255, value * 245)))
            }
        }
        guard let image = RGBAImage(width: width, height: height, pixels: pixels) else { return nil }
        return ImageCoding.cgImage(image)
    }

    /// White in the middle fading to black at the rim (only the red channel is read as opacity).
    private static func radialFalloff() -> CGImage? {
        let side = 64
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        let center = Double(side - 1) / 2
        for y in 0..<side {
            for x in 0..<side {
                let dx = (Double(x) - center) / center, dy = (Double(y) - center) / center
                let r = min(1, (dx * dx + dy * dy).squareRoot())
                let value = UInt8(max(0, min(255, pow(1 - r, 1.6) * 255)))
                let index = (y * side + x) * 4
                pixels[index] = value
                pixels[index + 1] = value
                pixels[index + 2] = value
            }
        }
        guard let image = RGBAImage(width: side, height: side, pixels: pixels) else { return nil }
        return ImageCoding.cgImage(image)
    }
}

/// A point cloud as triangles RealityKit can draw: a small tetrahedron per point, its colour taken
/// from a palette texture (one texel per point). Big clouds are thinned first.
enum PointCloudDisplay {
    static let maxPoints = 150_000
    static let paletteWidth = 1_024

    struct Result {
        var mesh: TriangleMesh
        /// One texel per point (row-major, top row first); nil for a cloud without colours.
        var palette: RGBAImage?
    }

    static func mesh(for cloud: PointCloud, maxPoints: Int = maxPoints) throws -> Result {
        let points = cloud.count > maxPoints ? MeshSimplifier.simplify(cloud, targetPoints: maxPoints) : cloud
        guard points.count > 0, let bounds = points.bounds else { throw ModelLoadError.empty }
        let diagonal = simd_length(bounds.size)
        // A point's size: about 1/300 of the cloud, at least half a millimetre.
        let half = max(diagonal / 600, 0.0005)
        let corners: [SIMD3<Float>] = [
            SIMD3(1, 1, 1), SIMD3(1, -1, -1), SIMD3(-1, 1, -1), SIMD3(-1, -1, 1),
        ].map { $0 / Float(3).squareRoot() }
        // Faces wound counter-clockwise seen from outside.
        let faces: [UInt32] = [0, 1, 2, 0, 3, 1, 0, 2, 3, 1, 3, 2]

        let count = points.count
        let colors = points.colors
        let width = min(paletteWidth, count)
        let height = (count + width - 1) / width

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        positions.reserveCapacity(count * 4)
        normals.reserveCapacity(count * 4)
        indices.reserveCapacity(count * 12)
        if colors != nil { uvs.reserveCapacity(count * 4) }
        var pixels = colors != nil ? [UInt8](repeating: 255, count: width * height * 4) : []

        for (index, point) in points.positions.enumerated() {
            let base = UInt32(positions.count)
            for corner in corners {
                positions.append(point + corner * half)
                normals.append(corner)
            }
            for face in faces {
                indices.append(base + face)
            }
            if let colors {
                let column = index % width, row = index / width
                let uv = SIMD2<Float>((Float(column) + 0.5) / Float(width), 1 - (Float(row) + 0.5) / Float(height))
                for _ in corners { uvs.append(uv) }
                let color = colors[index]
                let pixel = (row * width + column) * 4
                pixels[pixel] = color.x
                pixels[pixel + 1] = color.y
                pixels[pixel + 2] = color.z
            }
        }
        let mesh = try TriangleMesh(
            positions: positions, indices: indices, normals: normals, uvs: colors != nil ? uvs : nil, material: nil)
        let palette = colors != nil ? RGBAImage(width: width, height: height, pixels: pixels) : nil
        return Result(mesh: mesh, palette: palette)
    }
}
