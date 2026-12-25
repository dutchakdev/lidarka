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
    static var fromLibrary: LocalizedStringResource { LocalizedStringResource("From the library", table: "Photos") }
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

    // The camera
    static var takePhotos: LocalizedStringResource { LocalizedStringResource("Take photos", table: "Photos") }
    static var takeMore: LocalizedStringResource { LocalizedStringResource("Take more photos", table: "Photos") }
    static var takeDetail: LocalizedStringResource {
        LocalizedStringResource("The camera shows where to take each photo from and shoots by itself.", table: "Photos")
    }
    static var done: LocalizedStringResource { LocalizedStringResource("Done", table: "Photos") }
    static func level(_ number: Int, of count: Int) -> LocalizedStringResource {
        LocalizedStringResource("Height \(number) of \(count)", table: "Photos")
    }
    static func photo(_ number: Int) -> LocalizedStringResource { LocalizedStringResource("Photo \(number)", table: "Photos") }
    static func emptySlot(_ number: Int) -> LocalizedStringResource {
        LocalizedStringResource("Empty slot \(number)", table: "Photos")
    }
    static var shotFailed: LocalizedStringResource {
        LocalizedStringResource("The photo wasn't saved, take it again", table: "Photos")
    }
    static var hintStartObject: LocalizedStringResource {
        LocalizedStringResource("Fit it in the frame and press the button", table: "Photos")
    }
    static var hintStartPlace: LocalizedStringResource {
        LocalizedStringResource("Start at one edge and press the button", table: "Photos")
    }
    static var hintAnchor: LocalizedStringResource {
        LocalizedStringResource("Line up with the photo and press the button", table: "Photos")
    }
    static var hintTooDark: LocalizedStringResource { LocalizedStringResource("Too dark: add light", table: "Photos") }
    static var hintTooFast: LocalizedStringResource { LocalizedStringResource("Slower", table: "Photos") }
    static var hintHigher: LocalizedStringResource {
        LocalizedStringResource("Raise the camera and tilt it down", table: "Photos")
    }
    static var hintLower: LocalizedStringResource { LocalizedStringResource("Lower the camera", table: "Photos") }
    static var hintRight: LocalizedStringResource { LocalizedStringResource("Step to the right", table: "Photos") }
    static var hintLeft: LocalizedStringResource { LocalizedStringResource("Step to the left", table: "Photos") }
    static var hintAim: LocalizedStringResource {
        LocalizedStringResource("Keep the thing in the middle", table: "Photos")
    }
    static var hintCloser: LocalizedStringResource { LocalizedStringResource("Come closer", table: "Photos") }
    static var hintFarther: LocalizedStringResource { LocalizedStringResource("Step back a little", table: "Photos") }
    static var hintHold: LocalizedStringResource { LocalizedStringResource("Hold still", table: "Photos") }
    static var hintShoot: LocalizedStringResource { LocalizedStringResource("Good spot: take the photo", table: "Photos") }
    static var hintMoveOn: LocalizedStringResource {
        LocalizedStringResource("Move a little further along", table: "Photos")
    }
    static var hintGoBack: LocalizedStringResource {
        LocalizedStringResource("Too far: back to the last photo", table: "Photos")
    }
    static var hintTooPlain: LocalizedStringResource {
        LocalizedStringResource("Few details: step aside and shoot", table: "Photos")
    }
    static var hintComplete: LocalizedStringResource {
        LocalizedStringResource("Taken from every side. Press “Done”", table: "Photos")
    }
    static var hintFull: LocalizedStringResource {
        LocalizedStringResource("This device takes no more photos", table: "Photos")
    }
    /// `zoom`: "0.5", as the button shows it.
    static func lens(_ zoom: String) -> LocalizedStringResource { LocalizedStringResource("Camera \(zoom)×", table: "Photos") }
    static var lensLosesSize: LocalizedStringResource {
        LocalizedStringResource("This camera doesn't measure the size", table: "Photos")
    }
    static var retake: LocalizedStringResource { LocalizedStringResource("Delete and retake", table: "Photos") }
    static var keepPhoto: LocalizedStringResource { LocalizedStringResource("Keep the photo", table: "Photos") }
    static var keepTitle: LocalizedStringResource { LocalizedStringResource("Keep the photos for later?", table: "Photos") }
    static var keepMessage: LocalizedStringResource {
        LocalizedStringResource("They stay on this device and wait in “3D from photos”.", table: "Photos")
    }
    static var keepLater: LocalizedStringResource { LocalizedStringResource("Keep", table: "Photos") }
    static var deletePhotos: LocalizedStringResource { LocalizedStringResource("Delete the photos", table: "Photos") }
    static var cameraTipAroundTitle: LocalizedStringResource { LocalizedStringResource("Walk round it", table: "Photos") }
    static var cameraTipAroundMessage: LocalizedStringResource {
        LocalizedStringResource("Keep the thing in the middle of the frame and walk to your right. Don't turn the thing itself: every slot is a place you stand at.", table: "Photos")
    }
    static var cameraTipHeightsTitle: LocalizedStringResource { LocalizedStringResource("Three heights", table: "Photos") }
    static var cameraTipHeightsMessage: LocalizedStringResource {
        LocalizedStringResource("When the first circle is full, raise the camera, tilt it down and go round again.", table: "Photos")
    }
    static var cameraTipLensTitle: LocalizedStringResource { LocalizedStringResource("Choose the camera", table: "Photos") }
    static var cameraTipLensMessage: LocalizedStringResource {
        LocalizedStringResource("The thing should fill most of the frame. 2× suits small things, 1× large ones, 0.5× tight rooms. Take the whole set with one camera.", table: "Photos")
    }
    static var cameraTipPlaceTitle: LocalizedStringResource {
        LocalizedStringResource("A place goes step by step", table: "Photos")
    }
    static var cameraTipPlaceMessage: LocalizedStringResource {
        LocalizedStringResource("For a facade or a room, take the first photo and move sideways. The next one is taken when it repeats about two thirds of the last.", table: "Photos")
    }
    static var cameraTipSizeTitle: LocalizedStringResource { LocalizedStringResource("Real size", table: "Photos") }
    static var cameraTipSizeMessage: LocalizedStringResource {
        LocalizedStringResource("With LiDAR every photo also carries distances, so the model comes out in its real size.", table: "Photos")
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
        LocalizedStringResource("This app's camera measures the size with LiDAR. With other photos, measure one distance with a tape and set the size afterwards.", table: "Photos")
    }

    /// Every resource above, functions with sample arguments: the tests walk this list.
    static var all: [LocalizedStringResource] {
        [
            fromPhotos, addModel, namePrefix, title, unsupportedTitle, unsupportedMessage, subject, object, place,
            objectDetail, placeDetail, fromLibrary, fromFiles, count(42), removeAll, reading, tooFew(3), few,
            good, skipped(2), overLimit(200), create, privacy, failedTitle, failedMessage, tips, tipOverlap,
            tipAround, tipLight, tipSize,
            takePhotos, takeMore, takeDetail, done, level(2, of: 3), photo(5), emptySlot(5), shotFailed,
            hintStartObject, hintStartPlace, hintAnchor, hintTooDark, hintTooFast, hintHigher, hintLower, hintRight,
            hintLeft, hintAim, hintCloser, hintFarther, lens("0.5"), lensLosesSize, cameraTipLensTitle, cameraTipLensMessage, hintHold, hintShoot, hintMoveOn, hintGoBack, hintTooPlain, hintComplete, hintFull, retake, keepPhoto,
            keepTitle, keepMessage, keepLater, deletePhotos, cameraTipAroundTitle, cameraTipAroundMessage,
            cameraTipHeightsTitle, cameraTipHeightsMessage, cameraTipPlaceTitle, cameraTipPlaceMessage,
            cameraTipSizeTitle, cameraTipSizeMessage,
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

    /// What the camera asks for. `hold` is a wait with automatic shots, an invitation without.
    static func hint(_ hint: PhotoHint, for subject: PhotoSubject, isAutomatic: Bool) -> LocalizedStringResource {
        switch hint {
        case .start: subject == .object ? hintStartObject : hintStartPlace
        case .anchor: hintAnchor
        case .tooDark: hintTooDark
        case .tooFast: hintTooFast
        case .higher: hintHigher
        case .lower: hintLower
        case .right: hintRight
        case .left: hintLeft
        case .aim: hintAim
        case .closer: hintCloser
        case .farther: hintFarther
        case .hold: isAutomatic ? hintHold : hintShoot
        case .moveOn: hintMoveOn
        case .goBack: hintGoBack
        case .tooPlain: hintTooPlain
        case .complete: hintComplete
        case .full: hintFull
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
