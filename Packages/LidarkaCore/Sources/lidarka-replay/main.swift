// lidarka-replay: fuses a Quick LiDAR capture from a developer report with the CPU reference and
// prints what the mesh looks like (docs/dev/diagnostics.md, «Відтворити скан на Linux»).
//
//   scripts/diag/replay.sh reports/<name>                       # through Docker, as the tests run
//   lidarka-replay <capture | report folder> [--voxel <m>] [--keep-mirrors] [--no-pose-gate] [--every-frame]
//                  [--ply <final.ply>] [--raw-ply <raw.ply>] [--mirrors-ply <removed.ply>] [--untextured-ply <untextured.ply>]
//                  [--pictures <folder>] [--no-colour] [--atlas-ppm <atlas.ppm>] [--views-ppm <prefix>]
//
// <capture> is a scan's `capture/` folder (with `lidar/session.json`); a report folder or a scan
// bundle works too (`scan/capture`, `capture`). Exit 0 with a mesh, 1 without one, 2 on bad usage.
// --pictures: the keyframes decoded beforehand (Linux has no JPEG decoder here) as binary PPM, named
// like the JPEGs (`kf-000001.ppm`), at the app's decode size, e.g.
//   magick kf-000001.jpg -resize 1280x1280 pictures/kf-000001.ppm
// so the bake and the colour step (gains, seam levelling) work on real colours. --no-colour skips the
// colour step (the atlas as before it); --atlas-ppm writes the finished atlas; --views-ppm renders the
// textured model from four recorded camera poses (`<prefix>-1.ppm` …, 640×480) to look at its seams.
import Foundation
import FusionCore
import MeshCore

let usage = "usage: lidarka-replay <capture-folder> [--voxel <metres>] [--keep-mirrors] [--no-pose-gate] [--every-frame] [--ply <final.ply>] [--raw-ply <raw.ply>] [--mirrors-ply <removed.ply>] [--untextured-ply <untextured.ply>] [--pictures <folder>] [--no-colour] [--atlas-ppm <atlas.ppm>] [--views-ppm <prefix>]"

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var folder: String?
var voxel: Float?
var finalPLY: String?
var rawPLY: String?
var keepMirrors = false
var poseGate = true
var mirrorsPLY: String?
var everyFrame = false
var untexturedPLY: String?
var picturesFolder: String?
var colour = true
var atlasPPM: String?
var viewsPPM: String?
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--voxel":
        guard let value = arguments.first.flatMap(Float.init), value > 0 else { fail(usage, code: 2) }
        voxel = value
        arguments.removeFirst()
    case "--keep-mirrors":
        keepMirrors = true
    case "--no-pose-gate":
        // Fuse the frames held after pose jumps too: what the scan looked like before the gate.
        poseGate = false
    case "--every-frame":
        everyFrame = true
    case "--pictures":
        guard let value = arguments.first else { fail(usage, code: 2) }
        picturesFolder = value
        arguments.removeFirst()
    case "--no-colour":
        colour = false
    case "--atlas-ppm":
        guard let value = arguments.first else { fail(usage, code: 2) }
        atlasPPM = value
        arguments.removeFirst()
    case "--views-ppm":
        guard let value = arguments.first else { fail(usage, code: 2) }
        viewsPPM = value
        arguments.removeFirst()
    case "--untextured-ply":
        guard let value = arguments.first else { fail(usage, code: 2) }
        untexturedPLY = value
        arguments.removeFirst()
    case "--ply":
        guard let value = arguments.first else { fail(usage, code: 2) }
        finalPLY = value
        arguments.removeFirst()
    case "--mirrors-ply":
        guard let value = arguments.first else { fail(usage, code: 2) }
        mirrorsPLY = value
        arguments.removeFirst()
    case "--raw-ply":
        guard let value = arguments.first else { fail(usage, code: 2) }
        rawPLY = value
        arguments.removeFirst()
    case "-h", "--help":
        print(usage)
        exit(0)
    default:
        guard folder == nil, !argument.hasPrefix("-") else { fail(usage, code: 2) }
        folder = argument
    }
}
guard let folder else { fail(usage, code: 2) }

/// The capture folder inside whatever was given.
func captureFolder(_ path: String) -> URL? {
    let root = URL(fileURLWithPath: path, isDirectory: true)
    for candidate in [root, root.appendingPathComponent("capture"), root.appendingPathComponent("scan/capture")] {
        let session = candidate.appendingPathComponent(LidarCaptureFormat.folder).appendingPathComponent(LidarCaptureFormat.sessionFile)
        if FileManager.default.fileExists(atPath: session.path) { return candidate }
    }
    return nil
}

func text(_ value: Double, _ digits: Int = 3) -> String {
    guard value.isFinite else { return "\(value)" }
    var scale = 1.0
    for _ in 0..<digits { scale *= 10 }
    let rounded = (value * scale).rounded() / scale
    return "\(rounded)"
}

func vector(_ v: SIMD3<Float>) -> String {
    "(\(text(Double(v.x))), \(text(Double(v.y))), \(text(Double(v.z))))"
}

func describe(_ name: String, _ stats: MeshStats, longEdge: Float) -> String {
    var line = "\(name): \(stats.triangles) triangles · \(stats.vertices) vertices"
    if let bounds = stats.bounds {
        line += " · bounds \(vector(bounds.min)) → \(vector(bounds.max)) m, size \(vector(bounds.size)) m"
    } else {
        line += " · no bounds"
    }
    line += "\n  longest edge \(text(Double(stats.longestEdge), 4)) m · \(stats.longEdgeTriangles) triangles with an edge > \(text(Double(longEdge), 3)) m"
    line += " · \(stats.nonFiniteVertices) non-finite vertices · \(stats.degenerateTriangles) degenerate"
    return line
}

func describeMirrors(_ report: QuickLidarReconstruction.GeometryReport, kept: Bool) -> String {
    guard !kept else { return "mirrors: kept (--keep-mirrors)" }
    let mirrors = report.mirrors
    var line = "mirrors: \(mirrors.mirrors.count) found · \(mirrors.wallsChecked) walls checked · \(mirrors.removedTriangles) triangles removed · \(text(report.mirrorSeconds, 2)) s"
    for wall in mirrors.walls {
        if wall.visited {
            line += "\n  wall   normal \(vector(wall.normal)) through \(vector(wall.centre)) (\(text(Double(wall.area), 2)) m²) · the camera was behind it: not checked"
            continue
        }
        let share = wall.evidenceArea > 0 ? Double(wall.matchedArea / wall.evidenceArea) * 100 : 0
        line += "\n  \(wall.isMirror ? "mirror" : "wall  ") normal \(vector(wall.normal)) through \(vector(wall.centre)) (\(text(Double(wall.area), 2)) m²)"
        let tilt = acos(Double(min(1, max(-1, (wall.normal * wall.mirrorNormal).sum())))) * 180 / .pi
        let shift = Double(wall.mirrorOffset) - Double((wall.mirrorNormal * wall.centre).sum())
        line += " · mirror plane \(text(shift * 100, 1)) cm in front, tilted \(text(tilt, 1))°"
        line += " · behind it \(text(Double(wall.matchedArea), 2)) of \(text(Double(wall.evidenceArea), 2)) m² match their reflection (\(text(share, 0)) %)"
        if wall.isMirror { line += " · removed \(wall.removedTriangles) triangles, \(text(Double(wall.removedArea), 2)) m²" }
    }
    return line
}

func describeTexture(_ texture: QuickLidarReplayReport.Texture) -> String {
    let stats = texture.stats
    func share(_ count: Int) -> String { "\(count) (\(text(Double(count) / Double(max(1, stats.triangles)) * 100, 1)) %)" }
    var line = "texture: \(stats.usedKeyframes) keyframes used · \(stats.chosenKeyframes) chosen of \(stats.scoredKeyframes) scored"
    line += " (\(texture.captureKeyframes) in the capture, \(texture.droppedKeyframes) dropped)"
    if stats.keyframeBudgetHit { line += " · BUDGET HIT" }
    line += " · \(texture.charts) charts · atlas \(texture.atlasSize) at \(text(Double(texture.scale), 3)) texel/px"
    let bake = texture.pictures > 0 ? "bake from \(texture.pictures) pictures" : "stand-in bake"
    line += "\n  plan \(text(texture.seconds.plan, 2)) s · \(bake) \(text(texture.seconds.bake, 2)) s (no JPEG decoding)"
    line += " · colour \(text(texture.seconds.colour, 3)) s · diffusion \(text(texture.seconds.fill, 2)) s"
    line += "\n  \(stats.triangles) triangles: pictured \(share(stats.texturedTriangles)) · fallback \(share(stats.fallbackTriangles))"
    line += " · diffused \(share(stats.diffusedTriangles)) · neutral \(share(stats.neutralTriangles))"
    let areaShare = stats.area > 0 ? stats.unseenArea / stats.area * 100 : 0
    line += "\n  untextured (no picture) \(share(stats.unseenTriangles)) · \(text(stats.unseenArea, 2)) of \(text(stats.area, 2)) m² (\(text(areaShare, 1)) %)"
    line += "\n  strict pass missed: outside every frame \(stats.missOutside) · cut by the frame \(stats.missPartial) · too oblique \(stats.missOblique)"
    line += " · occluded \(stats.missOccluded) · keyframe not chosen \(stats.missBudget)"
    if let colour = texture.colour { line += "\n" + describeColour(colour) }
    return line
}

func describeColour(_ colour: TextureColourStats) -> String {
    var line = "colour: "
    if colour.identity {
        line += "gains 1 (too few overlaps: \(colour.samples) triangles seen by two or more of \(colour.keyframes) keyframes)"
    } else {
        line += "gains \(text(Double(colour.minGain), 3))…\(text(Double(colour.maxGain), 3)) for \(colour.solvedKeyframes) of \(colour.keyframes) keyframes"
        line += " (\(colour.clampedGains) clamped) from \(colour.observations) samples on \(colour.samples) triangles, \(colour.outliers) outliers"
    }
    line += "\n  overlap |Δ| \(text(colour.overlapBefore, 2)) → \(text(colour.overlapAfter, 2)) levels"
    let drop = colour.seamBefore > 0 ? (1 - colour.seamAfter / colour.seamBefore) * 100 : 0
    line += " · seams (\(colour.seamEdges) edges) |Δ| \(text(colour.seamBefore, 2)) → \(text(colour.seamGains, 2)) with gains → \(text(colour.seamCharts, 2)) with chart offsets → \(text(colour.seamAfter, 2)) levelled (−\(text(drop, 1)) %)"
    line += " · \(colour.levelledVertices) vertices levelled"
    return line
}

/// A binary PPM (P6, 8 bits) as RGBA; nil when it is not one.
@Sendable func readPPM(_ url: URL) -> RGBAImage? {
    guard let data = try? Data(contentsOf: url), data.count > 16 else { return nil }
    let bytes = [UInt8](data)
    var offset = 0
    func token() -> Int? {
        while offset < bytes.count {
            if bytes[offset] == UInt8(ascii: "#") {
                while offset < bytes.count && bytes[offset] != 0x0A { offset += 1 }
            } else if bytes[offset] == 0x20 || bytes[offset] == 0x0A || bytes[offset] == 0x0D || bytes[offset] == 0x09 {
                offset += 1
            } else {
                break
            }
        }
        var value = 0, digits = 0
        while offset < bytes.count, bytes[offset] >= 0x30, bytes[offset] <= 0x39 {
            value = value * 10 + Int(bytes[offset] - 0x30)
            offset += 1
            digits += 1
        }
        return digits > 0 ? value : nil
    }
    guard bytes[0] == UInt8(ascii: "P"), bytes[1] == UInt8(ascii: "6") else { return nil }
    offset = 2
    guard let width = token(), let height = token(), let maximum = token(), maximum == 255, width > 0, height > 0 else { return nil }
    offset += 1
    guard bytes.count - offset >= width * height * 3 else { return nil }
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for i in 0..<(width * height) {
        pixels[i * 4] = bytes[offset + i * 3]
        pixels[i * 4 + 1] = bytes[offset + i * 3 + 1]
        pixels[i * 4 + 2] = bytes[offset + i * 3 + 2]
    }
    return RGBAImage(width: width, height: height, pixels: pixels)
}

func writePPM(_ image: RGBAImage, to path: String) {
    var data = Data("P6\n\(image.width) \(image.height)\n255\n".utf8)
    var rgb = [UInt8](repeating: 0, count: image.width * image.height * 3)
    for i in 0..<(image.width * image.height) {
        rgb[i * 3] = image.pixels[i * 4]
        rgb[i * 3 + 1] = image.pixels[i * 4 + 1]
        rgb[i * 3 + 2] = image.pixels[i * 4 + 2]
    }
    data.append(contentsOf: rgb)
    do {
        try data.write(to: URL(fileURLWithPath: path))
        print("atlas ppm: \(path) (\(image.width)×\(image.height))")
    } catch {
        fail("could not write \(path): \(error)", code: 1)
    }
}

func write(_ mesh: TriangleMesh?, to path: String?, label: String) {
    guard let path, let mesh else { return }
    let data = PLYWriter.binary(mesh, comments: ["lidarka-replay \(label)", "units metres, ARKit world axes (Y up)"])
    do {
        try data.write(to: URL(fileURLWithPath: path))
        print("\(label) ply: \(path) (\(data.count) bytes)")
    } catch {
        fail("could not write \(path): \(error)", code: 1)
    }
}

guard let capture = captureFolder(folder) else {
    fail("no Quick LiDAR capture in \(folder) (expected lidar/session.json, capture/… or scan/capture/…)", code: 2)
}

let pictures: (@Sendable (URL) -> RGBAImage?)? = picturesFolder.map { folder in
    let root = URL(fileURLWithPath: folder, isDirectory: true)
    return { image in readPPM(root.appendingPathComponent(image.deletingPathExtension().lastPathComponent + ".ppm")) }
}

let result: QuickLidarReplayReport.Result
do {
    result = try QuickLidarReplayReport.run(
        capture: capture, voxelSize: voxel, mirrors: keepMirrors ? nil : QuickLidarPolicy.mirrors, holdAfterJumps: poseGate,
        everyFrame: everyFrame, pictures: pictures, harmonizesColour: colour, keepsAtlas: atlasPPM != nil || viewsPPM != nil)
} catch {
    fail("could not read the capture: \(error)", code: 1)
}

let info = result.info
let rate = result.duration > 0 ? Double(max(result.frames - 1, 0)) / result.duration : 0
var bounds = "none"
if let box = info.bounds { bounds = "\(vector(box.min)) → \(vector(box.max))" }
print("capture: \(capture.path)")
print("  \(result.frames) depth frames (\(text(rate, 1)) Hz over \(text(result.duration, 1)) s) · \(result.keyframes) keyframes · depth \(info.depthWidth)×\(info.depthHeight) · image \(info.imageWidth)×\(info.imageHeight)")
print("  detail \(info.detail.rawValue) · live voxel \(text(Double(info.voxelSize) * 1000, 1)) mm · replay voxel \(text(Double(result.parameters.voxelSize) * 1000, 1)) mm · «Обмежити» \(bounds)")
print("poses: \(result.jumps.count) jumps between recorded frames")
for (index, jump) in result.jumps.prefix(20) {
    print("  frame \(index): \(text(Double(jump.translation))) m · \(text(Double(jump.rotation) * 180 / .pi, 1))° in \(text(jump.interval)) s")
}
if result.jumps.count > 20 { print("  … \(result.jumps.count - 20) more") }
if !poseGate {
    print("  held after jumps: none left out (--no-pose-gate)")
} else {
    let source = result.heldFromMarks ? "marked by the live fusion" : "the gate over the recorded poses (format 1)"
    print("  held after jumps: \(result.heldFrames) frames left out (\(source))")
}
print("fusion: \(result.blocks) blocks (capacity \(result.parameters.blockCapacity), dropped \(result.droppedBlocks)) · \(result.nonFiniteVoxels) non-finite voxels · \(text(result.seconds.fuse, 2)) s")
let longEdge = result.parameters.voxelSize * 4
print(describe("raw mesh (marching cubes, as the live mesh)", result.raw, longEdge: longEdge) + " · \(text(result.seconds.extract, 2)) s")
print(describeMirrors(result.geometry, kept: keepMirrors))
print(describe("final mesh (cleaned, simplified)", result.final, longEdge: longEdge) + " · \(text(result.seconds.geometry, 2)) s")
let extraction = result.geometry.extraction
var extractionLine = "  extraction: stride \(extraction.stride) · \(result.geometry.extractedTriangles) triangles"
if extraction.budgetBytes > 0 {
    extractionLine += " (predicted \(extraction.predictedTriangles) from \(extraction.sampledBlocks) of \(extraction.blocks) blocks; \(extraction.predictedFullTriangles) at stride 1)"
    extractionLine += " · budget \(extraction.budgetBytes / 1_000_000) MB for \(extraction.maxTriangles) triangles"
    extractionLine += " · \(extraction.attempts) attempt\(extraction.attempts == 1 ? "" : "s")"
}
extractionLine += " · peak \(extraction.peakBytes / 1_000_000) MB\(extraction.truncated ? " · TRUNCATED" : "")"
print(extractionLine)
if let accuracy = result.accuracy {
    print("accuracy: median |model − LiDAR| \(text(Double(accuracy.median) * 1000, 1)) mm over \(accuracy.pixels) pixels of \(accuracy.frames) depth frames · \(text(result.seconds.accuracy, 2)) s")
} else {
    print("accuracy: no common pixels")
}
if let texture = result.texture {
    if everyFrame { print("texture planned with every recorded depth frame as a keyframe (--every-frame: poses only, no budget)") }
    print(describeTexture(texture))
} else {
    print("texture: no keyframes")
}
write(result.finalMesh, to: finalPLY, label: "final")
write(result.rawMesh, to: rawPLY, label: "raw")
write(result.texture?.untextured, to: untexturedPLY, label: "untextured")
if let atlasPPM, let atlas = result.texture?.atlas { writePPM(atlas, to: atlasPPM) }
if let viewsPPM, let atlas = result.texture?.atlas, let model = result.texture?.model, let uvs = model.uvs, !result.cameras.isEmpty {
    // The textured model as a renderer shows it, from recorded poses (no lighting).
    let intrinsics = CameraIntrinsics(fx: 480, fy: 480, cx: 319.5, cy: 239.5, width: 640, height: 480)
    for view in 0..<4 {
        let pose = result.cameras[(2 * view + 1) * result.cameras.count / 8]
        let raster = MeshRasterizer.render(model, cameraToWorld: pose, intrinsics: intrinsics)
        var image = RGBAImage(width: 640, height: 480, fill: SIMD3(0, 0, 0))
        for y in 0..<480 {
            for x in 0..<640 {
                let t = Int(raster.triangle[y * 640 + x])
                guard t >= 0 else { continue }
                let point = pose.apply(intrinsics.unproject(u: Float(x), v: Float(y), depth: raster.depth[y * 640 + x]))
                let (a, b, c) = model.triangle(t)
                let n = cross(b - a, c - a), area = (n * n).sum()
                guard area > 0 else { continue }
                let wa = (cross(b - point, c - point) * n).sum() / area, wb = (cross(c - point, a - point) * n).sum() / area
                let uv = uvs[Int(model.indices[t * 3])] * wa + uvs[Int(model.indices[t * 3 + 1])] * wb
                    + uvs[Int(model.indices[t * 3 + 2])] * (1 - wa - wb)
                image.setTexel(x, y, atlas.color(atUV: uv))
            }
        }
        writePPM(image, to: "\(viewsPPM)-\(view + 1).ppm")
    }
}

func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
if mirrorsPLY != nil, !keepMirrors, let raw = result.rawMesh {
    // The cleaned surface minus what the filter kept: the reflections it took out, before simplification.
    let cleaned = MeshCleanup.clean(raw).mesh
    let kept = MirrorFilter.filter(cleaned, cameras: result.cameras, voxelSize: result.parameters.voxelSize, policy: QuickLidarPolicy.mirrors).mesh
    write(MirrorFilter.difference(cleaned, kept), to: mirrorsPLY, label: "mirrors")
}
exit(result.final.triangles > 0 ? 0 : 1)
