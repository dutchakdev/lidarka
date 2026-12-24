import Foundation
import MeshCore
import ScanCore

/// The copy of the viewer, the editor, export, AR, import and the licences (MVP step 5): source
/// `en`, `uk` from the design, in the String Catalog table `Viewer` (App/Viewer/Viewer.xcstrings).
///
/// Add a string here, to `all` and to the catalog: ViewerStringsTests fail otherwise.
enum ViewerL10n {
    /// Each resource names the table literally, so Xcode's string extraction files it here too.
    static let table = "Viewer"

    // Viewer (S16)
    static var openingModel: LocalizedStringResource { LocalizedStringResource("Opening the model…", table: "Viewer") }
    static var missingTitle: LocalizedStringResource { LocalizedStringResource("Model not found", table: "Viewer") }
    static var missingMessage: LocalizedStringResource {
        LocalizedStringResource("The model file is no longer in the scan.", table: "Viewer")
    }
    static var unreadableTitle: LocalizedStringResource {
        LocalizedStringResource("Model file damaged", table: "Viewer")
    }
    static var unreadableMessage: LocalizedStringResource {
        LocalizedStringResource("Lidarka can't read it, and there's no raw data to process it again.", table: "Viewer")
    }
    static var backToLibrary: LocalizedStringResource { LocalizedStringResource("Back to library", table: "Viewer") }
    static var texture: LocalizedStringResource { LocalizedStringResource("Texture", table: "Viewer") }
    static var modeColors: LocalizedStringResource { LocalizedStringResource("Colours", table: "Viewer") }
    static var modeClay: LocalizedStringResource { LocalizedStringResource("Clay", table: "Viewer") }
    static var modeWireframe: LocalizedStringResource { LocalizedStringResource("Wireframe", table: "Viewer") }
    static var displayMode: LocalizedStringResource { LocalizedStringResource("Display", table: "Viewer") }
    static var edit: LocalizedStringResource { LocalizedStringResource("Edit", table: "Viewer") }
    static var export: LocalizedStringResource { LocalizedStringResource("Export", table: "Viewer") }
    static var openAR: LocalizedStringResource { LocalizedStringResource("Open AR", table: "Viewer") }
    static var resetView: LocalizedStringResource { LocalizedStringResource("Reset view", table: "Viewer") }
    static var zoomIn: LocalizedStringResource { LocalizedStringResource("Zoom in", table: "Viewer") }
    static var zoomOut: LocalizedStringResource { LocalizedStringResource("Zoom out", table: "Viewer") }
    static var viewportHint: LocalizedStringResource {
        LocalizedStringResource("Swipe up or down to turn the model.", table: "Viewer")
    }
    static func viewportSummary(_ name: String, _ size: String, _ mode: String) -> LocalizedStringResource {
        LocalizedStringResource("3D model “\(name)”: \(size), \(mode)", table: "Viewer")
    }
    static var rename: LocalizedStringResource { LocalizedStringResource("Rename", table: "Viewer") }
    static var details: LocalizedStringResource { LocalizedStringResource("Details", table: "Viewer") }
    static var delete: LocalizedStringResource { LocalizedStringResource("Delete", table: "Viewer") }
    static var more: LocalizedStringResource { LocalizedStringResource("More", table: "Viewer") }
    static var collapseHint: LocalizedStringResource { LocalizedStringResource("Shows less", table: "Viewer") }
    static var expandHint: LocalizedStringResource {
        LocalizedStringResource("Shows the triangles, file size and the match with LiDAR", table: "Viewer")
    }
    /// Quick LiDAR's agreement with its own depth (`InfoChip.lidarMatch`); the value is «±4 мм».
    static func matchesLiDAR(_ value: String) -> LocalizedStringResource {
        LocalizedStringResource("Matches LiDAR within \(value)", table: "Viewer")
    }
    static func pointsCompact(_ count: String) -> LocalizedStringResource {
        LocalizedStringResource("\(count) points", table: "Viewer")
    }
    static var maximumOnMac: LocalizedStringResource { LocalizedStringResource("Maximum · Mac", table: "Viewer") }
    static func importedFormat(_ format: String) -> LocalizedStringResource {
        LocalizedStringResource("Imported · \(format)", table: "Viewer")
    }
    static var demo: LocalizedStringResource { LocalizedStringResource("Demo", table: "Viewer") }
    static var edited: LocalizedStringResource { LocalizedStringResource("edited", table: "Viewer") }

    // AR (S21)
    static var arHintTitle: LocalizedStringResource { LocalizedStringResource("True scale", table: "Viewer") }
    static var arHintMessage: LocalizedStringResource {
        LocalizedStringResource("The model is shown at its real size: compare it with the original.", table: "Viewer")
    }

    // Common
    static var cancel: LocalizedStringResource { LocalizedStringResource("Cancel", table: "Viewer") }
    static var close: LocalizedStringResource { LocalizedStringResource("Close", table: "Viewer") }
    static var ok: LocalizedStringResource { LocalizedStringResource("OK", table: "Viewer") }
    static var gotIt: LocalizedStringResource { LocalizedStringResource("Got it", table: "Viewer") }

    // Editing (S17)
    static var toolCrop: LocalizedStringResource { LocalizedStringResource("Crop", table: "Viewer") }
    static var toolFloor: LocalizedStringResource { LocalizedStringResource("Floor", table: "Viewer") }
    static var toolScale: LocalizedStringResource { LocalizedStringResource("Scale", table: "Viewer") }
    static var done: LocalizedStringResource { LocalizedStringResource("Done", table: "Viewer") }
    static var undo: LocalizedStringResource { LocalizedStringResource("Undo", table: "Viewer") }
    static var redo: LocalizedStringResource { LocalizedStringResource("Redo", table: "Viewer") }
    static var working: LocalizedStringResource { LocalizedStringResource("Working…", table: "Viewer") }
    static var editUnavailableTitle: LocalizedStringResource {
        LocalizedStringResource("Can't edit this model", table: "Viewer")
    }
    static var editUnavailableMessage: LocalizedStringResource {
        LocalizedStringResource("Its file couldn't be read as a mesh.", table: "Viewer")
    }
    static var editViewportSummary: LocalizedStringResource {
        LocalizedStringResource("The model being edited", table: "Viewer")
    }
    static var discardTitle: LocalizedStringResource {
        LocalizedStringResource("Discard the changes?", table: "Viewer")
    }
    static var discard: LocalizedStringResource { LocalizedStringResource("Discard", table: "Viewer") }
    static var saveFailedTitle: LocalizedStringResource { LocalizedStringResource("Couldn't save", table: "Viewer") }
    static var saveFailedMessage: LocalizedStringResource {
        LocalizedStringResource("The original model is untouched. Check free space and try again.", table: "Viewer")
    }
    static var savedAsNewVersion: LocalizedStringResource {
        LocalizedStringResource("Saved as a new version", table: "Viewer")
    }
    static var nothingLeftTitle: LocalizedStringResource {
        LocalizedStringResource("Nothing would be left", table: "Viewer")
    }
    static var nothingLeftMessage: LocalizedStringResource {
        LocalizedStringResource("This cut removes the whole model. Move it less far.", table: "Viewer")
    }
    static var cropBoxSize: LocalizedStringResource { LocalizedStringResource("Crop box size", table: "Viewer") }
    static var cropLeft: LocalizedStringResource { LocalizedStringResource("Left side", table: "Viewer") }
    static var cropRight: LocalizedStringResource { LocalizedStringResource("Right side", table: "Viewer") }
    static var cropBottom: LocalizedStringResource { LocalizedStringResource("Bottom", table: "Viewer") }
    static var cropTop: LocalizedStringResource { LocalizedStringResource("Top", table: "Viewer") }
    static var cropBack: LocalizedStringResource { LocalizedStringResource("Back", table: "Viewer") }
    static var cropFront: LocalizedStringResource { LocalizedStringResource("Front", table: "Viewer") }
    static var cropHandleHint: LocalizedStringResource {
        LocalizedStringResource("Drag to crop, or swipe up or down to move this side.", table: "Viewer")
    }
    static var floorFound: LocalizedStringResource { LocalizedStringResource("Floor found", table: "Viewer") }
    static var floorNotFound: LocalizedStringResource {
        LocalizedStringResource("No floor found: pick the cut height", table: "Viewer")
    }
    static var cutHeight: LocalizedStringResource { LocalizedStringResource("Cut height", table: "Viewer") }
    static func aboveBottom(_ height: String) -> LocalizedStringResource {
        LocalizedStringResource("\(height) above the bottom", table: "Viewer")
    }
    static var removeFloor: LocalizedStringResource { LocalizedStringResource("Remove floor", table: "Viewer") }
    static var scaleAxis: LocalizedStringResource { LocalizedStringResource("Axis", table: "Viewer") }
    static var newSize: LocalizedStringResource { LocalizedStringResource("New size", table: "Viewer") }
    static var apply: LocalizedStringResource { LocalizedStringResource("Apply", table: "Viewer") }
    static var scaleHint: LocalizedStringResource {
        LocalizedStringResource("The other sides follow in proportion.", table: "Viewer")
    }

    // Export (S20)
    static var presetGameDetail: LocalizedStringResource {
        LocalizedStringResource("GLB · OBJ + textures", table: "Viewer")
    }
    static var presetRawDetail: LocalizedStringResource {
        LocalizedStringResource("Frames · ZIP, no camera poses yet", table: "Viewer")
    }
    static var presetRawPosesDetail: LocalizedStringResource {
        LocalizedStringResource("Frames + poses · COLMAP, Nerfstudio", table: "Viewer")
    }
    static var needsMesh: LocalizedStringResource { LocalizedStringResource("Needs a mesh", table: "Viewer") }
    static var rawDataDeleted: LocalizedStringResource { LocalizedStringResource("No raw data left", table: "Viewer") }
    static var modelNotRead: LocalizedStringResource {
        LocalizedStringResource("The model couldn't be read", table: "Viewer")
    }
    static var advanced: LocalizedStringResource { LocalizedStringResource("Advanced", table: "Viewer") }
    static var expanded: LocalizedStringResource { LocalizedStringResource("Expanded", table: "Viewer") }
    static var collapsed: LocalizedStringResource { LocalizedStringResource("Collapsed", table: "Viewer") }
    static var format: LocalizedStringResource { LocalizedStringResource("Format", table: "Viewer") }
    static var detail: LocalizedStringResource { LocalizedStringResource("Detail", table: "Viewer") }
    static var originalTexture: LocalizedStringResource { LocalizedStringResource("Orig.", table: "Viewer") }
    static var units: LocalizedStringResource { LocalizedStringResource("Units", table: "Viewer") }
    static var upAxis: LocalizedStringResource { LocalizedStringResource("Up axis", table: "Viewer") }
    static var centerAtOrigin: LocalizedStringResource { LocalizedStringResource("Centre at origin", table: "Viewer") }
    static var fileName: LocalizedStringResource { LocalizedStringResource("File", table: "Viewer") }
    static func fileNameHint(_ fileExtension: String) -> LocalizedStringResource {
        LocalizedStringResource("Saved with the .\(fileExtension) extension", table: "Viewer")
    }
    static func trianglesCount(_ count: Int) -> LocalizedStringResource {
        LocalizedStringResource("\(count) triangles", table: "Viewer")
    }
    static var share: LocalizedStringResource { LocalizedStringResource("Share", table: "Viewer") }
    static func shareWithSize(_ size: String) -> LocalizedStringResource {
        LocalizedStringResource("Share · \(size)", table: "Viewer")
    }
    static var saveToFiles: LocalizedStringResource { LocalizedStringResource("Save to Files", table: "Viewer") }
    static var savedToFiles: LocalizedStringResource { LocalizedStringResource("Saved to Files", table: "Viewer") }
    static var shared: LocalizedStringResource { LocalizedStringResource("Sent", table: "Viewer") }
    static var preparingFiles: LocalizedStringResource {
        LocalizedStringResource("Preparing the files", table: "Viewer")
    }
    static func framesSize(_ size: String) -> LocalizedStringResource {
        LocalizedStringResource("Frames \(size)", table: "Viewer")
    }
    static var exportUnavailable: LocalizedStringResource {
        LocalizedStringResource("This model can't be read for export, and its raw data is gone.", table: "Viewer")
    }
    static var exportFailedTitle: LocalizedStringResource {
        LocalizedStringResource("Couldn't export", table: "Viewer")
    }
    static var exportFailedMessage: LocalizedStringResource {
        LocalizedStringResource("Check free space and try again.", table: "Viewer")
    }
    static var pointCloudFormatsNote: LocalizedStringResource {
        LocalizedStringResource("STL isn't available for a point cloud: process it into a mesh first.", table: "Viewer")
    }
    static var rawDataNote: LocalizedStringResource {
        LocalizedStringResource("The ZIP holds the frames. Camera poses for COLMAP and Nerfstudio aren't recorded yet.", table: "Viewer")
    }
    static var rawDataPosesNote: LocalizedStringResource {
        LocalizedStringResource("The ZIP holds the keyframes with their camera poses (COLMAP sparse/0, Nerfstudio transforms.json) and the raw LiDAR depth.", table: "Viewer")
    }

    // Import (S28)
    static var importModel: LocalizedStringResource { LocalizedStringResource("Import a model", table: "Viewer") }
    static func texturesCount(_ count: Int) -> LocalizedStringResource {
        LocalizedStringResource("\(count) textures", table: "Viewer")
    }
    static var fromFiles: LocalizedStringResource { LocalizedStringResource("from Files", table: "Viewer") }
    static func importProgress(_ percent: Int) -> LocalizedStringResource {
        LocalizedStringResource("Import · \(percent)% · the viewer opens after the import", table: "Viewer")
    }
    static var imported: LocalizedStringResource { LocalizedStringResource("Model imported", table: "Viewer") }
    static var unsupportedTitle: LocalizedStringResource {
        LocalizedStringResource("Format not supported", table: "Viewer")
    }
    static var noModelTitle: LocalizedStringResource {
        LocalizedStringResource("No model in the archive", table: "Viewer")
    }
    static var unsupportedFeatureTitle: LocalizedStringResource {
        LocalizedStringResource("Not supported yet", table: "Viewer")
    }
    static var unreadableFileTitle: LocalizedStringResource {
        LocalizedStringResource("Couldn't read the file", table: "Viewer")
    }
    static var importFailedTitle: LocalizedStringResource {
        LocalizedStringResource("Couldn't import", table: "Viewer")
    }
    static func unsupportedMessage(_ fileName: String) -> LocalizedStringResource {
        LocalizedStringResource("\(fileName): open it as USDZ, OBJ (+ZIP), GLB, PLY or STL.", table: "Viewer")
    }
    static func noModelMessage(_ fileName: String) -> LocalizedStringResource {
        LocalizedStringResource("\(fileName) has no USDZ, OBJ, GLB, PLY or STL inside.", table: "Viewer")
    }
    static func unsupportedFeatureMessage(_ fileName: String, _ feature: String) -> LocalizedStringResource {
        LocalizedStringResource("\(fileName) uses \(feature), which Lidarka doesn't read yet. Export it without that.", table: "Viewer")
    }
    static func unreadableFileMessage(_ fileName: String) -> LocalizedStringResource {
        LocalizedStringResource("\(fileName) is damaged or has no geometry.", table: "Viewer")
    }
    static func importFailedMessage(_ fileName: String) -> LocalizedStringResource {
        LocalizedStringResource("\(fileName) couldn't be copied or saved. Check free space and try again.", table: "Viewer")
    }
    static var tryTheViewer: LocalizedStringResource { LocalizedStringResource("Try the viewer", table: "Viewer") }
    static var demoName: LocalizedStringResource { LocalizedStringResource("Ceramic vase", table: "Viewer") }
    static var emptyModelsMessage: LocalizedStringResource {
        LocalizedStringResource("Open a USDZ, OBJ, GLB, PLY or STL from Files.", table: "Viewer")
    }

    // Licences (S25)
    static var thirdPartyLicenses: LocalizedStringResource {
        LocalizedStringResource("Third-party licenses", table: "Viewer")
    }
    static var libraries: LocalizedStringResource { LocalizedStringResource("Libraries", table: "Viewer") }
    static var licensesIntro: LocalizedStringResource {
        LocalizedStringResource("Lidarka's own code is under PolyForm Perimeter 1.0.1; the libraries below keep their own licences.", table: "Viewer")
    }
    static var meshoptimizerUse: LocalizedStringResource {
        LocalizedStringResource("Simplifying meshes for export, welding vertices, thinning point clouds", table: "Viewer")
    }

    // A model without a real size (from photos)
    static var sizeNotSet: LocalizedStringResource { LocalizedStringResource("Size not set", table: "Viewer") }
    static var sizeNotSetValue: LocalizedStringResource { LocalizedStringResource("Not set", table: "Viewer") }
    static var setSize: LocalizedStringResource { LocalizedStringResource("Set the size", table: "Viewer") }
    static var arNoSizeMessage: LocalizedStringResource {
        LocalizedStringResource("Photos don't tell how big a thing is, so AR would show it at a random size. Set one real distance first.", table: "Viewer")
    }
    static var exportNoSizeNote: LocalizedStringResource {
        LocalizedStringResource("The size isn't set: the files have the right shape, but not the right size. Set it in Edit → Scale.", table: "Viewer")
    }

    // Editing: align, and scale by two points (S17, S18)
    static var toolAlign: LocalizedStringResource { LocalizedStringResource("Align", table: "Viewer") }
    static var alignGuide: LocalizedStringResource {
        LocalizedStringResource("Tap three points on the floor or the table, far apart", table: "Viewer")
    }
    static var makeLevel: LocalizedStringResource { LocalizedStringResource("Make level", table: "Viewer") }
    static var quarterTurn: LocalizedStringResource { LocalizedStringResource("Turn by 90°", table: "Viewer") }
    static func quarterTurnAbout(_ axis: String) -> LocalizedStringResource {
        LocalizedStringResource("Turn by 90° about \(axis)", table: "Viewer")
    }
    static func pointsPlaced(_ count: Int, _ limit: Int) -> LocalizedStringResource {
        LocalizedStringResource("\(count) of \(limit) points placed", table: "Viewer")
    }
    static var clearPoints: LocalizedStringResource { LocalizedStringResource("Clear the points", table: "Viewer") }
    static var pointsOnALineTitle: LocalizedStringResource {
        LocalizedStringResource("The points are on one line", table: "Viewer")
    }
    static var pointsOnALineMessage: LocalizedStringResource {
        LocalizedStringResource("Three points in a row don't show where the floor is. Place them like the corners of a triangle.", table: "Viewer")
    }
    static var scaleMethod: LocalizedStringResource { LocalizedStringResource("How to set the size", table: "Viewer") }
    static var scaleByPoints: LocalizedStringResource { LocalizedStringResource("Two points", table: "Viewer") }
    static var scaleBySize: LocalizedStringResource { LocalizedStringResource("Whole model", table: "Viewer") }
    static var markFirstPoint: LocalizedStringResource {
        LocalizedStringResource("Tap the first point on the model", table: "Viewer")
    }
    static var markSecondPoint: LocalizedStringResource {
        LocalizedStringResource("Now the second one: you need to know the distance between them", table: "Viewer")
    }
    static var enterRealDistance: LocalizedStringResource {
        LocalizedStringResource("Enter the real distance between the points", table: "Viewer")
    }
    static func distanceOnModel(_ length: String) -> LocalizedStringResource {
        LocalizedStringResource("On the model: \(length)", table: "Viewer")
    }
    static var realDistance: LocalizedStringResource { LocalizedStringResource("Real distance", table: "Viewer") }
    /// The model's distance against a tape's: «−0,8 мм · 0,6 %».
    static func tapeDifference(_ length: String, _ share: String) -> LocalizedStringResource {
        LocalizedStringResource("Difference \(length) · \(share)", table: "Viewer")
    }

    /// Every resource above, functions with sample arguments: the tests walk this list.
    static var all: [LocalizedStringResource] {
        [
            openingModel, missingTitle, missingMessage, unreadableTitle, unreadableMessage, backToLibrary, texture,
            modeColors, modeClay, modeWireframe, displayMode, edit, export, openAR, resetView, zoomIn, zoomOut,
            viewportHint, viewportSummary("Керамічна ваза", "14,4 × 14,4 × 24,6 см", "Текстура"), rename, details,
            delete, more, collapseHint, expandHint, matchesLiDAR("±4 мм"), pointsCompact("1,2 млн"), maximumOnMac,
            importedFormat("OBJ"),
            demo, edited, arHintTitle, arHintMessage, cancel, close, ok, gotIt, toolCrop, toolFloor, toolScale, done,
            undo, redo, working, editUnavailableTitle, editUnavailableMessage, editViewportSummary, discardTitle,
            discard, saveFailedTitle, saveFailedMessage, savedAsNewVersion, nothingLeftTitle, nothingLeftMessage,
            cropBoxSize, cropLeft, cropRight, cropBottom, cropTop, cropBack, cropFront, cropHandleHint, floorFound,
            floorNotFound, cutHeight, aboveBottom("4 мм"), removeFloor, scaleAxis, newSize, apply, scaleHint,
            presetGameDetail, presetRawDetail, presetRawPosesDetail, needsMesh, rawDataDeleted, modelNotRead, advanced, expanded, collapsed,
            format, detail, originalTexture, units, upAxis, centerAtOrigin, fileName, fileNameHint("usdz"),
            trianglesCount(120_000), share, shareWithSize("11,2 МБ"), saveToFiles, savedToFiles, shared,
            preparingFiles, framesSize("412 МБ"), exportUnavailable, exportFailedTitle, exportFailedMessage,
            pointCloudFormatsNote, rawDataNote, rawDataPosesNote, importModel, texturesCount(3), fromFiles, importProgress(68),
            imported, unsupportedTitle, noModelTitle, unsupportedFeatureTitle, unreadableFileTitle, importFailedTitle,
            unsupportedMessage("model.fbx"), noModelMessage("chair.zip"),
            unsupportedFeatureMessage("car.glb", "Draco"), unreadableFileMessage("chair.obj"),
            importFailedMessage("chair.obj"), tryTheViewer, demoName, emptyModelsMessage, thirdPartyLicenses,
            libraries, licensesIntro, meshoptimizerUse,
            sizeNotSet, sizeNotSetValue, setSize, arNoSizeMessage, exportNoSizeNote, toolAlign, alignGuide, makeLevel,
            quarterTurn, quarterTurnAbout("X"), pointsPlaced(1, 2), clearPoints, pointsOnALineTitle,
            pointsOnALineMessage, scaleMethod, scaleByPoints, scaleBySize, markFirstPoint, markSecondPoint,
            enterRealDistance, distanceOnModel("144,2 мм"), realDistance, tapeDifference("−0,8 мм", "0,6 %"),
        ]
    }
}

extension ViewerL10n {
    static func title(of mode: ViewerMode, pointCloud: Bool) -> LocalizedStringResource {
        switch mode {
        case .texture: pointCloud ? modeColors : texture
        case .clay: modeClay
        case .wireframe: modeWireframe
        }
    }

    static func title(of tool: EditModel.Tool) -> LocalizedStringResource {
        switch tool {
        case .crop: toolCrop
        case .floor: toolFloor
        case .align: toolAlign
        case .scale: toolScale
        }
    }

    static func title(of method: EditModel.ScaleMethod) -> LocalizedStringResource {
        switch method {
        case .points: scaleByPoints
        case .size: scaleBySize
        }
    }

    static func title(of face: CropFace) -> LocalizedStringResource {
        switch face {
        case .left: cropLeft
        case .right: cropRight
        case .bottom: cropBottom
        case .top: cropTop
        case .back: cropBack
        case .front: cropFront
        }
    }

    /// 1K, 2K, 4K are the same in every language; only «Ориг.» is translated.
    static func title(of size: TextureSize) -> String {
        switch size {
        case .oneK: "1K"
        case .twoK: "2K"
        case .fourK: "4K"
        case .original: String(localized: originalTexture)
        }
    }

    /// The preset card's second line: the format names (not translated) or what the card makes.
    static func presetDetail(_ preset: ExportPreset, cameraPoses: Bool = false) -> String {
        switch preset {
        case .print3D: "3MF · STL"
        case .arWeb: "USDZ + GLB"
        case .pointCloud: "PLY"
        case .gameEditor: String(localized: presetGameDetail)
        case .rawData: String(localized: cameraPoses ? presetRawPosesDetail : presetRawDetail)
        }
    }

    /// Why a preset card is greyed out.
    static func presetUnavailable(_ preset: ExportPreset, pointCloud: Bool) -> String {
        if preset == .rawData { return String(localized: rawDataDeleted) }
        return String(localized: pointCloud && preset != .pointCloud ? needsMesh : modelNotRead)
    }

    /// «OBJ + 3 текстури · з «Файлів»».
    static func importSummary(_ summary: ModelImporter.Summary) -> String {
        var text = summary.format.displayName
        if summary.textureFiles > 0 {
            text += " + " + String(localized: texturesCount(summary.textureFiles))
        }
        return text + " · " + String(localized: fromFiles)
    }

    static func title(of failure: ImportModel.Failure) -> LocalizedStringResource {
        switch failure {
        case .unsupported: unsupportedTitle
        case .noModelInArchive: noModelTitle
        case .unsupportedFeature: unsupportedFeatureTitle
        case .unreadable: unreadableFileTitle
        case .failed: importFailedTitle
        }
    }

    static func message(of failure: ImportModel.Failure, fileName: String) -> LocalizedStringResource {
        switch failure {
        case .unsupported: unsupportedMessage(fileName)
        case .noModelInArchive: noModelMessage(fileName)
        case .unsupportedFeature(let feature): unsupportedFeatureMessage(fileName, feature)
        case .unreadable: unreadableFileMessage(fileName)
        case .failed: importFailedMessage(fileName)
        }
    }

    /// The viewer's subtitle: the model's quality («Максимум · Mac», «На пристрої»), «Імпортовано ·
    /// OBJ» or «Демо», with «змінено» after an edit and «AI: предмет» / «AI: простір» for an AI
    /// cleanup's version (`AIText`, only in a release with it; without, it reads as changed).
    static func subtitle(for item: LibraryScan, ai: AIText? = AIText()) -> String? {
        var parts: [String] = []
        let kind = item.manifest.origin?.kind
        if kind == .demo {
            parts.append(String(localized: demo))
        } else if kind == .imported {
            let format = item.manifest.origin?.format.map { ModelFileFormat(rawValue: $0)?.displayName ?? $0.uppercased() }
            parts.append(String(localized: importedFormat(format ?? "3D")))
        } else if let model = item.availableModel {
            parts.append(model.quality == .max ? String(localized: maximumOnMac) : String(localized: model.quality.title))
        }
        if let model = item.availableModel {
            let version = ModelVersion(entry: model, isCurrent: true)
            if let label = ai?.subtitle(version.kind) {
                parts.append(String(localized: label))
                if version.isEdited { parts.append(String(localized: edited)) }
            } else if version.kind != .original {
                parts.append(String(localized: edited))
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
