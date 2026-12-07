import Foundation
import MeshCore
import Observation
import ScanCore

/// The export sheet's state (S20): the preset, «Розширено» (format, detail, texture, units, up
/// axis, centring, file name), live size estimates, the print check, and the export itself.
@MainActor @Observable
final class ExportModel {
    /// «3D-друк»: what the closed copy of the model is like (docs/dev/export-formats.md «Друк»).
    enum PrintCheck: Equatable {
        /// `PrintRepair` is still working on the copy.
        case checking
        /// Closed, one way round, outwards: ready for a slicer. `closed` openings were closed on the
        /// copy (0: the model was closed already).
        case ready(closed: Int)
        /// `count` holes stay open; `atBottom`: one of them is at the bottom (a floor cut closes it).
        case holes(Int, atBottom: Bool)
        /// No holes, but edges join three or more triangles (or faces disagree): a slicer may balk.
        case tangled

        init(_ result: PrintRepair.Result) {
            let report = result.report
            if report.boundaryEdges > 0 || !result.remainingHoles.isEmpty {
                self = .holes(max(1, result.remainingHoles.count), atBottom: result.remainingHoles.contains(where: \.atBottom))
            } else if !report.isPrintable {
                self = .tangled
            } else {
                self = .ready(closed: result.closedLoops)
            }
        }
    }

    enum Phase: Equatable {
        case loading
        case ready
        /// Writing the files; the fraction for the raw ZIP, nil otherwise.
        case exporting(Double?)
        case failed
    }

    enum Destination {
        case share
        case files
    }

    let item: LibraryScan
    private(set) var phase: Phase = .loading
    private(set) var geometry: ImportedGeometry?
    private(set) var statistics: MeshStatistics?
    private(set) var rawBytes: Int64 = 0
    /// The raw ZIP carries camera poses for COLMAP / Nerfstudio (a Quick LiDAR scan).
    private(set) var rawDataHasCameraPoses = false
    private(set) var preset: ExportPreset
    /// The formats written: the preset's, or the one chip picked in «Розширено».
    private(set) var formats: [ExportFormat]
    private(set) var isCustomFormat = false
    var options: ExportOptions
    /// The detail slider, 0…1 (1 keeps every triangle).
    var detail: Double = 1
    var fileName: String
    var showsAdvanced = false
    /// The last outcome, for the confirmation line («Збережено у Файли»).
    var outcome: FileHandoff.Outcome?
    /// The closed copy at full detail (`PrintRepair.close`), made in the background once «3D-друк»
    /// is chosen; nil until then.
    private(set) var printClosed: PrintRepair.Result?
    /// The copy last written to STL / 3MF and the detail it was written at.
    private var printWritten: (targetTriangles: Int?, result: PrintRepair.Result)?

    @ObservationIgnored private var closing: Task<PrintRepair.Result, Never>?
    @ObservationIgnored private let folder: URL

    init(item: LibraryScan, preset stored: String?) {
        self.item = item
        let preset = ExportPreset(rawValue: stored ?? "") ?? .arWeb
        self.preset = preset
        formats = preset.formats
        options = preset.defaultOptions
        fileName = ExportFileName.make(from: item.manifest.name)
        folder = FileManager.default.temporaryDirectory.appending(path: "export-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    var isPointCloud: Bool {
        if case .pointCloud = geometry { return true }
        return false
    }

    var hasRawData: Bool { item.frameCount > 0 }

    // MARK: Loading

    func load(from viewer: ViewerModel) async {
        let bundle = item.bundle
        (rawBytes, rawDataHasCameraPoses) = await Task.detached(priority: .utility) {
            (ExportPipeline.rawDataBytes(of: bundle), ExportPipeline.rawDataHasCameraPoses(bundle))
        }.value
        do {
            let geometry = try await viewer.loadedGeometry()
            self.geometry = geometry
            if case .mesh(let mesh) = geometry {
                statistics = await Task.detached(priority: .userInitiated) { MeshStatistics(mesh) }.value
            }
            if !isAvailable(preset) {
                select(isPointCloud ? .pointCloud : .arWeb)
            }
            phase = .ready
            checkPrintability()
        } catch {
            // The raw frames can still go out.
            if hasRawData {
                select(.rawData)
                phase = .ready
            } else {
                phase = .failed
            }
        }
    }

    /// Removes the exported files (the sheet closed).
    func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Choices

    func isAvailable(_ preset: ExportPreset) -> Bool {
        switch preset {
        case .rawData: hasRawData
        case .pointCloud: geometry != nil
        case .print3D, .arWeb, .gameEditor: geometry != nil && !isPointCloud
        }
    }

    func isAvailable(_ format: ExportFormat) -> Bool {
        guard geometry != nil else { return false }
        return isPointCloud ? !format.requiresMesh : true
    }

    func select(_ preset: ExportPreset) {
        guard isAvailable(preset) else { return }
        self.preset = preset
        formats = preset.formats
        isCustomFormat = false
        let detailBefore = options.targetTriangleCount
        options = preset.defaultOptions
        options.targetTriangleCount = detailBefore
        checkPrintability()
    }

    /// A format chip in «Розширено»: that format alone.
    func choose(_ format: ExportFormat) {
        guard isAvailable(format) else { return }
        if preset == .rawData { preset = isPointCloud ? .pointCloud : .arWeb }
        formats = [format]
        isCustomFormat = true
        checkPrintability()
    }

    /// The single chip shown as selected (the first of the preset's formats).
    var chosenFormat: ExportFormat? { formats.first }

    /// The mesh's vertices go out as points: a point cloud scan, or «Хмара точок» on a mesh.
    var exportsPointCloud: Bool {
        isPointCloud || (preset == .pointCloud && !isCustomFormat)
    }

    /// Options as the selected formats fix them (GLB / USDZ: meters, Y up; 3MF: Z up).
    var effectiveOptions: ExportOptions {
        var options = options
        options.targetTriangleCount = targetTriangles
        return options
    }

    /// The unit control is fixed when every selected format fixes it.
    var fixedUnit: ExportUnit? {
        let units = Set(formats.compactMap(\.fixedUnit))
        return units.count == 1 && formats.allSatisfy({ $0.fixedUnit != nil }) ? units.first : nil
    }

    var fixedUpAxis: UpAxis? {
        let axes = Set(formats.compactMap(\.fixedUpAxis))
        return axes.count == 1 && formats.allSatisfy({ $0.fixedUpAxis != nil }) ? axes.first : nil
    }

    var carriesTexture: Bool {
        !exportsPointCloud && formats.contains(where: \.carriesTexture)
            && statistics.map { $0.textureByteCount > 0 } == true
    }

    // MARK: Detail

    var totalTriangles: Int { statistics?.triangleCount ?? 0 }

    /// Logarithmic between 1 % (at least 500) and all triangles; nil at the right end.
    var targetTriangles: Int? {
        let total = totalTriangles
        guard total > 0, detail < 0.999 else { return nil }
        let low = Double(min(total, max(500, total / 100)))
        let value = exp(log(low) + (log(Double(total)) - log(low)) * detail)
        return max(1, Int(value.rounded()))
    }

    var shownTriangles: Int { targetTriangles ?? totalTriangles }

    // MARK: Sizes

    /// Bytes per selected format, as the sheet's footer lists them («USDZ 18,4 МБ · GLB 16,9 МБ»).
    var estimates: [(format: ExportFormat, bytes: Int64)] {
        guard preset != .rawData || isCustomFormat else { return [] }
        return formats.compactMap { format in estimate(format).map { (format, $0) } }
    }

    var totalBytes: Int64 {
        if preset == .rawData, !isCustomFormat { return rawBytes }
        return estimates.reduce(0) { $0 + $1.bytes }
    }

    private func estimate(_ format: ExportFormat) -> Int64? {
        let options = effectiveOptions
        switch geometry {
        case .pointCloud(let cloud):
            guard !format.requiresMesh else { return nil }
            var count = cloud.count
            if let target = options.targetTriangleCount, totalTriangles > 0 { count = min(count, target) }
            return Int64(ExportSizeEstimator.pointCloudBytes(
                count: count, hasNormals: cloud.normals != nil, hasColors: cloud.colors != nil, options: options))
        case .mesh:
            guard let statistics else { return nil }
            if exportsPointCloud {
                let share = Double(shownTriangles) / Double(max(totalTriangles, 1))
                let count = max(1, Int(Double(statistics.vertexCount) * share))
                return Int64(ExportSizeEstimator.pointCloudBytes(
                    count: count, hasNormals: statistics.hasNormals, hasColors: statistics.textureByteCount > 0, options: options))
            }
            return Int64(ExportSizeEstimator.bytes(for: statistics, format: format, options: options, title: item.manifest.name))
        case nil:
            return nil
        }
    }

    // MARK: Printing

    /// STL and 3MF go out closed: «3D-друк» on a mesh, with a print format selected.
    var closesForPrinting: Bool {
        preset.closesMeshForPrinting && geometry != nil && !exportsPointCloud && formats.contains(where: \.isForPrinting)
    }

    /// The sheet's print line: the copy last written when the slider is where it was, else the copy
    /// at full detail (the slider's simplification is closed again on export).
    var printCheck: PrintCheck? {
        guard closesForPrinting else { return nil }
        if let printWritten, printWritten.targetTriangles == targetTriangles { return PrintCheck(printWritten.result) }
        return printClosed.map { PrintCheck($0) } ?? .checking
    }

    /// Closes the copy in the background once «3D-друк» needs it; the sheet stays usable meanwhile.
    func checkPrintability() {
        guard closesForPrinting, closing == nil, case .mesh(let mesh) = geometry else { return }
        let started = ContinuousClock.now
        let task = Task.detached(priority: .userInitiated) { PrintRepair.close(mesh) }
        closing = task
        let scan = item.id
        Task {
            let result = await task.value
            printClosed = result
            Self.logPrintCheck(result, scan: scan, seconds: AppUptime.seconds(started.duration(to: .now)))
        }
    }

    private static func logPrintCheck(_ result: PrintRepair.Result, scan: UUID, seconds: Double) {
        let report = result.report
        Log.export.info("print_check", "", [
            "scan": .string(scan.uuidString), "triangles": .int(report.triangleCount),
            "capped": .int(result.cappedLoops), "filled": .int(result.filledHoles),
            "removed": .int(result.removedTriangles), "flipped": .int(result.flippedTriangles),
            "holes_left": .int(result.remainingHoles.count), "non_manifold": .int(report.nonManifoldEdges),
            "printable": .bool(report.isPrintable), "seconds": .seconds(seconds),
        ])
    }

    // MARK: Export

    private func reportProgress(_ fraction: Double) {
        if case .exporting = phase { phase = .exporting(fraction) }
    }

    /// Writes the files for `destination` (OBJ zipped for sharing) and returns them.
    func export(for destination: Destination) async throws -> [URL] {
        phase = .exporting(nil)
        defer { phase = .ready }
        let run = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)

        if preset == .rawData, !isCustomFormat {
            let bundle = item.bundle
            let name = fileName
            let model = self
            let report: @Sendable (Double) -> Void = { fraction in
                Task { @MainActor in model.reportProgress(fraction) }
            }
            let url = try await Task.detached(priority: .userInitiated) {
                try ExportPipeline.exportRawData(of: bundle, fileBaseName: name, to: run, progress: report)
            }.value
            return [url]
        }

        guard let geometry else { throw ModelLoadError.empty }
        let request = ExportRequest(
            formats: formats, options: effectiveOptions, title: item.manifest.name, fileBaseName: fileName,
            asPointCloud: exportsPointCloud && !isPointCloud, closesForPrinting: closesForPrinting)
        // «3D-друк»: the copy closed in the background, at the slider's detail; the line follows it.
        var printable: PrintRepair.Result?
        if request.closesForPrinting, case .mesh(let mesh) = geometry {
            checkPrintability()
            let closed = await closing?.value
            let target = request.options.targetTriangleCount
            let result = await Task.detached(priority: .userInitiated) {
                ExportPipeline.printable(mesh, closed: closed, targetTriangles: target)
            }.value
            printWritten = (target, result)
            printable = result
        }
        let zip = destination == .share
        let printModel = printable
        return try await Task.detached(priority: .userInitiated) {
            try ExportPipeline.export(geometry, request: request, to: run, zipMultiFile: zip, printModel: printModel)
        }.value
    }
}
