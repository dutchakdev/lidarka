// lidarka-cleanup: spike S-AI-2's «Лише об'єкт» (`ObjectCleanup`) on the CPU, timed
// (docs/spikes/s-ai-2-object-cleanup.md, docs/dev/diagnostics.md). Three modes:
//
//   lidarka-cleanup --lab-run <capture>/ai-lab/<run> [<capture-folder>] [--out-dir <dir>] [overrides]
//   lidarka-cleanup <capture-folder> --mesh <in.ply> [--out <out.ply>] [--masks <folder>]
//       [--mask-size 256x192] [--no-depth] [--tap x,y,z] [--focus axes|centre]
//   lidarka-cleanup --synthetic [--room] [--keyframes 78] [--triangles 150000] [--voxel 0.008]
//       [--mask-size 256x192] [--lab-run-out <folder>]
//
// A lab run: what the AI cleanup lab saved on the phone (`ObjectCleanupLabRun`: run.json, masks.bin,
// mesh.ply). The cleanup runs again with the saved masks, mesh, options and target on the capture's
// keyframes (poses, intrinsics, LiDAR; the capture is the run's grandparent unless given), prints the
// device's text, the replay's report with the skip reasons and a line per keyframe, and writes
// kept.ply, dropped.ply and masks.png (the masks' contact sheet with the focus marked) into
// `--out-dir` (default `<run>/replay`). Overrides: --tap, --no-depth, --keep-people,
// --min-subject-share, --seed-share, --focus-search-radius.
//
// A capture: its keyframes (poses, intrinsics, LiDAR) and a mesh in its world axes (PLY, e.g.
// lidarka-replay's). Masks: `<folder>/kf-000001.pgm` … (binary PGM, 8 bit, keyframe orientation, any
// size of the keyframe's aspect): 0 background, 1… instances; `kf-000001.people.pgm` optionally
// (0…255). Without `--masks` every keyframe gets a stand-in, one instance over the whole picture:
// the time only, the result means nothing. The target is the «Обмежити» box's centre if the capture
// has one, else where the keyframes' axes meet (`axes`, the app's choice) or the median surface under
// the pictures' centres (`centre`).
//
// Synthetic: `SyntheticTabletop` scanned like a phone would (LiDAR fused at `--voxel`, the finalize's
// cleanup and simplification to `--triangles`), `--keyframes` keyframes on three rings (or, with
// `--room`, one turn in the middle of the room), perfect masks; prints the time and the kept /
// removed area against the ground truth. `--lab-run-out <folder>` also writes that scan as a capture
// with a lab run (`<folder>/capture/ai-lab/<time>`), to try `--lab-run` without a phone.
//
// Exit 0 / 1 (failed) / 2 (usage).
import Foundation
import FusionCore
import MeshCore

// Spike S-AI-3's space modes (`--space`, `--lab-run` of a space run): Space.swift.
if SpaceCommand.handles(Array(CommandLine.arguments.dropFirst())) { SpaceCommand.run(Array(CommandLine.arguments.dropFirst())) }

let usage = """
usage: lidarka-cleanup --lab-run <run-folder> [<capture-folder>] [--out-dir <dir>] [--tap <x>,<y>,<z>] [--no-depth]
         [--keep-people] [--min-subject-share <0…1>] [--seed-share <0…1>] [--focus-search-radius <0…1>]
       lidarka-cleanup <capture-folder> --mesh <in.ply> [--out <out.ply>] [--masks <folder>]
         [--mask-size <W>x<H>] [--no-depth] [--tap <x>,<y>,<z>] [--focus axes|centre]
       lidarka-cleanup --synthetic [--room] [--keyframes <n>] [--triangles <n>] [--voxel <m>] [--mask-size <W>x<H>]
         [--lab-run-out <folder>]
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
var room = false
var keyframeCount = 78
var triangleBudget = 150_000
var voxel: Float = 0.008
var labRun: String?
var labRunOut: String?
var outDirectory: String?
var keepPeople = false
var minSubjectShare: Float?
var seedShare: Float?
var focusSearchRadius: Float?
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    func value() -> String {
        guard let next = arguments.first else { fail(usage, code: 2) }
        arguments.removeFirst()
        return next
    }
    func share() -> Float {
        guard let parsed = Float(value()), (0...1).contains(parsed) else { fail(usage, code: 2) }
        return parsed
    }
    switch argument {
    case "--mesh": meshPath = value()
    case "--out": outPath = value()
    case "--masks": masksFolder = value()
    case "--no-depth": useDepth = false
    case "--synthetic": synthetic = true
    case "--room": room = true
    case "--lab-run": labRun = value()
    case "--lab-run-out": labRunOut = value()
    case "--out-dir": outDirectory = value()
    case "--keep-people": keepPeople = true
    case "--min-subject-share": minSubjectShare = share()
    case "--seed-share": seedShare = share()
    case "--focus-search-radius": focusSearchRadius = share()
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
    let timing = "  votes \(seconds(report.votingSeconds)), total \(seconds(report.totalSeconds)) (\(ProcessInfo.processInfo.activeProcessorCount) threads); seen \(report.seenTriangles), kept by votes \(report.keptByVotes), by neighbours \(report.decidedByNeighbours)"
    return ([timing] + report.summaryLines.map { "  " + $0 }).joined(separator: "\n")
}

func write(_ mesh: TriangleMesh, to outPath: String?, what: String = "") {
    guard let outPath else { return }
    let ply = PLYWriter.binary(mesh, comments: ["lidarka-cleanup" + what, "units metres, ARKit world axes (Y up)"])
    do {
        try ply.write(to: URL(fileURLWithPath: outPath))
        print("wrote \(outPath) (\(mesh.triangleCount) triangles)")
    } catch {
        fail("lidarka-cleanup: cannot write \(outPath): \(error)", code: 1)
    }
}

/// The triangles not kept.
func dropped(_ mesh: TriangleMesh, keep: [Bool]) -> TriangleMesh {
    var indices: [UInt32] = []
    for t in 0..<mesh.triangleCount where !keep[t] { indices.append(contentsOf: mesh.indices[(t * 3)..<(t * 3 + 3)]) }
    return ((try? TriangleMesh(positions: mesh.positions, indices: indices, normals: mesh.normals)) ?? mesh).compacted()
}

// MARK: - A lab run

if let labRun {
    let runURL = URL(fileURLWithPath: labRun).standardizedFileURL
    let captureURL = folder.map { URL(fileURLWithPath: $0) } ?? runURL.deletingLastPathComponent().deletingLastPathComponent()
    let loaded: ObjectCleanupLabRun.Loaded
    let reader: LidarCaptureReader
    let views: [ObjectCleanupView]
    do {
        loaded = try ObjectCleanupLabRun.read(runURL)
        reader = try LidarCaptureReader(captureDirectory: captureURL)
        views = try ObjectCleanupLabRun.views(of: loaded, capture: reader, depth: useDepth)
    } catch {
        fail("lidarka-cleanup: cannot read the lab run \(runURL.path) with the capture \(captureURL.path): \(error)", code: 1)
    }
    let run = loaded.run
    var options = run.cleanup
    if keepPeople { options.removePeople = false }
    if let minSubjectShare { options.minSubjectShare = minSubjectShare }
    if let seedShare { options.seedShare = seedShare }
    if let focusSearchRadius { options.focusSearchRadius = focusSearchRadius }
    guard let savedTarget = run.target.target else { fail("lidarka-cleanup: unknown target \(run.target.kind)", code: 1) }
    let target = tap.map { ObjectCleanup.Target.point($0) } ?? savedTarget
    let result = ObjectCleanup.clean(loaded.mesh, views: views, target: target, options: options)

    print("""
    lidarka-cleanup: AI cleanup lab run \(runURL.lastPathComponent) (format \(run.format)), made \(run.created)
      device \(run.build.device), iOS \(run.build.system), app \(run.build.version) (\(run.build.build)), commit \(run.build.commit)
      model \(run.model.path) (\(run.model.pipeline)): \(run.model.triangles) triangles; \(views.count) of \(run.keyframes) keyframes, masks \(run.masks.width)×\(run.masks.height), people \(run.masks.people ? "on" : "off"), target \(run.target.kind)
    on the device:
    \(run.lines.map { "  " + $0 }.joined(separator: "\n"))
    replay (LiDAR \(useDepth ? "on" : "off")\(target != savedTarget ? ", tap" : ""); min subject share \(options.minSubjectShare), seed share \(options.seedShare), focus search radius \(options.focusSearchRadius)\(options.removePeople ? "" : ", people kept")):
    \(summary(result.report))
    """)
    if let device = run.report.value {
        let same = device.keptTriangles == result.report.keptTriangles && device.viewsUsed == result.report.viewsUsed
            && device.outcome == result.report.outcome && device.targetSource == result.report.targetSource
        print("  the device had: kept \(device.keptTriangles), views used \(device.viewsUsed), target \(device.targetSource.rawValue), outcome \(device.outcome.rawValue): \(same ? "the same" : "DIFFERENT")")
    }
    print("per keyframe (index keyframe: instances · focus pixel → label or skip reason · final label or skip reason):")
    for (view, diagnosis) in zip(run.views, result.views) {
        let pixel = diagnosis.focusPixel.map { String(format: "(%.0f, %.0f)", $0.x, $0.y) } ?? "—"
        let focus = diagnosis.focusSkip?.rawValue ?? "label \(diagnosis.focusLabel)"
        let final = diagnosis.skip?.rawValue ?? "label \(diagnosis.label)"
        print("  \(view.index) \(view.keyframe): \(diagnosis.instances) inst (Vision \(view.visionInstances)) · focus \(pixel) → \(focus) · \(final)")
    }

    let out = URL(fileURLWithPath: outDirectory ?? runURL.appendingPathComponent("replay").path)
    do {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    } catch {
        fail("lidarka-cleanup: cannot create \(out.path): \(error)", code: 1)
    }
    write(result.mesh, to: out.appendingPathComponent("kept.ply").path, what: " kept")
    write(dropped(loaded.mesh, keep: result.keep), to: out.appendingPathComponent("dropped.ply").path, what: " dropped")
    let sheet = ObjectCleanupContactSheet.render(views: views, diagnoses: result.views, mesh: loaded.mesh, options: options)
    let sheetURL = out.appendingPathComponent("masks.png")
    do {
        try PNGEncoder.encode(sheet).write(to: sheetURL)
    } catch {
        fail("lidarka-cleanup: cannot write \(sheetURL.path): \(error)", code: 1)
    }
    print("""
    wrote \(sheetURL.path) (\(sheet.width)×\(sheet.height)): grey the mesh's depth, colours the instances (the one voted with \
    brighter), red people, yellow cross the focus with its search radius dotted (a square on the edge: outside the \
    picture), cyan cross the target; border green voted, red skipped, grey no instance; corner: index and skip letter \
    (\(ObjectCleanup.SkipReason.allCases.map { "\($0.code) \($0.title)" }.joined(separator: ", ")))
    """)
    exit(0)
}

// MARK: - Synthetic

if synthetic {
    let scene = SyntheticTabletop()
    let perRing = max(1, keyframeCount / 3)
    let poses = room
        ? SyntheticTabletop.roomSweep(eye: SIMD3(0.9, 1.45, 1.1), count: keyframeCount)
        : SyntheticTabletop.orbit(around: scene.objectCenter, radius: 0.55, heights: [0.12, 0.3, 0.5], perRing: perRing)
    var started = Date()
    let volume = TSDFVolume(parameters: FusionParameters(voxelSize: voxel))
    for pose in poses {
        volume.integrate(scene.depthFrame(cameraToWorld: pose))
    }
    let mesh = QuickLidarReconstruction.geometry(from: volume.field, options: .init(targetTriangles: triangleBudget)).mesh
    print("synthetic tabletop\(room ? " (a turn in the room)" : ""): \(poses.count) keyframes, fused at \(voxel) m → \(mesh.triangleCount) triangles (\(seconds(Date().timeIntervalSince(started))))")
    started = Date()
    let maskCamera = CameraIntrinsics.wideColor.scaled(toWidth: maskSize.width, height: maskSize.height)
    let labels: [SyntheticTabletop.Part: UInt8] = room ? [.object: 1, .book: 2, .table: 3] : [.object: 1, .book: 2, .bottle: 3, .hand: 1, .sheet: 4]
    let views = poses.map {
        ObjectCleanupView(cameraToWorld: $0, intrinsics: .wideColor, mask: scene.mask(intrinsics: maskCamera, cameraToWorld: $0, labels: labels))
    }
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
        print("  \(part): \(String(format: "%.4f", value.total)) m², kept \(String(format: "%.1f", value.kept / value.total * 100)) %")
    }
    print(summary(result.report))
    write(result.mesh, to: outPath)

    if let labRunOut {
        // The scan as the phone would have stored it, and the lab's run of it.
        let capture = URL(fileURLWithPath: labRunOut).appendingPathComponent("capture", isDirectory: true)
        do {
            try scene.writeCapture(poses: poses, to: capture)
            let reader = try LidarCaptureReader(captureDirectory: capture)
            let keyframes = try reader.textureKeyframes()
            let stored = zip(keyframes, views).map { entry, view in
                ObjectCleanupView(cameraToWorld: entry.keyframe.cameraToWorld, intrinsics: entry.keyframe.intrinsics, mask: view.mask, depth: entry.keyframe.depth)
            }
            let options = ObjectCleanup.Options()
            let labResult = ObjectCleanup.clean(mesh, views: stored, target: .automatic(focus: nil), options: options)
            let runViews = zip(keyframes, labResult.views).enumerated().map { index, pair in
                ObjectCleanupLabRun.View(
                    index: index, keyframe: "images/" + pair.0.image.lastPathComponent,
                    orientation: KeyframeOrientation.thumbnail(poses: poses, index: index).rawValue,
                    visionInstances: stored[index].mask.instanceCount, people: stored[index].mask.people != nil, diagnosis: pair.1)
            }
            let now = Date()
            let run = ObjectCleanupLabRun(
                created: now, build: .init(version: "synthetic", build: "0", commit: "unknown", device: "linux", system: "—"),
                model: .init(path: "synthetic", pipeline: "lidar-tsdf-1", triangles: mesh.triangleCount, vertices: mesh.vertexCount, readSeconds: 0),
                target: .automatic(focus: nil), cleanup: options,
                segmenter: .init(rotation: "perfect masks", people: true, maxSide: 0), maskWidth: maskSize.width, maskHeight: maskSize.height,
                maxDisagreement: 0.03, keyframes: keyframes.count,
                vision: .init(width: 0, height: 0, emptyKeyframes: stored.filter { $0.mask.instanceCount == 0 }.count, decodeSeconds: 0, turnSeconds: 0, foregroundSeconds: 0, peopleSeconds: 0),
                depthAgreement: ObjectCleanup.depthAgreement(mesh, views: stored), cleanupSeconds: labResult.report.totalSeconds,
                totalSeconds: labResult.report.totalSeconds, report: labResult.report, views: runViews,
                lines: labResult.report.summaryLines, saved: nil)
            let written = try ObjectCleanupLabRun.write(run, masks: stored.map(\.mask), mesh: mesh, captureDirectory: capture, date: now)
            print("wrote a synthetic capture and its lab run: \(written.path)")
        } catch {
            fail("lidarka-cleanup: cannot write the synthetic lab run: \(error)", code: 1)
        }
    }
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

let target: ObjectCleanup.Target
if let tap {
    target = .point(tap)
} else if let bounds = reader.info.bounds {
    target = .limitBox(center: (bounds.min + bounds.max) / 2)
} else {
    target = .automatic(focus: centreFocus ? ObjectCleanup.centreHit(of: views, mesh: mesh) : nil)
}
let result = ObjectCleanup.clean(mesh, views: views, target: target)
print("""
lidarka-cleanup: \(mesh.triangleCount) triangles, \(views.count) keyframes (\(missing) without a mask), masks \(views[0].mask.width)×\(views[0].mask.height)\(masksFolder == nil ? " (stand-in)" : ""), LiDAR \(useDepth ? "on" : "off")
  read keyframes + LiDAR \(seconds(loadSeconds))
\(summary(result.report))
""")
write(result.mesh, to: outPath)
