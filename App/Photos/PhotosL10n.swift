import Foundation
import ScanCore

/// The copy of «Модель із фото» (App/Photos). Source `en`, `uk` in the String Catalog table `Photos`
/// (App/Photos/Photos.xcstrings).
///
/// Add a string here, to `all` and to the catalog: PhotosStringsTests fail otherwise.
enum PhotosL10n {
    /// Each resource names the table literally, so Xcode's string extraction files it here too.
    static let table = "Photos"

    // Entry and name
    static var fromPhotos: LocalizedStringResource { LocalizedStringResource("Model from photos", table: "Photos") }
    static var addModel: LocalizedStringResource { LocalizedStringResource("Add a model", table: "Photos") }
    /// A new scan is called «Фото 24 груд., 14:32».
    static var namePrefix: LocalizedStringResource { LocalizedStringResource("Photos", table: "Photos") }
    static var title: LocalizedStringResource { LocalizedStringResource("3D from photos", table: "Photos") }

    // A device that can't
    static var unsupportedTitle: LocalizedStringResource {
        LocalizedStringResource("This device can't turn photos into a model", table: "Photos")
    }
    static var unsupportedMessage: LocalizedStringResource {
        LocalizedStringResource("The photos are processed on the device itself, and iOS offers that only on some models with LiDAR. You can still import, view, edit and export models here.", table: "Photos")
    }

    // What the photos show
    static var subject: LocalizedStringResource { LocalizedStringResource("What is in the photos?", table: "Photos") }
    static var object: LocalizedStringResource { LocalizedStringResource("Object", table: "Photos") }
    static var place: LocalizedStringResource { LocalizedStringResource("Place", table: "Photos") }
    static var objectDetail: LocalizedStringResource {
        LocalizedStringResource("One thing, photographed all round. The background is removed.", table: "Photos")
    }
    static var placeDetail: LocalizedStringResource {
        LocalizedStringResource("A facade, a room, a plot of land. Everything in the photos is kept, the sky too: crop it afterwards.", table: "Photos")
    }

    // Picking
    static var choose: LocalizedStringResource { LocalizedStringResource("Choose photos", table: "Photos") }
    static var addMore: LocalizedStringResource { LocalizedStringResource("Add more photos", table: "Photos") }
    static var fromFiles: LocalizedStringResource { LocalizedStringResource("From Files", table: "Photos") }
    static func count(_ count: Int) -> LocalizedStringResource {
        LocalizedStringResource("\(count) photos", table: "Photos")
    }
    static var removeAll: LocalizedStringResource { LocalizedStringResource("Remove all", table: "Photos") }
    static var reading: LocalizedStringResource { LocalizedStringResource("Reading the photos", table: "Photos") }
    static func tooFew(_ missing: Int) -> LocalizedStringResource {
        LocalizedStringResource("Add \(missing) more photos to start", table: "Photos")
    }
    static var few: LocalizedStringResource {
        LocalizedStringResource("Enough to start. 20 or more give a better model.", table: "Photos")
    }
    static var good: LocalizedStringResource { LocalizedStringResource("Enough photos for a model", table: "Photos") }
    static func skipped(_ count: Int) -> LocalizedStringResource {
        LocalizedStringResource("\(count) photos skipped: picked twice or impossible to read", table: "Photos")
    }
    static func overLimit(_ limit: Int) -> LocalizedStringResource {
        LocalizedStringResource("This device takes up to \(limit) photos: the rest were left out", table: "Photos")
    }
    static var create: LocalizedStringResource { LocalizedStringResource("Create model", table: "Photos") }
    static var privacy: LocalizedStringResource {
        LocalizedStringResource("Any camera or drone will do. The photos stay on the device.", table: "Photos")
    }
    static var failedTitle: LocalizedStringResource {
        LocalizedStringResource("Couldn't create the model", table: "Photos")
    }
    static var failedMessage: LocalizedStringResource {
        LocalizedStringResource("Check free space and try again. The photos you picked are untouched.", table: "Photos")
    }

    // Tips
    static var tips: LocalizedStringResource { LocalizedStringResource("How to take the photos", table: "Photos") }
    static var tipOverlap: LocalizedStringResource {
        LocalizedStringResource("Each photo repeats about two thirds of the one before.", table: "Photos")
    }
    static var tipAround: LocalizedStringResource {
        LocalizedStringResource("Walk round an object at two or three heights; walk along a building.", table: "Photos")
    }
    static var tipLight: LocalizedStringResource {
        LocalizedStringResource("Even light, no flash. Glass, mirrors and plain white walls come out badly.", table: "Photos")
    }
    static var tipSize: LocalizedStringResource {
        LocalizedStringResource("Measure one distance with a tape: photos alone give no size, you set it afterwards.", table: "Photos")
    }

    /// Every resource above, functions with sample arguments: the tests walk this list.
    static var all: [LocalizedStringResource] {
        [
            fromPhotos, addModel, namePrefix, title, unsupportedTitle, unsupportedMessage, subject, object, place,
            objectDetail, placeDetail, choose, addMore, fromFiles, count(42), removeAll, reading, tooFew(3), few,
            good, skipped(2), overLimit(200), create, privacy, failedTitle, failedMessage, tips, tipOverlap,
            tipAround, tipLight, tipSize,
        ]
    }
}

extension PhotosL10n {
    static func title(of subject: PhotoSubject) -> LocalizedStringResource {
        switch subject {
        case .object: object
        case .place: place
        }
    }

    static func detail(of subject: PhotoSubject) -> LocalizedStringResource {
        switch subject {
        case .object: objectDetail
        case .place: placeDetail
        }
    }

    /// Whether the photos are enough; nothing before the first one.
    static func readiness(_ readiness: PhotoSet.Readiness) -> LocalizedStringResource? {
        switch readiness {
        case .empty: nil
        case .tooFew(let missing): tooFew(missing)
        case .few: few
        case .good: good
        }
    }

    struct TipRow: Identifiable {
        let systemImage: String
        let text: LocalizedStringResource

        var id: String { systemImage }
    }

    static var tipRows: [TipRow] {
        [
            TipRow(systemImage: "square.on.square", text: tipOverlap),
            TipRow(systemImage: "arrow.triangle.2.circlepath.camera", text: tipAround),
            TipRow(systemImage: "sun.max", text: tipLight),
            TipRow(systemImage: "ruler", text: tipSize),
        ]
    }
}
