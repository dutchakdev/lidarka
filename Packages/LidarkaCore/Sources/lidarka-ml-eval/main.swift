// lidarka-ml-eval: spike S-AI-1's fusion A/B (docs/spikes/s-ai-1-depth-refinement.md). Fuses a Quick
// LiDAR capture from raw LiDAR frames, from refined keyframes (tools/ml/refine.py) or both, at one or
// more voxel sizes, and prints what differs: triangles, plane noise, holes, agreement with the LiDAR,
// time. Writes each run's cleaned mesh (PLY), shaded views from chosen keyframes (PGM) and metrics.json.
//
//   lidarka-ml-eval <capture> --refined <refined folder> --out <folder>
//       [--modes raw,refined,both,fill] [--align none,offset] [--voxels 0.015,0.008] [--weight 1]
//       [--views kf-000007,kf-000062] [--picture 640x480] [--keep-small]
//
// The first raw run (or the first run) is the reference: its planes are the ones every run's noise is
// measured on, and its views check the refined depth where the LiDAR was weak. Exit 0 / 1 (failed) / 2 (usage).
import Foundation
import FusionCore
import LidarkaMLEval
import MeshCore

let usage = """
usage: lidarka-ml-eval <capture-folder> --out <folder> [--refined <refined-folder>]
         [--modes raw,refined,both,fill] [--align none,offset] [--voxels <m>,<m>] [--weight <w>]
         [--views kf-000001,…] [--picture <W>x<H>] [--keep-small]
"""

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func list(_ text: String) -> [String] { text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

var arguments = Array(CommandLine.arguments.dropFirst())
var folder: String?
var refinedFolder: String?
var outFolder: String?
var modes: [FusionMode] = FusionMode.allCases
var alignments: [RefinedAlignment] = [.none]
var voxels: [Float]?
var weight: Float = 1
var viewNames: [String] = []
var picture = (width: 640, height: 480)
var keepSmall = false
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    func value() -> String {
        guard let next = arguments.first else { fail(usage, code: 2) }
        arguments.removeFirst()
        return next
    }
    switch argument {
    case "--refined": refinedFolder = value()
    case "--out": outFolder = value()
    case "--modes":
        let parsed = list(value()).map { FusionMode(rawValue: $0) }
        guard !parsed.isEmpty, parsed.allSatisfy({ $0 != nil }) else { fail(usage, code: 2) }
        modes = parsed.compactMap { $0 }
    case "--align":
        let parsed = list(value()).map { RefinedAlignment(rawValue: $0) }
        guard !parsed.isEmpty, parsed.allSatisfy({ $0 != nil }) else { fail(usage, code: 2) }
        alignments = parsed.compactMap { $0 }
    case "--voxels":
        let parsed = list(value()).map { Float($0) }
        guard !parsed.isEmpty, parsed.allSatisfy({ ($0 ?? 0) >= 0.002 && ($0 ?? 1) <= 0.1 }) else { fail(usage, code: 2) }
        voxels = parsed.compactMap { $0 }
    case "--weight":
        guard let parsed = Float(value()), parsed > 0 else { fail(usage, code: 2) }
        weight = parsed
    case "--views": viewNames = list(value())
    case "--keep-small": keepSmall = true
    case "--picture":
        let sides = value().lowercased().split(separator: "x").compactMap { Int($0) }
        guard sides.count == 2, sides.allSatisfy({ (16...4096).contains($0) }) else { fail(usage, code: 2) }
        picture = (sides[0], sides[1])
    case "-h", "--help":
        print(usage)
        exit(0)
    default:
        guard folder == nil, !argument.hasPrefix("-") else { fail(usage, code: 2) }
        folder = argument
    }
}
guard let folder, let outFolder else { fail(usage, code: 2) }
if refinedFolder == nil && modes.contains(where: { $0 != .raw }) { fail("--refined is needed for modes refined and both", code: 2) }

func captureFolder(_ path: String) -> URL? {
    let root = URL(fileURLWithPath: path, isDirectory: true)
    for candidate in [root, root.appendingPathComponent("capture"), root.appendingPathComponent("scan/capture")] {
        let session = candidate.appendingPathComponent(LidarCaptureFormat.folder).appendingPathComponent(LidarCaptureFormat.sessionFile)
        if FileManager.default.fileExists(atPath: session.path) { return candidate }
    }
    return nil
}

func f(_ value: Double, _ digits: Int = 1) -> String {
    value.isFinite ? String(format: "%.\(digits)f", value) : "–"
}

func percent(_ part: Int, _ whole: Int) -> Double { whole > 0 ? Double(part) / Double(whole) * 100 : .nan }

func cm(_ pair: (median: Float, p90: Float)?) -> String {
    guard let pair else { return "–" }
    return "\(f(Double(pair.median) * 100, 2)) / \(f(Double(pair.p90) * 100, 2))"
}

guard let capture = captureFolder(folder) else { fail("no Quick LiDAR capture in \(folder)", code: 2) }
let out = URL(fileURLWithPath: outFolder, isDirectory: true)
var evaluation: Evaluation
do {
    evaluation = try Evaluation(capture: capture, refined: refinedFolder.map { URL(fileURLWithPath: $0, isDirectory: true) })
} catch {
    fail("could not read the input: \(error)", code: 1)
}
// Small separate pieces (a tap, a rail) are what cleanup drops first: keep them to see what fusion made.
if keepSmall { evaluation.cleanup = .init(minComponentTriangles: 1, minComponentShare: 0) }
let reader = evaluation.reader
let voxelSizes = voxels ?? [reader.info.voxelSize]
var runs: [EvaluationRun] = []
for voxel in voxelSizes {
    for mode in modes {
        for alignment in (mode == .raw ? [RefinedAlignment.none] : alignments) {
            runs.append(EvaluationRun(mode: mode, alignment: alignment, voxelSize: voxel, weight: weight))
        }
    }
}
let pictureRecords = reader.keyframeRecords.filter { record in
    guard let name = record.keyframe else { return false }
    return viewNames.contains(((name as NSString).lastPathComponent as NSString).deletingPathExtension)
}

do {
    try FileManager.default.createDirectory(at: out.appendingPathComponent("runs"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: out.appendingPathComponent("renders"), withIntermediateDirectories: true)
} catch {
    fail("could not create \(out.path): \(error)", code: 1)
}

print("capture: \(capture.path)")
print("  \(reader.records.count) depth frames · \(reader.keyframeRecords.count) keyframes · live voxel \(f(Double(reader.info.voxelSize) * 1000)) mm · detail \(reader.info.detail.rawValue)")
if let refined = evaluation.refined {
    let model = refined.manifest.model
    print("refined: \(refined.directory.path) · \(refined.frames.count) keyframes at \(refined.manifest.width)×\(refined.manifest.height) · \(model?.repo ?? "?")@\(model?.revision?.prefix(12) ?? "?") (\(model?.inputOrientation ?? "?") input)")
}
print("cores: \(ProcessInfo.processInfo.activeProcessorCount) · runs: \(runs.map(\.name).joined(separator: ", "))")

var reference: (planes: [ReferencePlane], views: [Int: MeshView])?
var results: [RunResult] = []
var json: [[String: Any]] = []
for run in runs {
    let result: RunResult
    do {
        result = try evaluation.fuse(run)
    } catch {
        fail("\(run.name): \(error)", code: 1)
    }
    guard let mesh = result.mesh else { continue }
    let views = evaluation.lidarViews(mesh)
    var measured = result
    for (record, view) in views {
        measured.views.add(ViewAgreement.measure(view, lidar: evaluation.lidar[record.index]!))
    }
    if reference == nil {
        let planes = PlaneMetrics.detect(mesh, viewpoint: evaluation.viewpoint)
        reference = (planes, Dictionary(views.map { ($0.record.index, $0.view) }, uniquingKeysWith: { a, _ in a }))
        print("reference planes (from \(run.name)): \(planes.count) · \(planes.map { "\(f(Double($0.area), 2)) m²" }.joined(separator: ", "))")
    }
    measured.planeNoise = PlaneMetrics.noise(mesh, planes: reference!.planes)

    let ply = PLYWriter.binary(mesh, comments: ["lidarka-ml-eval \(run.name)", "cleaned marching cubes, metres, ARKit world axes (Y up)"])
    try? ply.write(to: out.appendingPathComponent("runs/\(run.name).ply"))
    for record in pictureRecords {
        guard let name = record.keyframe.map({ (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }),
              let view = evaluation.picture(mesh, record: record, width: picture.width, height: picture.height)
        else { continue }
        let folder = out.appendingPathComponent("renders/\(name)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? view.pgm().write(to: folder.appendingPathComponent("\(run.name).pgm"))
    }

    let noise = measured.planeNoise.compactMap { $0 }
    let rms = noise.isEmpty ? Double.nan : noise.map(\.rmsMillimetres).reduce(0, +) / Double(noise.count)
    let shift = noise.isEmpty ? Double.nan : noise.map(\.shiftMillimetres).reduce(0, +) / Double(noise.count)
    let localNoise = noise.map(\.localRmsMillimetres).filter(\.isFinite)
    let local = localNoise.isEmpty ? Double.nan : localNoise.reduce(0, +) / Double(localNoise.count)
    let v = measured.views
    let high = quantiles(v.highErrors)
    print("""
    \(run.name): \(measured.fusedFrames) frames fused in \(f(measured.fuseSeconds, 2)) s · \(measured.blocks) blocks (dropped \(measured.droppedBlocks)) · finalize-like \(f(measured.finalizeSeconds, 2)) s → \(measured.finalTriangles) triangles
      cleaned surface: \(measured.surface.triangles) triangles · \(f(measured.surface.area, 2)) m² · boundary \(f(measured.surface.boundaryLength, 1)) m (\(f(measured.surface.boundaryPerArea, 2)) m/m²)
      planes: RMS \(f(rms, 2)) mm · local (10 cm) \(f(local, 2)) mm · shift \(f(shift, 1)) mm (\(measured.planeNoise.map { $0.map { "\(f($0.rmsMillimetres, 2))/\(f($0.shiftMillimetres, 1))" } ?? "–" }.joined(separator: " ")))
      vs LiDAR at \(views.count) keyframes: missed \(f(percent(v.missed, v.measured), 2)) % · phantom \(f(percent(v.phantom, v.measured), 2)) % · empty \(f(percent(v.empty, v.pixels), 2)) % · weak covered \(f(percent(v.weakCovered, v.weak), 1)) % · |Δ| high med/p90 \(cm(high)) cm
    """)
    json.append([
        "run": run.name, "mode": run.mode.rawValue, "alignment": run.alignment.rawValue, "voxelMm": Double(run.voxelSize) * 1000,
        "weight": Double(run.weight), "frames": measured.fusedFrames, "blocks": measured.blocks, "droppedBlocks": measured.droppedBlocks,
        "fuseSeconds": measured.fuseSeconds, "finalizeSeconds": measured.finalizeSeconds, "finalTriangles": measured.finalTriangles,
        "cleanTriangles": measured.surface.triangles, "areaM2": measured.surface.area, "boundaryM": measured.surface.boundaryLength,
        "boundaryPerM2": measured.surface.boundaryPerArea, "planeRmsMm": rms, "planeLocalRmsMm": local, "planeShiftMm": shift,
        "planes": measured.planeNoise.map { $0.map { ["rmsMm": $0.rmsMillimetres, "shiftMm": $0.shiftMillimetres, "localRmsMm": $0.localRmsMillimetres, "vertices": $0.vertices] as [String: Any] } ?? [:] },
        "missedPct": percent(v.missed, v.measured), "phantomPct": percent(v.phantom, v.measured), "emptyPct": percent(v.empty, v.pixels),
        "weakCoveredPct": percent(v.weakCovered, v.weak),
        "highMedianCm": Double(high?.median ?? .nan) * 100, "highP90Cm": Double(high?.p90 ?? .nan) * 100,
    ])
    var stored = measured
    stored.mesh = nil
    results.append(stored)
}

var refinedJSON: [String: Any] = [:]
if evaluation.refined != nil, let reference {
    print("refined depth vs LiDAR (sampled at LiDAR pixel centres):")
    for alignment in alignments {
        guard let agreement = try? evaluation.refinedAgreement(reference: reference.views, alignment: alignment) else { continue }
        let high = quantiles(agreement.highSigned.map(abs))
        let signed = quantiles(agreement.highSigned)
        let fill = quantiles(agreement.weakAgainstReference)
        let flat = quantiles(agreement.weakFlatAgainstReference)
        let lidarFill = quantiles(agreement.weakLidarAgainstReference)
        let lidarFlat = quantiles(agreement.weakFlatLidarAgainstReference)
        print("  \(alignment.rawValue): high-confidence |Δ| med/p90 \(cm(high)) cm · signed median \(f(Double(signed?.median ?? .nan) * 100, 2)) cm · LiDAR weak \(f(percent(agreement.weak, agreement.pixels), 1)) % of pixels, \(f(percent(agreement.weakAgainstReference.count, agreement.weak), 1)) % of them seen by the raw mesh, |refined − raw mesh| there med/p90 \(cm(fill)) cm, away from edges (\(f(percent(agreement.weakFlatAgainstReference.count, agreement.weak), 1)) %) \(cm(flat)) cm; the weak LiDAR value itself there: \(cm(lidarFill)) cm, away from edges \(cm(lidarFlat)) cm")
        refinedJSON[alignment.rawValue] = [
            "highMedianCm": Double(high?.median ?? .nan) * 100, "highP90Cm": Double(high?.p90 ?? .nan) * 100,
            "signedMedianCm": Double(signed?.median ?? .nan) * 100, "weakPct": percent(agreement.weak, agreement.pixels),
            "weakSeenByRawPct": percent(agreement.weakAgainstReference.count, agreement.weak),
            "weakVsRawMedianCm": Double(fill?.median ?? .nan) * 100, "weakVsRawP90Cm": Double(fill?.p90 ?? .nan) * 100,
            "weakFlatPct": percent(agreement.weakFlatAgainstReference.count, agreement.weak),
            "weakFlatVsRawMedianCm": Double(flat?.median ?? .nan) * 100, "weakFlatVsRawP90Cm": Double(flat?.p90 ?? .nan) * 100,
            "weakLidarVsRawMedianCm": Double(lidarFill?.median ?? .nan) * 100, "weakLidarVsRawP90Cm": Double(lidarFill?.p90 ?? .nan) * 100,
            "weakFlatLidarVsRawMedianCm": Double(lidarFlat?.median ?? .nan) * 100, "weakFlatLidarVsRawP90Cm": Double(lidarFlat?.p90 ?? .nan) * 100,
        ]
        if alignment == alignments.first, !agreement.seconds.isEmpty {
            let sorted = agreement.seconds.sorted()
            print("  model time per keyframe (refine.py): median \(f(sorted[sorted.count / 2], 2)) s · max \(f(sorted.last!, 2)) s over \(sorted.count)")
            refinedJSON["modelSecondsMedian"] = sorted[sorted.count / 2]
        }
    }
}

print("")
print("| run | frames | fuse s | finalize s | final tri | clean tri | boundary m/m² | plane RMS mm | local RMS mm | plane shift mm | missed % | phantom % | weak covered % | |Δ| vs LiDAR med/p90 cm |")
print("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
for (row, result) in zip(json, results) {
    let d = { (key: String, digits: Int) in f(row[key] as? Double ?? .nan, digits) }
    print("| \(result.run.name) | \(result.fusedFrames) | \(d("fuseSeconds", 1)) | \(d("finalizeSeconds", 1)) | \(result.finalTriangles) | \(result.surface.triangles) | \(d("boundaryPerM2", 2)) | \(d("planeRmsMm", 2)) | \(d("planeLocalRmsMm", 2)) | \(d("planeShiftMm", 1)) | \(d("missedPct", 2)) | \(d("phantomPct", 2)) | \(d("weakCoveredPct", 1)) | \(d("highMedianCm", 2)) / \(d("highP90Cm", 2)) |")
}

/// JSON has no NaN: unmeasured numbers become null.
func sanitized(_ value: Any) -> Any {
    switch value {
    case let number as Double: return number.isFinite ? number : NSNull()
    case let dictionary as [String: Any]: return dictionary.mapValues(sanitized)
    case let array as [Any]: return array.map(sanitized)
    default: return value
    }
}

let document: [String: Any] = ["capture": capture.path, "runs": json, "refined": refinedJSON]
if let data = try? JSONSerialization.data(withJSONObject: sanitized(document), options: [.prettyPrinted, .sortedKeys]) {
    try? data.write(to: out.appendingPathComponent("metrics.json"))
    print("\nwrote \(out.appendingPathComponent("metrics.json").path), runs/*.ply, renders/<keyframe>/*.pgm")
}
exit(results.isEmpty ? 1 : 0)
