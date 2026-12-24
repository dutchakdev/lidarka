import Foundation

/// What a set of photos shows: it decides what the reconstruction keeps.
public enum PhotoSubject: String, Codable, Sendable, CaseIterable {
    /// One thing, photographed all round: the background is masked out.
    case object
    /// A facade, a room, a plot of land: everything in the photos is kept.
    case place
}

/// The rules for a model from photos (photogrammetry), apart from the system so they are tested on
/// Linux: how many photos, which files, and what they are called in the bundle.
public enum PhotoSet {
    /// Fewer photos rarely overlap enough to be put together.
    public static let minimumCount = 10
    /// From here a model of a simple thing usually comes out whole.
    public static let recommendedCount = 20

    /// Whether `count` photos are worth starting with.
    public enum Readiness: Equatable, Sendable {
        case empty
        /// This many more are needed to start.
        case tooFew(missing: Int)
        /// It starts, but more photos would make a better model.
        case few
        case good
    }

    public static func readiness(count: Int) -> Readiness {
        switch count {
        case ..<1: .empty
        case ..<minimumCount: .tooFew(missing: minimumCount - count)
        case ..<recommendedCount: .few
        default: .good
        }
    }

    /// File types `PhotogrammetrySession` reads from a folder, by name. It refuses every other one
    /// (`invalidImages`; checked on macOS 27.2 with the same photos as HEIC, HEIF, JPEG, PNG, TIFF, DNG).
    public static let readableExtensions: Set<String> = ["heic", "jpg", "jpeg", "png"]
    /// HEIC under another name (Android phones, Sony cameras): renamed on the way in.
    public static let renamedExtensions: Set<String> = ["heif", "hif"]
    /// Types the system can decode, ProRAW and a camera's TIFF: saved as JPEG on the way in.
    public static let convertedExtensions: Set<String> = ["tif", "tiff", "dng"]

    public static func accepts(fileExtension: String) -> Bool {
        let type = fileExtension.lowercased()
        return readableExtensions.contains(type) || renamedExtensions.contains(type) || convertedExtensions.contains(type)
    }

    public static func needsConversion(fileExtension: String) -> Bool {
        convertedExtensions.contains(fileExtension.lowercased())
    }

    /// The photo's name in `capture/images`: `photo-0001.heic`. The person's own file names stay out
    /// of the bundle; the order they were picked in is kept.
    public static func fileName(index: Int, fileExtension: String) -> String {
        let number = String(max(index, 0) + 1)
        var type = fileExtension.lowercased()
        if convertedExtensions.contains(type) { type = "jpg" }
        if renamedExtensions.contains(type) { type = "heic" }
        return "photo-" + String(repeating: "0", count: max(0, 4 - number.count)) + number + "." + type
    }

    /// The scan the photos become: queued for processing at once.
    public static func manifest(
        name: String, subject: PhotoSubject, count: Int, device: CaptureDevice, now: Date = Date()
    ) -> ScanManifest {
        ScanManifest(
            name: name, createdAt: now, mode: .photos, device: device, status: .processing,
            capture: CaptureStats(frames: count, passes: 1), photoSubject: subject)
    }
}
