import Foundation
import ScanCore
#if !targetEnvironment(simulator)
import RealityKit
#endif

/// One reconstruction: frames in, a USDZ out.
struct ReconstructionRequest: Equatable, Sendable {
    var images: URL
    var checkpoint: URL
    var output: URL
    var objectMasking: Bool
    /// Photos of a place: keep everything they show, not only what sits in the middle.
    var ignoresBoundingBox = false
    /// Photos of a thing: find it in them and build it alone (`ObjectPhotosReconstruction`).
    var isolatesObject = false
    /// `capture/`, for engines that read more than the images (Quick LiDAR's depth and poses).
    var capture: URL? = nil
    /// The scan's name, for the model's metadata.
    var name: String? = nil
}

/// What a run reports while it works (all `Sendable`; the session itself is not).
enum ReconstructionUpdate: Equatable, Sendable {
    /// The frames are read; processing begins.
    case inputComplete
    /// The request's overall fraction, 0...1.
    case progress(Double)
    case progressInfo(stage: ReconstructionStage?, remaining: TimeInterval?)
    case invalidSample
    case skippedSample
    /// The frames could not all be stitched together.
    case stitchingIncomplete
    /// The session scaled the frames down to fit the device.
    case automaticDownsampling
    /// The engine measured the model against its capture (Quick LiDAR: median |model − LiDAR|).
    case measured(accuracyMillimetres: Double)
}

enum ReconstructionResult: Equatable, Sendable {
    /// The model file is written at the request's output.
    case completed
    /// Cancelled through task cancellation.
    case cancelled
    /// `message`: the system's error, verbatim, for `ScanFailure.message`.
    case failed(ReconstructionErrorKind, message: String)
}

/// The reconstruction behind the queue: `PhotogrammetrySession` on a device, a clean refusal in
/// the Simulator, a script in the tests. Cancelling the calling task cancels the run.
protocol ReconstructionEngine: Sendable {
    /// Whether this device can reconstruct at all.
    @MainActor var isSupported: Bool { get }

    func reconstruct(
        _ request: ReconstructionRequest, events: @escaping @Sendable (ReconstructionUpdate) async -> Void
    ) async -> ReconstructionResult
}

#if !targetEnvironment(simulator)

/// `PhotogrammetrySession` at `.reduced`, the only detail iOS documents (spike S1: `.raw` does not
/// compile for iOS, the others are macOS-only). One session per run, in a nonisolated task: the
/// session is not `Sendable`, so only events leave it.
struct PhotogrammetryEngine: ReconstructionEngine {
    @MainActor var isSupported: Bool { PhotogrammetrySession.isSupported }

    func reconstruct(
        _ request: ReconstructionRequest, events: @escaping @Sendable (ReconstructionUpdate) async -> Void
    ) async -> ReconstructionResult {
        let canceller = PhotogrammetryCanceller()
        return await withTaskCancellationHandler {
            if request.isolatesObject {
                switch await ObjectPhotosReconstruction(request: request, canceller: canceller, events: events).run() {
                case .finished(let result):
                    return result
                case .noObject(let reason):
                    Log.processing.notice("object_photos_plain", "", ["reason": .string(reason)])
                }
            }
            return await reconstructPlainly(request, canceller: canceller, events: events)
        } onCancel: {
            canceller.cancel()
        }
    }

    /// One pass over the photos, with the session's own idea of what to build.
    private func reconstructPlainly(
        _ request: ReconstructionRequest, canceller: PhotogrammetryCanceller, events: @Sendable (ReconstructionUpdate) async -> Void
    ) async -> ReconstructionResult {
        if Task.isCancelled { return .cancelled }
        var configuration = PhotogrammetrySession.Configuration()
        // Object Capture's checkpoint from the capture, and the session's own checkpoints: a run
        // that starts again after an interruption picks up from there.
        configuration.checkpointDirectory = request.checkpoint
        configuration.isObjectMaskingEnabled = request.objectMasking
        configuration.ignoreBoundingBox = request.ignoresBoundingBox

        let session: PhotogrammetrySession
        do {
            session = try PhotogrammetrySession(input: request.images, configuration: configuration)
        } catch {
            return .failed(Self.kind(of: error), message: Self.message(error, context: "init"))
        }
        canceller.use(session)
        defer { canceller.use(nil) }
        do {
            try session.process(requests: [.modelFile(url: request.output, detail: .reduced)])
        } catch {
            return .failed(Self.kind(of: error), message: Self.message(error, context: "process(requests:)"))
        }
        do {
            for try await output in session.outputs {
                switch output {
                case .inputComplete:
                    await events(.inputComplete)
                case .requestProgress(_, let fraction):
                    await events(.progress(fraction))
                case .requestProgressInfo(_, let info):
                    await events(.progressInfo(
                        stage: info.processingStage.flatMap { ReconstructionStage(sessionStage: Self.stageName($0)) },
                        remaining: info.estimatedRemainingTime))
                case .invalidSample:
                    await events(.invalidSample)
                case .skippedSample:
                    await events(.skippedSample)
                case .automaticDownsampling:
                    await events(.automaticDownsampling)
                case .stitchingIncomplete:
                    await events(.stitchingIncomplete)
                case .requestComplete(_, let result):
                    if case .modelFile = result { return .completed }
                case .requestError(_, let error):
                    return .failed(Self.kind(of: error), message: Self.message(error, context: "requestError"))
                case .processingComplete:
                    return .failed(.other, message: "processingComplete without a model file")
                case .processingCancelled:
                    return .cancelled
                @unknown default:
                    continue
                }
            }
            return Task.isCancelled ? .cancelled : .failed(.other, message: "the output stream ended")
        } catch {
            return Task.isCancelled ? .cancelled : .failed(Self.kind(of: error), message: Self.message(error, context: "outputs"))
        }
    }

    static func kind(of error: any Error) -> ReconstructionErrorKind {
        guard let error = error as? PhotogrammetrySession.Error else {
            let error = error as NSError
            let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError ?? error
            let isFull = error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError
                || cause.domain == NSPOSIXErrorDomain && cause.code == Int(ENOSPC)
            return isFull ? .insufficientStorage : .other
        }
        switch error {
        case .insufficientStorage: return .insufficientStorage
        case .invalidImages: return .invalidImages
        case .invalidOutput: return .other
        @unknown default: return .other
        }
    }

    /// The error as `ScanFailure.message` keeps it: description, domain and code.
    static func message(_ error: any Error, context: String) -> String {
        let nsError = error as NSError
        return "\(context): \(String(describing: error)) [\(nsError.domain) \(nsError.code)]"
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
}

#else

/// The Simulator has no `PhotogrammetrySession`: every run is refused as `unsupported`.
struct PhotogrammetryEngine: ReconstructionEngine {
    @MainActor var isSupported: Bool { false }

    func reconstruct(
        _ request: ReconstructionRequest, events: @escaping @Sendable (ReconstructionUpdate) async -> Void
    ) async -> ReconstructionResult {
        .failed(.unsupported, message: "PhotogrammetrySession is not available in the Simulator")
    }
}

#endif
