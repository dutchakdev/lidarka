import Foundation
import ScanCore
import SwiftUI

/// The photo camera and the phone's motion sensors: `PhotoCameraSession` on a device, a fake in tests and
/// in the screenshot mode. What to do with the readings is `PhotoGuide`'s.
@MainActor
protocol PhotoCameraDriving: AnyObject {
    /// The phone's cameras, widest first; the choice is offered when there are several.
    var lenses: [PhotoLens] { get }
    /// Starts the camera; the readings come several times a second until `stop()`. Works again after it.
    func start(_ subject: PhotoSubject, lens: PhotoLens?) async throws -> AsyncStream<PhotoReading>
    /// Changes the camera while it runs; a photo being taken comes out first. The one in use afterwards: the
    /// old one, when the new one doesn't work.
    func use(_ lens: PhotoLens) async -> PhotoLens
    func stop()
    /// Takes a photo and writes it to `url` (HEIC). True when it carries the distances LiDAR measured.
    func takePhoto(to url: URL) async throws -> Bool
    /// The photo the overlap is measured against after a break; a new photo replaces it by itself.
    func compare(with photo: URL)
    /// The live picture, all of the frame.
    func preview() -> AnyView
}

enum PhotoCameraFailure: Error, Equatable {
    /// No back camera, or it can't take photos.
    case unavailable
    /// The system gave no photo.
    case noPhoto
}

/// What the photo camera needs from the device; `shared` on a phone, fixed values in tests.
struct PhotoCameraEnvironment {
    var camera: CameraPermission
    /// nil where there is no camera (the Simulator).
    var makeDriver: @MainActor () -> (any PhotoCameraDriving)?
    /// Watch heat, battery, storage and calls (off in tests).
    var monitorsDevice: Bool
    var announce: @MainActor (String, Bool) -> Void
    /// The person stands where the last photo was taken (the screenshot mode): no press marks the spot.
    var startsAtLastPhoto = false

    @MainActor static let shared = PhotoCameraEnvironment(
        camera: .live,
        makeDriver: { PhotoCameraSession() },
        monitorsDevice: true,
        announce: { text, isImportant in CaptureAnnouncer.post(text, isImportant: isImportant) })
}
