#if DEBUG || LIDARKA_INTERNAL
import ScanCore
import SwiftUI

/// The photo camera's stand-in (docs/dev/screenshots.md, the `camera` route): a rendered table for the
/// live picture, and a person who has just stepped past the last taken slot. It takes no photos.
@MainActor
final class FixturePhotoCamera: PhotoCameraDriving {
    static let environment = PhotoCameraEnvironment(
        camera: CameraPermission(status: { .authorized }, request: { true }),
        makeDriver: { FixturePhotoCamera() }, monitorsDevice: false, announce: { _, _ in }, startsAtLastPhoto: true)

    let lenses = [
        PhotoLens(zoom: 0.5, hasDepth: false), PhotoLens(zoom: 1, hasDepth: true), PhotoLens(zoom: 2, hasDepth: true),
        PhotoLens(zoom: 4, hasDepth: false),
    ]

    func use(_ lens: PhotoLens) async -> PhotoLens { lens }

    func start(_ subject: PhotoSubject, lens: PhotoLens?) async throws -> AsyncStream<PhotoReading> {
        let step = PhotoGuide.levels[0].step
        return AsyncStream { stream in
            let task = Task {
                stream.yield(PhotoReading(heading: 90, tilt: 12))
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    stream.yield(PhotoReading(heading: 90 + 0.45 * step, tilt: 12))
                }
            }
            stream.onTermination = { _ in task.cancel() }
        }
    }

    func stop() {}
    func takePhoto(to url: URL) async throws -> Bool { throw PhotoCameraFailure.noPhoto }
    func compare(with photo: URL) {}

    /// Rendered once: a Debug build takes a second over it.
    private static let picture: CGImage? = {
        let view = FixtureRenderer.View(yaw: 12 * 29, pitch: 20, height: 0.5, width: 0.62)
        return ImageCoding.cgImage(FixtureRenderer.render(FixtureObject.gardenTable.parts(), view: view, style: .shaded))
    }()

    func preview() -> AnyView {
        AnyView(ZStack {
            if let picture = Self.picture {
                Image(decorative: picture, scale: 1).resizable().scaledToFill()
            }
        }.frame(minWidth: 0, minHeight: 0).clipped())
    }
}
#endif
