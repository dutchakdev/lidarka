import Foundation
import MeshCore
import Observation
import ScanCore

/// The export sheet's state (S20): the preset, «Розширено» (format, detail, texture, units, up
/// axis, centring, file name), live size estimates, and the export itself.
@MainActor @Observable
final class ExportModel {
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
    }

    /// A format chip in «Розширено»: that format alone.
    func choose(_ format: ExportFormat) {
        guard isAvailable(format) else { return }
        if preset == .rawData { preset = isPointCloud ? .pointCloud : .arWeb }
        formats = [format]
        isCustomFormat = true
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
            asPointCloud: exportsPointCloud && !isPointCloud)
        let zip = destination == .share
        return try await Task.detached(priority: .userInitiated) {
            try ExportPipeline.export(geometry, request: request, to: run, zipMultiFile: zip)
        }.value
    }
}
