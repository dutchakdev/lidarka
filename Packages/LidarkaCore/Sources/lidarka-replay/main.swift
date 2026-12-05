// lidarka-replay: fuses a Quick LiDAR capture from a developer report with the CPU reference and
// prints what the mesh looks like (docs/dev/diagnostics.md, «Відтворити скан на Linux»).
//
//   scripts/diag/replay.sh reports/<name>                       # through Docker, as the tests run
//   lidarka-replay <capture | report folder> [--voxel <m>] [--ply <final.ply>] [--raw-ply <raw.ply>]
//
// <capture> is a scan's `capture/` folder (with `lidar/session.json`); a report folder or a scan
// bundle works too (`scan/capture`, `capture`). Exit 0 with a mesh, 1 without one, 2 on bad usage.
import Foundation
import FusionCore
import MeshCore

let usage = "usage: lidarka-replay <capture-folder> [--voxel <metres>] [--ply <final.ply>] [--raw-ply <raw.ply>]"

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var folder: String?
var voxel: Float?
var finalPLY: String?
var rawPLY: String?
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--voxel":
        guard let value = arguments.first.flatMap(Float.init), value > 0 else { fail(usage, code: 2) }
        voxel = value
        arguments.removeFirst()
    case "--ply":
        guard let value = arguments.first else { fail(usage, code: 2) }
        finalPLY = value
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
    result = try QuickLidarReplayReport.run(capture: capture, voxelSize: voxel)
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
print("fusion: \(result.blocks) blocks (capacity \(result.parameters.blockCapacity), dropped \(result.droppedBlocks)) · \(result.nonFiniteVoxels) non-finite voxels · \(text(result.seconds.fuse, 2)) s")
let longEdge = result.parameters.voxelSize * 4
print(describe("raw mesh (marching cubes, as the live mesh)", result.raw, longEdge: longEdge) + " · \(text(result.seconds.extract, 2)) s")
print(describe("final mesh (cleaned, simplified)", result.final, longEdge: longEdge) + " · \(text(result.seconds.geometry, 2)) s")
write(result.finalMesh, to: finalPLY, label: "final")
write(result.rawMesh, to: rawPLY, label: "raw")
exit(result.final.triangles > 0 ? 0 : 1)
