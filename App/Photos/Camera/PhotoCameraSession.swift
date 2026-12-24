import AVFoundation
import CoreMotion
import ImageIO
import os
import ScanCore
import SwiftUI
import UIKit

/// The back camera with LiDAR's distances and the motion sensors (`PhotoCameraDriving`).
///
/// The LiDAR camera shoots with the main lens and puts a depth map into every HEIC: from it
/// `PhotogrammetrySession` learns the real size. Without LiDAR the wide camera shoots the same photos
/// without distances. The settings stay as even as they can from photo to photo, as Apple asks: one
/// lens, no zoom, no flash, and the white balance of the first photo.
@MainActor
final class PhotoCameraSession: PhotoCameraDriving {
    private let worker: PhotoCameraWorker

    /// nil without a back camera.
    init?() {
        guard let device = PhotoCameraWorker.device() else { return nil }
        worker = PhotoCameraWorker(device: device)
    }

    func start(measuresOverlap: Bool) async throws -> AsyncStream<PhotoReading> {
        // Queued before anything is awaited, so a `stop()` that follows comes after it.
        let readings = worker.readings(measuresOverlap: measuresOverlap)
        try await withCheckedThrowingContinuation { worker.start($0) }
        return readings
    }

    func stop() { worker.stop() }
    func takePhoto(to url: URL) async throws -> Bool { try await worker.takePhoto(to: url) }
    func compare(with photo: URL) { worker.compare(with: photo) }
    func preview() -> AnyView { AnyView(PhotoCameraPreview(worker: worker).accessibilityHidden(true)) }
}

/// Everything that touches the capture session runs on `queue`; frames are compared on `frames`, so a slow
/// comparison never holds up the shutter. What both need is behind `shared`.
private final class PhotoCameraWorker: NSObject, @unchecked Sendable {
    /// Larger photos take longer and come without depth; the reconstruction on the device is `.reduced`.
    private static let largestPhoto = 4_100
    private static let readingInterval = 1.0 / 20
    private static let overlapInterval = 0.2
    /// A photo that isn't there after so many seconds isn't coming (the session stopped under it).
    private static let longestShot = 10.0

    private struct Shared {
        var continuation: AsyncStream<PhotoReading>.Continuation?
        /// The frame now and the frame at the last photo, both as the sensor sees them.
        var frame: LumaGrid?
        var last: LumaGrid?
        var overlap: Double?
        var isPlain = false
        var measuresOverlap = false
    }

    let session = AVCaptureSession()
    let device: AVCaptureDevice
    private let queue = DispatchQueue(label: "com.dutchakdev.lidarka.photo-camera", qos: .userInitiated)
    private let frames = DispatchQueue(label: "com.dutchakdev.lidarka.photo-camera.frames", qos: .utility)
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let motion = CMMotionManager()
    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    private var isConfigured = false
    private var isWanted = false
    private var isShooting = false
    /// How the phone is held; it can be known before there is a connection to tell.
    private var rotation: Double?
    /// Photos being taken: `AVCapturePhotoOutput` doesn't keep its delegate.
    private var shots: [Int64: PhotoShot] = [:]
    private var restart: (any NSObjectProtocol)?
    private var lastCompared = 0.0

    init(device: AVCaptureDevice) {
        self.device = device
    }

    static func device() -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    // MARK: Running

    func readings(measuresOverlap: Bool) -> AsyncStream<PhotoReading> {
        let (stream, continuation) = AsyncStream.makeStream(of: PhotoReading.self, bufferingPolicy: .bufferingNewest(1))
        shared.withLock {
            $0.continuation?.finish()
            $0.continuation = continuation
            $0.measuresOverlap = measuresOverlap
            $0.overlap = nil
        }
        return stream
    }

    func start(_ done: CheckedContinuation<Void, any Error>) {
        queue.async { [self] in
            do {
                try configure()
                isWanted = true
                session.startRunning()
                guard session.isRunning else { throw PhotoCameraFailure.unavailable }
                startMotion()
                done.resume()
            } catch {
                isWanted = false
                done.resume(throwing: error)
            }
        }
    }

    func stop() {
        shared.withLock {
            $0.continuation?.finish()
            $0.continuation = nil
        }
        queue.async { [self] in
            isWanted = false
            motion.stopDeviceMotionUpdates()
            session.stopRunning()
        }
    }

    private func configure() throws {
        guard !isConfigured else { return }
        try connect()
        // The preset's format is the device's only once that is committed: its photo sizes and depth
        // formats are asked after.
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if !photoOutput.isDepthDataDeliverySupported, let format = Self.depthFormat(of: device) {
            device.activeFormat = format
        }
        if photoOutput.isDepthDataDeliverySupported {
            if let depth = Self.distances(of: device.activeFormat) { device.activeDepthDataFormat = depth }
            photoOutput.isDepthDataDeliveryEnabled = true
        }
        if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
        if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
        photoOutput.maxPhotoQualityPrioritization = .balanced
        if let size = Self.photoSize(of: device.activeFormat) { photoOutput.maxPhotoDimensions = size }

        restart = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
        ) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
            Log.capture.error("photo_camera_runtime", error: error ?? PhotoCameraFailure.unavailable)
            self?.recover(from: error?.code)
        }
        rotate()
        isConfigured = true
        Log.capture.notice("photo_camera", "", [
            "device": .string(device.deviceType.rawValue), "depth": .bool(photoOutput.isDepthDataDeliveryEnabled),
            "width": .int(Int(photoOutput.maxPhotoDimensions.width)),
        ])
    }

    private func connect() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        // A second try after a failed one finds the parts already in place.
        if session.inputs.isEmpty {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { throw PhotoCameraFailure.unavailable }
            session.addInput(input)
        }
        if !session.outputs.contains(photoOutput) {
            guard session.canAddOutput(photoOutput) else { throw PhotoCameraFailure.unavailable }
            session.addOutput(photoOutput)
        }
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        videoOutput.setSampleBufferDelegate(self, queue: frames)
        if !session.outputs.contains(videoOutput), session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
    }

    /// The media services can be reset under a running camera: it starts again. Any other error ends the
    /// readings, and the screen offers to try again.
    private func recover(from code: AVError.Code?) {
        queue.async { [self] in
            guard isWanted, !session.isRunning else { return }
            if code == .mediaServicesWereReset { session.startRunning() }
            if !session.isRunning { shared.withLock { $0.continuation }?.finish() }
        }
    }

    deinit {
        if let restart { NotificationCenter.default.removeObserver(restart) }
    }

    /// The largest 4:3 format that delivers depth, when the photo preset's doesn't.
    private static func depthFormat(of device: AVCaptureDevice) -> AVCaptureDevice.Format? {
        device.formats
            .filter { format in
                let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return !format.supportedDepthDataFormats.isEmpty && Int(size.width) * 3 == Int(size.height) * 4
                    && CMFormatDescriptionGetMediaSubType(format.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            }
            .max { (photoSize(of: $0)?.width ?? 0) < (photoSize(of: $1)?.width ?? 0) }
    }

    /// Metres, as `Float32` when there is a choice, at the most points.
    private static func distances(of format: AVCaptureDevice.Format) -> AVCaptureDevice.Format? {
        func rank(_ depth: AVCaptureDevice.Format) -> (Int32, Int) {
            let type = CMFormatDescriptionGetMediaSubType(depth.formatDescription)
            return (CMVideoFormatDescriptionGetDimensions(depth.formatDescription).width, type == kCVPixelFormatType_DepthFloat32 ? 1 : 0)
        }
        return format.supportedDepthDataFormats
            .filter {
                [kCVPixelFormatType_DepthFloat16, kCVPixelFormatType_DepthFloat32]
                    .contains(CMFormatDescriptionGetMediaSubType($0.formatDescription))
            }
            .max { rank($0) < rank($1) }
    }

    private static func photoSize(of format: AVCaptureDevice.Format) -> CMVideoDimensions? {
        format.supportedMaxPhotoDimensions.filter { $0.width <= largestPhoto }.max { $0.width < $1.width }
    }

    // MARK: Readings

    private func startMotion() {
        guard motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = Self.readingInterval
        let operations = OperationQueue()
        operations.underlyingQueue = queue
        let frames = CMMotionManager.availableAttitudeReferenceFrames()
        // Both have z up and a heading of their own; the corrected one drifts less.
        motion.startDeviceMotionUpdates(
            using: frames.contains(.xArbitraryCorrectedZVertical) ? .xArbitraryCorrectedZVertical : .xArbitraryZVertical,
            to: operations
        ) { [weak self] motion, _ in
            guard let self, let motion else { return }
            read(motion)
        }
    }

    /// On `queue`.
    private func read(_ motion: CMDeviceMotion) {
        // The matrix turns the reference axes into the phone's; the camera looks along the phone's −z.
        let m = motion.attitude.rotationMatrix
        let aim = PhotoReading.aim(along: SIMD3(-m.m31, -m.m32, -m.m33))
        let turn = motion.rotationRate, push = motion.userAcceleration
        let view = shared.withLock { (overlap: $0.overlap, isPlain: $0.isPlain) }
        let reading = PhotoReading(
            heading: aim.heading, tilt: aim.tilt,
            turnRate: (turn.x * turn.x + turn.y * turn.y + turn.z * turn.z).squareRoot() * 180 / .pi,
            shake: (push.x * push.x + push.y * push.y + push.z * push.z).squareRoot(),
            isSharp: !device.isAdjustingFocus && !device.isAdjustingExposure,
            isDark: PhotoLight.isDark(
                aperture: Double(device.lensAperture), duration: device.exposureDuration.seconds, iso: Double(device.iso)),
            overlap: view.overlap, isPlain: view.isPlain,
            isReady: session.isRunning && !session.isInterrupted && !isShooting)
        shared.withLock { $0.continuation }?.yield(reading)
    }

    func compare(with photo: URL) {
        frames.async { [self] in
            let grid = Self.grid(of: photo)
            shared.withLock {
                $0.last = grid
                $0.overlap = nil
            }
        }
    }

    /// The photo as the sensor saw it: without turning it upright, like the live frames.
    private static func grid(of photo: URL) -> LumaGrid? {
        guard let source = CGImageSourceCreateWithURL(photo as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: false,
                  kCGImageSourceThumbnailMaxPixelSize: 256,
              ] as CFDictionary)
        else { return nil }
        let size = image.width >= image.height ? (width: 64, height: 48) : (width: 48, height: 64)
        var pixels = [UInt8](repeating: 0, count: size.width * size.height)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: size.width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
            return true
        }
        return isDrawn ? LumaGrid(width: size.width, height: size.height, values: pixels.map(Float.init)) : nil
    }

    // MARK: Photos

    func takePhoto(to url: URL) async throws -> Bool {
        try await withCheckedThrowingContinuation { done in
            queue.async { [self] in
                guard session.isRunning, !isShooting, photoOutput.connection(with: .video)?.isActive == true else {
                    return done.resume(throwing: PhotoCameraFailure.noPhoto)
                }
                let settings = photoOutput.availablePhotoCodecTypes.contains(.hevc)
                    ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc]) : AVCapturePhotoSettings()
                settings.flashMode = .off
                settings.photoQualityPrioritization = .balanced
                settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
                settings.isDepthDataDeliveryEnabled = photoOutput.isDepthDataDeliveryEnabled
                settings.isShutterSoundSuppressionEnabled = photoOutput.isShutterSoundSuppressionSupported
                isShooting = true
                let id = settings.uniqueID
                // What the next photo is compared with: the view at this moment, if the photo comes out.
                let before = shared.withLock { state in
                    defer {
                        state.last = state.frame ?? state.last
                        state.overlap = state.frame == nil ? nil : 1
                    }
                    return state.last
                }
                let shot = PhotoShot(url: url) { [weak self] result in
                    guard let self else { return done.resume(with: result) }
                    queue.async {
                        self.shots[id] = nil
                        self.isShooting = false
                        if case .success = result {
                            self.settle()
                        } else {
                            self.shared.withLock {
                                $0.last = before
                                $0.overlap = nil
                            }
                        }
                        done.resume(with: result)
                    }
                }
                shots[id] = shot
                queue.asyncAfter(deadline: .now() + Self.longestShot) { shot.giveUp() }
                photoOutput.capturePhoto(with: settings, delegate: shot)
            }
        }
    }

    /// After the first photo: the same white balance for the rest, so the texture has one colour.
    private func settle() {
        guard device.whiteBalanceMode != .locked, device.isWhiteBalanceModeSupported(.locked),
              (try? device.lockForConfiguration()) != nil
        else { return }
        device.whiteBalanceMode = .locked
        device.unlockForConfiguration()
    }

    /// Turns the photos upright however the phone is held (`AVCaptureDevice.RotationCoordinator`).
    func setCaptureRotation(_ angle: Double) {
        queue.async { [self] in
            rotation = angle
            rotate()
        }
    }

    private func rotate() {
        guard let rotation, let connection = photoOutput.connection(with: .video),
              connection.isVideoRotationAngleSupported(rotation)
        else { return }
        connection.videoRotationAngle = rotation
    }
}

extension PhotoCameraWorker: AVCaptureVideoDataOutputSampleBufferDelegate {
    /// On `frames`: five times a second a small grey copy, and for a place its overlap with the last photo.
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard time - lastCompared >= Self.overlapInterval, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              shared.withLock({ $0.measuresOverlap }), let grid = Self.grid(of: buffer)
        else { return }
        lastCompared = time
        let isPlain = grid.isPlain
        let last = shared.withLock {
            $0.isPlain = isPlain
            $0.frame = grid
            return $0.last
        }
        guard let last else { return }
        let overlap = PhotoOverlap.share(of: last, in: grid)
        // A photo taken meanwhile is the one to compare with from now on.
        shared.withLock { if $0.last == last { $0.overlap = overlap } }
    }

    private static func grid(of buffer: CVImageBuffer) -> LumaGrid? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0), height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let size = width >= height ? (width: 64, height: 48) : (width: 48, height: 64)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var values: [Float] = []
        values.reserveCapacity(size.width * size.height)
        // Four by four points of every cell are enough.
        for y in 0..<size.height {
            for x in 0..<size.width {
                var sum = 0
                for j in 0..<4 {
                    let line = (y * 4 + j) * height / (size.height * 4) * row
                    for i in 0..<4 { sum += Int(bytes[line + (x * 4 + i) * width / (size.width * 4)]) }
                }
                values.append(Float(sum) / 16)
            }
        }
        return LumaGrid(width: size.width, height: size.height, values: values)
    }
}

/// One photo on its way to its file.
private final class PhotoShot: NSObject, AVCapturePhotoCaptureDelegate, Sendable {
    private struct State {
        var done: (@Sendable (Result<Bool, any Error>) -> Void)?
        var result: Result<Bool, any Error>?
    }

    private let url: URL
    private let state: OSAllocatedUnfairLock<State>

    /// `done` is called once.
    init(url: URL, done: @escaping @Sendable (Result<Bool, any Error>) -> Void) {
        self.url = url
        state = OSAllocatedUnfairLock(initialState: State(done: done))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        let result = Result {
            if let error { throw error }
            guard var data = photo.fileDataRepresentation() else { throw PhotoCameraFailure.noPhoto }
            var hasDepth = photo.depthData != nil
            if hasDepth, !Self.hasReadableDepth(data) {
                // `PhotogrammetrySession` refuses a photo whose distances it can't read.
                hasDepth = false
                Log.capture.warning("photo_depth_unreadable")
                data = photo.fileDataRepresentation(with: WithoutDepth()) ?? data
            }
            try data.write(to: url, options: .atomic)
            return hasDepth
        }
        state.withLock { $0.result = result }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?
    ) {
        finish(orElse: error)
    }

    func giveUp() { finish(orElse: nil) }

    private func finish(orElse error: (any Error)?) {
        let (done, result) = state.withLock { state in
            defer { state.done = nil }
            return (state.done, state.result)
        }
        done?(result ?? .failure(error ?? PhotoCameraFailure.noPhoto))
    }

    static func hasReadableDepth(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return [kCGImageAuxiliaryDataTypeDepth, kCGImageAuxiliaryDataTypeDisparity].contains {
            CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), $0) != nil
        }
    }

    private final class WithoutDepth: NSObject, AVCapturePhotoFileDataRepresentationCustomizer {
        func replacementDepthData(for photo: AVCapturePhoto) -> AVDepthData? { nil }
    }
}

/// The live picture, whole and upright.
private struct PhotoCameraPreview: UIViewRepresentable {
    let worker: PhotoCameraWorker

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = worker.session
        view.previewLayer.videoGravity = .resizeAspectFill
        let coordinator = AVCaptureDevice.RotationCoordinator(device: worker.device, previewLayer: view.previewLayer)
        context.coordinator.follow(coordinator, layer: view.previewLayer, worker: worker)
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    func makeCoordinator() -> Rotation { Rotation() }

    final class PreviewView: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        // swiftlint:disable:next force_cast
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    @MainActor
    final class Rotation {
        private var coordinator: AVCaptureDevice.RotationCoordinator?
        private var observations: [NSKeyValueObservation] = []
        private weak var layer: AVCaptureVideoPreviewLayer?

        func follow(_ coordinator: AVCaptureDevice.RotationCoordinator, layer: AVCaptureVideoPreviewLayer, worker: PhotoCameraWorker) {
            self.coordinator = coordinator
            self.layer = layer
            // Both change on the main thread.
            observations = [
                coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] coordinator, _ in
                    let angle = coordinator.videoRotationAngleForHorizonLevelPreview
                    MainActor.assumeIsolated { self?.turnPreview(to: angle) }
                },
                coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) { coordinator, _ in
                    worker.setCaptureRotation(coordinator.videoRotationAngleForHorizonLevelCapture)
                },
            ]
        }

        private func turnPreview(to angle: Double) {
            guard let connection = layer?.connection, connection.isVideoRotationAngleSupported(angle) else { return }
            connection.videoRotationAngle = angle
        }
    }
}
