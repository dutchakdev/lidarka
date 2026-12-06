// lidarka-cleanup: spike S-AI-2's «Лише об'єкт» (`ObjectCleanup`) on the CPU, timed
// (docs/spikes/s-ai-2-object-cleanup.md). Two modes:
//
//   lidarka-cleanup <capture-folder> --mesh <in.ply> [--out <out.ply>] [--masks <folder>]
//       [--mask-size 256x192] [--no-depth] [--tap x,y,z] [--focus axes|centre]
//   lidarka-cleanup --synthetic [--keyframes 78] [--triangles 150000] [--voxel 0.008] [--mask-size 256x192]
//
// A capture: its keyframes (poses, intrinsics, LiDAR) and a mesh in its world axes (PLY, e.g.
// lidarka-replay's). Masks: `<folder>/kf-000001.pgm` … (binary PGM, 8 bit, keyframe orientation, any
// size of the keyframe's aspect): 0 background, 1… instances; `kf-000001.people.pgm` optionally
// (0…255). Without `--masks` every keyframe gets a stand-in, one instance over the whole picture:
// the time only, the result means nothing. The target is the «Обмежити» box's centre if the capture
// has one, else where the keyframes' axes meet (`axes`, the app's choice) or the median surface under
// the pictures' centres (`centre`, for a room scan whose axes meet nowhere).
//
// Synthetic: `SyntheticTabletop` scanned like a phone would (LiDAR fused at `--voxel`, the finalize's
// cleanup and simplification to `--triangles`), `--keyframes` keyframes on three rings, perfect masks;
// prints the time and the kept / removed area against the ground truth.
//
// Exit 0 / 1 (failed) / 2 (usage).
import Foundation
import FusionCore
import MeshCore

let usage = """
usage: lidarka-cleanup <capture-folder> --mesh <in.ply> [--out <out.ply>] [--masks <folder>]
         [--mask-size <W>x<H>] [--no-depth] [--tap <x>,<y>,<z>] [--focus axes|centre]
       lidarka-cleanup --synthetic [--keyframes <n>] [--triangles <n>] [--voxel <m>] [--mask-size <W>x<H>]
"""

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var folder: String?
var meshPath: String?
var outPath: String?
var masksFolder: String?
var maskSize = (width: 256, height: 192)
var useDepth = true
var tap: SIMD3<Float>?
var centreFocus = false
var synthetic = false
var keyframeCount = 78
var triangleBudget = 150_000
var voxel: Float = 0.008
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    func value() -> String {
        guard let next = arguments.first else { fail(usage, code: 2) }
        arguments.removeFirst()
        return next
    }
    switch argument {
    case "--mesh": meshPath = value()
    case "--out": outPath = value()
    case "--masks": masksFolder = value()
    case "--no-depth": useDepth = false
    case "--synthetic": synthetic = true
    case "--mask-size":
        let sides = value().lowercased().split(separator: "x").compactMap { Int($0) }
        guard sides.count == 2, sides.allSatisfy({ (16...4096).contains($0) }) else { fail(usage, code: 2) }
        maskSize = (sides[0], sides[1])
    case "--tap":
        let values = value().split(separator: ",").compactMap { Float($0) }
        guard values.count == 3 else { fail(usage, code: 2) }
        tap = SIMD3(values[0], values[1], values[2])
    case "--focus":
        switch value() {
        case "axes": centreFocus = false
        case "centre": centreFocus = true
        default: fail(usage, code: 2)
        }
    case "--keyframes":
        guard let parsed = Int(value()), (3...600).contains(parsed) else { fail(usage, code: 2) }
        keyframeCount = parsed
    case "--triangles":
        guard let parsed = Int(value()), parsed >= 1000 else { fail(usage, code: 2) }
        triangleBudget = parsed
    case "--voxel":
        guard let parsed = Float(value()), parsed >= 0.004, parsed <= 0.05 else { fail(usage, code: 2) }
        voxel = parsed
    case "-h", "--help":
        print(usage)
        exit(0)
    default:
        guard folder == nil, !argument.hasPrefix("-") else { fail(usage, code: 2) }
        folder = argument
    }
}

func seconds(_ value: Double) -> String { String(format: "%.2f s", value) }

func summary(_ report: ObjectCleanup.Report) -> String {
    """
      votes \(seconds(report.votingSeconds)), total \(seconds(report.totalSeconds)) (\(ProcessInfo.processInfo.activeProcessorCount) threads)
      views used \(report.viewsUsed), skipped \(report.viewsSkipped); seen \(report.seenTriangles), kept by votes \(report.keptByVotes), by neighbours \(report.decidedByNeighbours)
      support plane \(report.supportHeight.map { String(format: "%.3f m", $0) } ?? "none") (\(report.supportRemoved) triangles), pieces removed \(report.piecesRemoved), holes filled \(report.holesFilled)
      kept \(report.keptTriangles) triangles, \(String(format: "%.3f", report.keptArea)) m²; removed \(String(format: "%.3f", report.removedArea)) m²
    """
}

func write(_ mesh: TriangleMesh, to outPath: String?) {
    guard let outPath else { return }
    let ply = PLYWriter.binary(mesh, comments: ["lidarka-cleanup", "units metres, ARKit world axes (Y up)"])
    do {
        try ply.write(to: URL(fileURLWithPath: outPath))
        print("wrote \(outPath)")
    } catch {
        fail("lidarka-cleanup: cannot write \(outPath): \(error)", code: 1)
    }
}

// MARK: - Synthetic

if synthetic {
    let scene = SyntheticTabletop()
    let perRing = max(1, keyframeCount / 3)
    let poses = SyntheticTabletop.orbit(around: scene.objectCenter, radius: 0.55, heights: [0.12, 0.3, 0.5], perRing: perRing)
    var started = Date()
    let volume = TSDFVolume(parameters: FusionParameters(voxelSize: voxel))
    for pose in poses {
        volume.integrate(scene.depthFrame(cameraToWorld: pose))
    }
    let mesh = QuickLidarReconstruction.geometry(from: volume.field, options: .init(targetTriangles: triangleBudget)).mesh
    print("synthetic tabletop: \(poses.count) keyframes, fused at \(voxel) m → \(mesh.triangleCount) triangles (\(seconds(Date().timeIntervalSince(started))))")
    started = Date()
    let mask = CameraIntrinsics.wideColor.scaled(toWidth: maskSize.width, height: maskSize.height)
    let views = poses.map { ObjectCleanupView(cameraToWorld: $0, intrinsics: .wideColor, mask: scene.mask(intrinsics: mask, cameraToWorld: $0)) }
    print("  perfect masks \(maskSize.width)×\(maskSize.height) (\(seconds(Date().timeIntervalSince(started))))")
    let result = ObjectCleanup.clean(mesh, views: views)
    let truth = scene.nearestParts(to: (0..<mesh.triangleCount).map { t in
        let (a, b, c) = mesh.triangle(t)
        return (a + b + c) / 3
    })
    var area: [SyntheticTabletop.Part: (total: Float, kept: Float)] = [:]
    for t in 0..<mesh.triangleCount {
        let (a, b, c) = mesh.triangle(t)
        let u = b - a, v = c - a
        let crossed = SIMD3(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
        let size = (crossed * crossed).sum().squareRoot() / 2
        area[truth[t], default: (0, 0)].total += size
        if result.keep[t] { area[truth[t], default: (0, 0)].kept += size }
    }
    for part in SyntheticTabletop.Part.allCases {
        guard let value = area[part], value.total > 0 else { continue }
        print(String(format: "  %@: %.4f m², kept %.1f %%", "\(part)", value.total, value.kept / value.total * 100))
    }
    print(summary(result.report))
    write(result.mesh, to: outPath)
    exit(0)
}

// MARK: - A capture

guard let folder, let meshPath else { fail(usage, code: 2) }

/// A binary PGM (P5, maxval ≤ 255).
func readPGM(_ url: URL) -> (width: Int, height: Int, values: [UInt8])? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    var fields: [String] = []
    var index = data.startIndex
    let blanks: Set<UInt8> = [0x20, 0x0A, 0x0D, 0x09]
    while fields.count < 4, index < data.endIndex {
        while index < data.endIndex, blanks.contains(data[index]) { index += 1 }
        if index < data.endIndex, data[index] == 0x23 {  // a comment
            while index < data.endIndex, data[index] != 0x0A { index += 1 }
            continue
        }
        let start = index
        while index < data.endIndex, !blanks.contains(data[index]) { index += 1 }
        fields.append(String(decoding: data[start..<index], as: UTF8.self))
    }
    guard fields.count == 4, fields[0] == "P5", let width = Int(fields[1]), let height = Int(fields[2]),
          let maxval = Int(fields[3]), maxval <= 255, width > 0, height > 0, index < data.endIndex else { return nil }
    let pixels = data[(index + 1)...]
    guard pixels.count >= width * height else { return nil }
    return (width, height, Array(pixels.prefix(width * height)))
}

let capture = URL(fileURLWithPath: folder)
let reader: LidarCaptureReader
do {
    reader = try LidarCaptureReader(captureDirectory: capture)
} catch {
    fail("lidarka-cleanup: cannot read the capture: \(error)", code: 1)
}
guard let meshData = try? Data(contentsOf: URL(fileURLWithPath: meshPath)),
      case .mesh(let mesh) = try? PLYReader.read(meshData) else {
    fail("lidarka-cleanup: cannot read the mesh \(meshPath)", code: 1)
}

let loading = Date()
let keyframes = (try? reader.textureKeyframes()) ?? []
let standIn = ObjectMask(width: maskSize.width, height: maskSize.height, instances: [UInt8](repeating: 1, count: maskSize.width * maskSize.height))!
var views: [ObjectCleanupView] = []
var missing = 0
for (keyframe, image) in keyframes {
    let name = image.deletingPathExtension().lastPathComponent
    var mask = standIn
    if let masksFolder {
        let base = URL(fileURLWithPath: masksFolder)
        let people = readPGM(base.appendingPathComponent("\(name).people.pgm"))
        guard let labels = readPGM(base.appendingPathComponent("\(name).pgm")),
              let read = ObjectMask(
                width: labels.width, height: labels.height, instances: labels.values,
                people: people.flatMap { $0.width == labels.width && $0.height == labels.height ? $0.values : nil })
        else {
            missing += 1
            continue
        }
        mask = read
    }
    views.append(ObjectCleanupView(
        cameraToWorld: keyframe.cameraToWorld, intrinsics: keyframe.intrinsics, mask: mask,
        depth: useDepth ? keyframe.depth : nil))
}
let loadSeconds = Date().timeIntervalSince(loading)
guard !views.isEmpty else { fail("lidarka-cleanup: no keyframes with masks", code: 1) }

let focus = reader.info.bounds.map { ($0.min + $0.max) / 2 } ?? (centreFocus ? ObjectCleanup.centreHit(of: views, mesh: mesh) : nil)
let target: ObjectCleanup.Target = tap.map { .point($0) } ?? .automatic(focus: focus)
let result = ObjectCleanup.clean(mesh, views: views, target: target)
print("""
lidarka-cleanup: \(mesh.triangleCount) triangles, \(views.count) keyframes (\(missing) without a mask), masks \(views[0].mask.width)×\(views[0].mask.height)\(masksFolder == nil ? " (stand-in)" : ""), LiDAR \(useDepth ? "on" : "off")
  read keyframes + LiDAR \(seconds(loadSeconds))
\(summary(result.report))
""")
write(result.mesh, to: outPath)
