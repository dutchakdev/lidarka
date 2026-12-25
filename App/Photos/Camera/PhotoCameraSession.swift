import AVFoundation
import CoreMotion
import FusionCore
import ImageIO
import LidarkaAI
import os
import ScanCore
import SwiftUI
import UIKit
import VideoToolbox

/// The back cameras with LiDAR's distances and the motion sensors (`PhotoCameraDriving`).
///
/// The LiDAR camera shoots with the main lens and puts a depth map into every HEIC: from it
/// `PhotogrammetrySession` learns the real size. The other lenses, and a phone without LiDAR, take the same
/// photos without distances. The settings stay as even as they can from photo to photo, as Apple asks: the
/// lens is the person's choice, there is no flash, and the white balance is the first photo's.
@MainActor
final class PhotoCameraSession: PhotoCameraDriving {
    private let sources: [PhotoCameraSource]
    private let worker: PhotoCameraWorker
    private var current: PhotoCameraSource
    /// Counts the choices: only the last one's answer counts.
    private var choices = 0

    /// nil without a back camera.
    init?() {
        sources = PhotoCameraSource.all()
        guard let first = sources.first(where: { $0.lens.zoom == 1 }) ?? sources.first else { return nil }
        current = first
        worker = PhotoCameraWorker(source: first)
        Log.capture.notice("photo_lenses", "", Dictionary(uniqueKeysWithValues: sources.map {
            ("x\($0.lens.zoom)", .string("\($0.device.deviceType.rawValue)\($0.lens.hasDepth ? " depth" : "")\($0.isNative ? "" : " digital")"))
        }))
    }

    var lenses: [PhotoLens] { sources.map(\.lens) }

    func start(_ subject: PhotoSubject, lens: PhotoLens?) async throws -> AsyncStream<PhotoReading> {
        if let lens { choose(lens) }
        // Queued before anything is awaited, so a `stop()` that follows comes after it.
        let readings = worker.readings(of: subject)
        let source = current
        try await withCheckedThrowingContinuation { worker.start(source, $0) }
        return readings
    }

    func use(_ lens: PhotoLens) async -> PhotoLens {
        choose(lens)
        choices += 1
        let choice = choices, asked = current
        let used = await withCheckedContinuation { worker.use(asked, $0) }
        // Unless the person chose again meanwhile.
        if choice == choices { current = used }
        return used.lens
    }

    private func choose(_ lens: PhotoLens) {
        current = sources.first { $0.lens == lens } ?? current
    }

    func stop() { worker.stop() }
    func takePhoto(to url: URL) async throws -> Bool { try await worker.takePhoto(to: url) }
    func compare(with photo: URL) { worker.compare(with: photo) }
    func preview() -> AnyView {
        AnyView(PhotoCameraPreview(worker: worker).accessibilityHidden(true))
    }
}

/// A choice of the row and what takes its photos.
private struct PhotoCameraSource: @unchecked Sendable {
    let lens: PhotoLens
    let device: AVCaptureDevice
    /// The device's own zoom: 1, or 2 for the middle of the main sensor.
    let factor: CGFloat
    /// The sensor has the pixels for it.
    var isNative = true

    static func all() -> [PhotoCameraSource] {
        func camera(_ type: AVCaptureDevice.DeviceType) -> AVCaptureDevice? {
            AVCaptureDevice.default(type, for: .video, position: .back)
        }
        let lidar = camera(.builtInLiDARDepthCamera), wide = camera(.builtInWideAngleCamera)
        var sources: [PhotoCameraSource] = []
        if let main = lidar ?? wide {
            sources.append(PhotoCameraSource(lens: PhotoLens(zoom: 1, hasDepth: lidar != nil), device: main, factor: 1))
        }
        if let lidar, let format = format(of: lidar, zoom: 2, withDepth: true) {
            sources.append(PhotoCameraSource(
                lens: PhotoLens(zoom: 2, hasDepth: true), device: lidar, factor: 2, isNative: isNative(2, in: format)))
        } else if let wide, let format = format(of: wide, zoom: 2, withDepth: false), isNative(2, in: format) {
            sources.append(PhotoCameraSource(lens: PhotoLens(zoom: 2, hasDepth: false), device: wide, factor: 2))
        }
        // The joint camera knows where its lenses stand to each other.
        if let joint = camera(.builtInTripleCamera) ?? camera(.builtInDualWideCamera) ?? camera(.builtInDualCamera),
           let main = joint.constituentDevices.firstIndex(where: { $0.deviceType == .builtInWideAngleCamera }) {
            let zooms = PhotoLens.zooms(switchingAt: joint.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue), main: main)
            for (device, zoom) in zip(joint.constituentDevices, zooms) where !sources.contains(where: { $0.lens.zoom == zoom }) {
                sources.append(PhotoCameraSource(lens: PhotoLens(zoom: zoom, hasDepth: false), device: device, factor: 1))
            }
        }
        return sources.sorted { $0.lens.zoom < $1.lens.zoom }
    }

    /// Larger photos take longer and come without depth; the reconstruction on the device is `.reduced`.
    private static let largestPhoto = 4_100

    /// The 4:3 format with the largest photos at a zoom, with depth when it is asked for.
    static func format(of device: AVCaptureDevice, zoom: CGFloat, withDepth: Bool) -> AVCaptureDevice.Format? {
        device.formats
            .filter { format in
                let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return Int(size.width) * 3 == Int(size.height) * 4
                    && CMFormatDescriptionGetMediaSubType(format.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                    && suits(format, zoom: zoom, withDepth: withDepth)
            }
            .max { a, b in
                func rank(_ format: AVCaptureDevice.Format) -> (Int, Int32) {
                    (isNative(zoom, in: format) ? 1 : 0, photoSize(of: format)?.width ?? 0)
                }
                return rank(a) < rank(b)
            }
    }

    static func suits(_ format: AVCaptureDevice.Format, zoom: CGFloat, withDepth: Bool) -> Bool {
        guard zoom <= format.videoMaxZoomFactor else { return false }
        return !withDepth || !format.supportedDepthDataFormats.isEmpty
            && (zoom == 1 || format.supportedVideoZoomRangesForDepthDataDelivery.contains { $0.contains(zoom) })
    }

    static func isNative(_ zoom: CGFloat, in format: AVCaptureDevice.Format) -> Bool {
        zoom == 1 || format.secondaryNativeResolutionZoomFactors.contains { abs($0 - zoom) < 0.05 }
    }

    static func photoSize(of format: AVCaptureDevice.Format) -> CMVideoDimensions? {
        format.supportedMaxPhotoDimensions.filter { $0.width <= largestPhoto }.max { $0.width < $1.width }
    }
}

/// Everything that touches the capture session runs on `queue`; frames are looked at on `frames`, so a slow
/// look never holds up the shutter. What both need is behind `shared`.
private final class PhotoCameraWorker: NSObject, @unchecked Sendable {
    private static let readingInterval = 1.0 / 20
    private static let overlapInterval = 0.2
    /// Vision takes some 50 ms to find the thing: three times a second keep up with a hand and leave the phone cool.
    private static let framingInterval = 0.35
    /// A hand moves less than a pixel or two in this time; in a dim room the light is made up by gain.
    private static let longestExposure = CMTime(value: 1, timescale: 100)
    /// The lens position is 0 at the shortest distance it can focus at.
    private static let nearestFocus: Float = 0.08
    /// The focus follows the thing when it moves by this much of the picture.
    private static let focusStep = 0.12
    /// A photo that isn't there after so many seconds isn't coming (the session stopped under it).
    private static let longestShot = 10.0

    private struct Shared {
        var continuation: AsyncStream<PhotoReading>.Continuation?
        /// The frame now and the frame at the last photo, both as the sensor sees them.
        var frame: LumaGrid?
        var last: LumaGrid?
        var overlap: Double?
        var isPlain = false
        /// The first frame of another lens stands for the last photo: its picture has another scale.
        var needsLast = false
        var framing: PhotoFraming?
        var subject = PhotoSubject.object
        /// How the sensor's picture is turned to be upright.
        var turn = KeyframeOrientation.right
        /// Counts the changes of the lens: what was seen through the one before doesn't count.
        var generation = 0
        /// The camera in use has changed: the preview has a new connection, turned as the sensor is.
        var changed: (@MainActor @Sendable (AVCaptureDevice) -> Void)?
    }

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.dutchakdev.lidarka.photo-camera", qos: .userInitiated)
    private let frames = DispatchQueue(label: "com.dutchakdev.lidarka.photo-camera.frames", qos: .utility)
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let motion = CMMotionManager()
    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    /// What the session is set to, and the choice that waits for a photo to come out.
    private var source: PhotoCameraSource
    private var configured: PhotoLens?
    private var waiting: (source: PhotoCameraSource, done: CheckedContinuation<PhotoCameraSource, Never>)?
    private var focus = SIMD2(0.5, 0.5)
    private var isWanted = false
    private var isShooting = false
    /// How the phone is held; it can be known before there is a connection to tell.
    private var rotation: Double?
    /// Photos being taken: `AVCapturePhotoOutput` doesn't keep its delegate.
    private var shots: [Int64: PhotoShot] = [:]
    private var restart: (any NSObjectProtocol)?
    /// On `frames`.
    private var lastLooked = 0.0
    private let segmenter = ObjectSegmenter(options: .init(people: false, maxSide: 512))

    private var device: AVCaptureDevice { source.device }

    init(source: PhotoCameraSource) {
        self.source = source
    }

    // MARK: Running

    func readings(of subject: PhotoSubject) -> AsyncStream<PhotoReading> {
        let (stream, continuation) = AsyncStream.makeStream(of: PhotoReading.self, bufferingPolicy: .bufferingNewest(1))
        shared.withLock {
            $0.continuation?.finish()
            $0.continuation = continuation
            $0.subject = subject
            $0.overlap = nil
            $0.framing = nil
        }
        return stream
    }

    func start(_ source: PhotoCameraSource, _ done: CheckedContinuation<Void, any Error>) {
        queue.async { [self] in
            do {
                waiting?.done.resume(returning: source)
                waiting = nil
                try configure(source)
                lensChanged()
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

    /// `done` gets the camera in use afterwards: the one before, when the new one doesn't work.
    func use(_ source: PhotoCameraSource, _ done: CheckedContinuation<PhotoCameraSource, Never>) {
        queue.async { [self] in
            waiting?.done.resume(returning: self.source)
            waiting = (source, done)
            // A photo being taken comes out first.
            if !isShooting { changeLens() }
        }
    }

    /// Called at once with the camera in use, and after every change of it.
    func onChange(_ action: @escaping @MainActor @Sendable (AVCaptureDevice) -> Void) {
        shared.withLock { $0.changed = action }
        queue.async { [self] in lensChanged() }
    }

    /// On `queue`.
    private func lensChanged() {
        let (device, changed) = (source.device, shared.withLock { $0.changed })
        DispatchQueue.main.async { changed?(device) }
    }

    /// On `queue`.
    private func changeLens() {
        guard let (next, done) = waiting else { return }
        waiting = nil
        defer { done.resume(returning: source) }
        guard next.lens != configured else { return }
        let before = source
        do {
            try configure(next)
        } catch {
            Log.capture.error("photo_lens_failed", error: error)
            do {
                // The camera that worked goes on.
                try configure(before)
            } catch {
                // Without it the readings end, and the screen offers to try again.
                shared.withLock { $0.continuation }?.finish()
                return
            }
        }
        lensChanged()
        shared.withLock {
            $0.generation += 1
            $0.framing = nil
            $0.overlap = nil
            $0.needsLast = $0.last != nil
        }
    }

    private func configure(_ next: PhotoCameraSource) throws {
        guard next.lens != configured else { return }
        configured = nil
        let isNew = try connect(next.device)
        source = next
        // The preset's format is the device's only once that is committed: its photo sizes and depth
        // formats are asked after.
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        let withDepth = next.lens.hasDepth
        let suits = PhotoCameraSource.suits(device.activeFormat, zoom: next.factor, withDepth: withDepth)
            && PhotoCameraSource.isNative(next.factor, in: device.activeFormat) == next.isNative
        if !suits, let format = PhotoCameraSource.format(of: device, zoom: next.factor, withDepth: withDepth) {
            device.activeFormat = format
        }
        // The zoom first: with depth on, one the format can't give depth at is an exception.
        photoOutput.isDepthDataDeliveryEnabled = false
        device.videoZoomFactor = min(next.factor, device.activeFormat.videoMaxZoomFactor)
        if withDepth, photoOutput.isDepthDataDeliverySupported {
            if let depth = Self.distances(of: device.activeFormat) { device.activeDepthDataFormat = depth }
            photoOutput.isDepthDataDeliveryEnabled = true
        }
        // The same camera at another zoom keeps the balance of the set's first photo.
        if isNew, device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
        look(at: SIMD2(0.5, 0.5))
        let format = device.activeFormat
        device.activeMaxExposureDuration = min(max(Self.longestExposure, format.minExposureDuration), format.maxExposureDuration)
        photoOutput.maxPhotoQualityPrioritization = .balanced
        if let size = PhotoCameraSource.photoSize(of: format) { photoOutput.maxPhotoDimensions = size }
        if restart == nil {
            restart = NotificationCenter.default.addObserver(
                forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
            ) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
                Log.capture.error("photo_camera_runtime", error: error ?? PhotoCameraFailure.unavailable)
                self?.recover(from: error?.code)
            }
        }
        rotate()
        configured = next.lens
        Log.capture.notice("photo_camera", "", [
            "device": .string(device.deviceType.rawValue), "zoom": .double(next.lens.zoom),
            "native": .bool(PhotoCameraSource.isNative(next.factor, in: format)),
            "depth": .bool(photoOutput.isDepthDataDeliveryEnabled), "width": .int(Int(photoOutput.maxPhotoDimensions.width)),
        ])
    }

    /// True when the camera wasn't the session's before.
    private func connect(_ device: AVCaptureDevice) throws -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // A second try after a failed one finds the parts already in place.
        let inputs = session.inputs.compactMap { $0 as? AVCaptureDeviceInput }
        let isNew = !inputs.contains { $0.device == device }
        if isNew {
            let input = try AVCaptureDeviceInput(device: device)
            inputs.forEach(session.removeInput)
            guard session.canAddInput(input) else {
                inputs.forEach { if session.canAddInput($0) { session.addInput($0) } }
                throw PhotoCameraFailure.unavailable
            }
            session.addInput(input)
            // A format chosen by hand for another camera turned the preset off.
            session.sessionPreset = .photo
        }
        if !session.outputs.contains(photoOutput) {
            guard session.canAddOutput(photoOutput) else { throw PhotoCameraFailure.unavailable }
            session.addOutput(photoOutput)
        }
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        videoOutput.setSampleBufferDelegate(self, queue: frames)
        if !session.outputs.contains(videoOutput), session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        return isNew
    }

    /// Focus and exposure for a point of the sensor's picture. The device must be locked.
    private func look(at point: SIMD2<Double>) {
        focus = point
        let point = CGPoint(x: point.x, y: point.y)
        if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = point }
        if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = point }
        if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
    }

    /// The thing, not what is behind it: a small one in front of a room is easily focused past.
    private func follow(_ point: SIMD2<Double>, _ generation: Int) {
        queue.async { [self] in
            let step = point - focus
            guard session.isRunning, shared.withLock({ $0.generation == generation }), !isShooting, max(abs(step.x), abs(step.y)) > Self.focusStep,
                  (try? device.lockForConfiguration()) != nil
            else { return }
            look(at: point)
            device.unlockForConfiguration()
        }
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
        var view = shared.withLock { (overlap: $0.overlap, isPlain: $0.isPlain, framing: $0.framing) }
        view.framing?.isNearest = device.lensPosition < Self.nearestFocus
        let reading = PhotoReading(
            heading: aim.heading, tilt: aim.tilt,
            turnRate: (turn.x * turn.x + turn.y * turn.y + turn.z * turn.z).squareRoot() * 180 / .pi,
            shake: (push.x * push.x + push.y * push.y + push.z * push.z).squareRoot(),
            isSharp: !device.isAdjustingFocus && !device.isAdjustingExposure,
            isDark: PhotoLight.isDark(
                aperture: Double(device.lensAperture), duration: device.exposureDuration.seconds, iso: Double(device.iso)),
            overlap: view.overlap, isPlain: view.isPlain, framing: view.framing,
            isReady: session.isRunning && !session.isInterrupted && !isShooting)
        shared.withLock { $0.continuation }?.yield(reading)
    }

    func compare(with photo: URL) {
        frames.async { [self] in
            let grid = Self.grid(of: photo)
            shared.withLock {
                $0.last = grid
                $0.overlap = nil
                $0.needsLast = false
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
                let thing = shared.withLock { $0.framing?.size }
                let shot = PhotoShot(url: url, thing: thing) { [weak self] result in
                    guard let self else { return done.resume(with: result) }
                    queue.async {
                        self.shots[id] = nil
                        self.isShooting = false
                        defer { self.changeLens() }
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
        guard let rotation else { return }
        let turn: KeyframeOrientation = switch Int(rotation.rounded()) {
        case 90: .right
        case 180: .down
        case 270: .left
        default: .up
        }
        shared.withLock { $0.turn = turn }
        guard let connection = photoOutput.connection(with: .video),
              connection.isVideoRotationAngleSupported(rotation)
        else { return }
        connection.videoRotationAngle = rotation
    }
}

extension PhotoCameraWorker: AVCaptureVideoDataOutputSampleBufferDelegate {
    /// On `frames`: a few looks a second. For a thing where it is in the picture, for a place how much of the
    /// last photo is still in view.
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let subject = shared.withLock { $0.subject }
        guard abs(time - lastLooked) >= (subject == .object ? Self.framingInterval : Self.overlapInterval),
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }
        lastLooked = time
        switch subject {
        case .object: autoreleasepool { frameThing(in: buffer) }
        case .place: measureOverlap(in: buffer)
        }
    }

    private func frameThing(in buffer: CVImageBuffer) {
        let (turn, generation) = shared.withLock { ($0.turn, $0.generation) }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
        guard let image, let mask = try? segmenter.segment(image, orientation: turn, maskWidth: 128, maskHeight: 96).mask else { return }
        let thing = ObjectFraming(mask)
        shared.withLock {
            guard $0.generation == generation else { return }
            $0.framing = thing.map { PhotoFraming(offset: $0.offset, size: max($0.size.x, $0.size.y)) }
        }
        if let thing { follow(thing.centroid, generation) }
    }

    private func measureOverlap(in buffer: CVImageBuffer) {
        guard let grid = Self.grid(of: buffer) else { return }
        let isPlain = grid.isPlain
        let last = shared.withLock {
            $0.isPlain = isPlain
            $0.frame = grid
            if $0.needsLast {
                $0.needsLast = false
                $0.last = grid
            }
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
    /// The thing's share of the frame at the press, for the log.
    private let thing: Double?
    private let state: OSAllocatedUnfairLock<State>

    /// `done` is called once.
    init(url: URL, thing: Double?, done: @escaping @Sendable (Result<Bool, any Error>) -> Void) {
        self.url = url
        self.thing = thing
        state = OSAllocatedUnfairLock(initialState: State(done: done))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        // Given up: the one who asked has gone, and its file with it.
        guard state.withLock({ $0.done != nil }) else { return }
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
            // Given up while it was being written: nobody else will take the file away.
            if state.withLock({ $0.done == nil }) { try? FileManager.default.removeItem(at: url) }
            log(photo, hasDepth: hasDepth)
            return hasDepth
        }
        state.withLock { $0.result = result }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?
    ) {
        finish(orElse: error)
    }

    /// What decides how sharp a photo is: the exposure the camera settled on, not the one asked for.
    private func log(_ photo: AVCapturePhoto, hasDepth: Bool) {
        let exif = photo.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        var fields: Log.Fields = ["depth": .bool(hasDepth)]
        if let exposure = exif[kCGImagePropertyExifExposureTime as String] as? Double {
            fields["exposure_ms"] = .double((exposure * 10_000).rounded() / 10)
        }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [Int])?.first { fields["iso"] = .int(iso) }
        if let thing { fields["thing"] = .double((thing * 100).rounded() / 100) }
        Log.capture.info("photo_shot", "", fields)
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
        let rotation = context.coordinator, layer = view.previewLayer
        worker.onChange { [weak rotation, weak layer, weak worker] device in
            guard let layer, let worker else { return }
            rotation?.follow(device, layer: layer, worker: worker)
        }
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

        /// Another lens is another device: the angles are asked anew.
        func follow(_ device: AVCaptureDevice, layer: AVCaptureVideoPreviewLayer, worker: PhotoCameraWorker) {
            if let coordinator, coordinator.device == device { return turnPreview(to: coordinator.videoRotationAngleForHorizonLevelPreview) }
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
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
