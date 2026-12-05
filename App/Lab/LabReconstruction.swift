import Foundation

#if !targetEnvironment(simulator)
// ObjectCaptureSession lives in the RealityKit × SwiftUI cross-import overlay: import both.
import RealityKit
import SwiftUI

/// On-device reconstruction for the lab: one `PhotogrammetrySession` per attempt, in a
/// nonisolated task (the session is not `Sendable`); only `ReconstructionEvent`s leave it.
enum LabReconstruction {
    typealias Detail = PhotogrammetrySession.Request.Detail

    @MainActor
    static func support() -> LabSupport {
        let objectCapture = ObjectCaptureSession.isSupported
        let photogrammetry = PhotogrammetrySession.isSupported
        let limits = photogrammetry ? PhotogrammetrySession.limits : nil
        return LabSupport(
            objectCapture: objectCapture,
            photogrammetry: photogrammetry,
            reason: objectCapture
                ? nil : "ObjectCaptureSession.isSupported is false: Object Capture needs LiDAR and an A14 or newer chip.",
            levels: details().map(level),
            reconstructionMaximumImages: limits?.maximumNumberOfInputImages,
            reconstructionMaximumImageDimension: limits?.maximumInputImageDimension)
    }

    /// Q2: every detail level the runtime builds. The iOS 27.2 SDK lets code name `.reduced` only
    /// (`.raw` does not compile for iOS, although the documentation lists it from iOS 17;
    /// `.preview`, `.medium`, `.full` and `.custom` are macOS-only), but `Detail` is
    /// `RawRepresentable`, so the cases the SDK hides are built from raw values and tried too.
    /// `.reduced` first: it is the level the product relies on.
    static func details() -> [Detail] {
        var found: [Detail] = [.reduced]
        func add(_ detail: Detail?) {
            if let detail, !found.contains(detail) { found.append(detail) }
        }
        for raw in 0..<16 {
            add(((raw as Any) as? Detail.RawValue).flatMap { Detail(rawValue: $0) })
        }
        for name in ["preview", "reduced", "medium", "full", "raw", "custom"] {
            add(((name as Any) as? Detail.RawValue).flatMap { Detail(rawValue: $0) })
        }
        return found
    }

    static func level(_ detail: Detail) -> LabReconstructionLevel {
        LabReconstructionLevel(name: String(describing: detail), rawValue: String(describing: detail.rawValue))
    }

    static func run(_ job: LabReconstructionJob, sink: @escaping @MainActor @Sendable (ReconstructionEvent) -> Void) async {
        let context = "reconstruction \(job.level.name)"
        guard let detail = details().first(where: { level($0) == job.level }) else {
            await sink(.rejected(LabError(
                t: 0, context: context, description: "this build does not know the level \(job.level.name)",
                localizedDescription: "", domain: "lab", code: 0)))
            return
        }
        var configuration = PhotogrammetrySession.Configuration()
        configuration.checkpointDirectory = job.checkpoint
        configuration.isObjectMaskingEnabled = job.objectMasking

        let session: PhotogrammetrySession
        do {
            session = try PhotogrammetrySession(input: job.images, configuration: configuration)
        } catch {
            await sink(.rejected(LabError(error, t: 0, context: "\(context): init")))
            return
        }
        let canceller = Canceller(session: session)
        await withTaskCancellationHandler {
            do {
                try session.process(requests: [.modelFile(url: job.output, detail: detail)])
            } catch {
                await sink(.rejected(LabError(error, t: 0, context: "\(context): process(requests:)")))
                return
            }
            do {
                for try await output in session.outputs {
                    let (event, isLast) = translate(output, file: job.relativeOutput, context: context)
                    if let event { await sink(event) }
                    if isLast { return }
                }
                await sink(.other("the output stream ended"))
            } catch {
                await sink(.streamFailed(LabError(error, t: 0, context: "\(context): outputs")))
            }
        } onCancel: {
            canceller.cancel()
        }
    }

    /// One output as an event, and whether it ends this single-request session.
    static func translate(_ output: PhotogrammetrySession.Output, file: String, context: String)
        -> (event: ReconstructionEvent?, isLast: Bool)
    {
        switch output {
        case .inputComplete:
            return (.inputComplete, false)
        case .requestProgress(_, let fraction):
            return (.progress(fraction: fraction), false)
        case .requestProgressInfo(_, let info):
            return (.progressInfo(stage: info.processingStage.map(stageName), etaSeconds: info.estimatedRemainingTime), false)
        case .invalidSample(let id, let reason):
            return (.invalidSample(id: id, reason: reason), false)
        case .skippedSample(let id):
            return (.skippedSample(id: id), false)
        case .automaticDownsampling:
            return (.automaticDownsampling, false)
        case .stitchingIncomplete:
            return (.stitchingIncomplete, false)
        case .requestComplete(_, let result):
            if case .modelFile = result { return (.modelReady(file: file), true) }
            return (.other("requestComplete: \(String(describing: result))"), false)
        case .requestError(_, let error):
            return (.requestFailed(LabError(error, t: 0, context: "\(context): requestError")), true)
        case .processingComplete:
            return (.processingComplete, true)
        case .processingCancelled:
            return (.cancelled, true)
        @unknown default:
            return (.other(String(describing: output)), false)
        }
    }

    static func stageName(_ stage: PhotogrammetrySession.Output.ProcessingStage) -> String {
        switch stage {
        case .preProcessing: "preProcessing"
        case .imageAlignment: "imageAlignment"
        case .pointCloudGeneration: "pointCloudGeneration"
        case .meshGeneration: "meshGeneration"
        case .textureMapping: "textureMapping"
        case .optimization: "optimization"
        @unknown default: String(describing: stage)
        }
    }

    /// Q4: the archive (textures, layers) and, through RealityKit, the mesh (triangles, size).
    @MainActor
    static func metrics(of url: URL, file: String) async -> ModelMetrics {
        var metrics = archiveMetrics(of: url, file: file)
        guard metrics.fileBytes <= 300_000_000 else {
            metrics.inspectionErrors.append("mesh: not loaded, the file is over 300 MB")
            return metrics
        }
        do {
            let entity = try await Entity(contentsOf: url)
            var triangles = 0
            var parts = 0
            var pending: [Entity] = [entity]
            while let next = pending.popLast() {
                pending.append(contentsOf: next.children)
                guard let model = next.components[ModelComponent.self] else { continue }
                for mesh in model.mesh.contents.models {
                    for part in mesh.parts {
                        parts += 1
                        triangles += (part.triangleIndices?.count ?? 0) / 3
                    }
                }
            }
            metrics.triangles = triangles
            metrics.meshParts = parts
            let extents = entity.visualBounds(recursive: true, relativeTo: nil, excludeInactive: false).extents
            metrics.extentsMM = [extents.x, extents.y, extents.z].map { LabMath.round(Double($0) * 1000, places: 1) }
        } catch {
            metrics.inspectionErrors.append("mesh: \(String(describing: error))")
        }
        return metrics
    }

    /// Cancels a session from the cancellation handler, which may run on any thread.
    private final class Canceller: @unchecked Sendable {
        let session: PhotogrammetrySession
        init(session: PhotogrammetrySession) { self.session = session }
        func cancel() { session.cancel() }
    }
}

#else

/// The Simulator has no `PhotogrammetrySession`: every attempt is refused, models are read from
/// their archive only.
enum LabReconstruction {
    static func run(_ job: LabReconstructionJob, sink: @escaping @MainActor @Sendable (ReconstructionEvent) -> Void) async {
        await sink(.rejected(LabError(
            t: 0, context: "reconstruction \(job.level.name)",
            description: "PhotogrammetrySession is not available in the Simulator",
            localizedDescription: "", domain: "lab", code: 0)))
    }

    @MainActor
    static func metrics(of url: URL, file: String) async -> ModelMetrics {
        archiveMetrics(of: url, file: file)
    }
}

#endif

extension LabReconstruction {
    /// The size, textures and layers of a USDZ, read from its zip directory.
    static func archiveMetrics(of url: URL, file: String) -> ModelMetrics {
        var metrics = ModelMetrics(file: file, fileBytes: LabSystem.fileSize(url))
        do {
            let contents = try USDZInspector.inspect(Data(contentsOf: url, options: .alwaysMapped))
            metrics.textures = contents.textures
            metrics.layers = contents.layers
        } catch {
            metrics.inspectionErrors.append("archive: \(String(describing: error))")
        }
        return metrics
    }
}
