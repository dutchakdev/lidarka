// lidarka-replay: fuses a Quick LiDAR capture from a developer report with the CPU reference and
// prints what the mesh looks like (docs/dev/diagnostics.md, «Відтворити скан на Linux»).
//
//   scripts/diag/replay.sh reports/<name>                       # through Docker, as the tests run
//   lidarka-replay <capture | report folder> [--voxel <m>] [--keep-mirrors] [--no-pose-gate] [--every-frame]
//                  [--ply <final.ply>] [--raw-ply <raw.ply>] [--mirrors-ply <removed.ply>] [--untextured-ply <untextured.ply>]
//
// <capture> is a scan's `capture/` folder (with `lidar/session.json`); a report folder or a scan
// bundle works too (`scan/capture`, `capture`). Exit 0 with a mesh, 1 without one, 2 on bad usage.
import Foundation
import FusionCore
import MeshCore

let usage = "usage: lidarka-replay <capture-folder> [--voxel <metres>] [--keep-mirrors] [--no-pose-gate] [--every-frame] [--ply <final.ply>] [--raw-ply <raw.ply>] [--mirrors-ply <removed.ply>] [--untextured-ply <untextured.ply>]"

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
    line += "\n  plan \(text(texture.seconds.plan, 2)) s · stand-in bake \(text(texture.seconds.bake, 2)) s (no JPEG decoding) · diffusion \(text(texture.seconds.fill, 2)) s"
    line += "\n  \(stats.triangles) triangles: pictured \(share(stats.texturedTriangles)) · fallback \(share(stats.fallbackTriangles))"
    line += " · diffused \(share(stats.diffusedTriangles)) · neutral \(share(stats.neutralTriangles))"
    let areaShare = stats.area > 0 ? stats.unseenArea / stats.area * 100 : 0
    line += "\n  untextured (no picture) \(share(stats.unseenTriangles)) · \(text(stats.unseenArea, 2)) of \(text(stats.area, 2)) m² (\(text(areaShare, 1)) %)"
    line += "\n  strict pass missed: outside every frame \(stats.missOutside) · cut by the frame \(stats.missPartial) · too oblique \(stats.missOblique)"
    line += " · occluded \(stats.missOccluded) · keyframe not chosen \(stats.missBudget)"
    return line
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

let result: QuickLidarReplayReport.Result
do {
    result = try QuickLidarReplayReport.run(
        capture: capture, voxelSize: voxel, mirrors: keepMirrors ? nil : QuickLidarPolicy.mirrors, holdAfterJumps: poseGate,
        everyFrame: everyFrame)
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
if mirrorsPLY != nil, !keepMirrors, let raw = result.rawMesh {
    // The cleaned surface minus what the filter kept: the reflections it took out, before simplification.
    let cleaned = MeshCleanup.clean(raw).mesh
    let kept = MirrorFilter.filter(cleaned, cameras: result.cameras, voxelSize: result.parameters.voxelSize, policy: QuickLidarPolicy.mirrors).mesh
    write(MirrorFilter.difference(cleaned, kept), to: mirrorsPLY, label: "mirrors")
}
exit(result.final.triangles > 0 ? 0 : 1)
