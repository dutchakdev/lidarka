import Foundation
import MeshCore

/// The copy of «План» (App/Plan): the screen, the drawing and its files. Source `en`, `uk` in the
/// String Catalog table `Plan` (App/Plan/Plan.xcstrings).
///
/// Add a string here, to `all` and to the catalog: PlanStringsTests fail otherwise.
enum PlanL10n {
    /// Each resource names the table literally, so Xcode's string extraction files it here too.
    static let table = "Plan"

    // The screen
    static var plan: LocalizedStringResource { LocalizedStringResource("Plan", table: "Plan") }
    static var back: LocalizedStringResource { LocalizedStringResource("Back", table: "Plan") }
    static var drawing: LocalizedStringResource { LocalizedStringResource("Drawing the plan…", table: "Plan") }
    static var unavailableTitle: LocalizedStringResource {
        LocalizedStringResource("Can't draw this model", table: "Plan")
    }
    static var unavailableMessage: LocalizedStringResource {
        LocalizedStringResource("Its file couldn't be read as a mesh.", table: "Plan")
    }
    static var nothingLeft: LocalizedStringResource {
        LocalizedStringResource("Nothing of the model is behind this cut. Move it.", table: "Plan")
    }
    static var viewpoint: LocalizedStringResource { LocalizedStringResource("View from", table: "Plan") }
    static var top: LocalizedStringResource { LocalizedStringResource("Above", table: "Plan") }
    static var front: LocalizedStringResource { LocalizedStringResource("Front", table: "Plan") }
    static var right: LocalizedStringResource { LocalizedStringResource("Side", table: "Plan") }
    static var cut: LocalizedStringResource { LocalizedStringResource("Cut", table: "Plan") }
    static var picture: LocalizedStringResource { LocalizedStringResource("Model picture", table: "Plan") }
    static var calibration: LocalizedStringResource { LocalizedStringResource("Calibration", table: "Plan") }
    static var calibrationMessage: LocalizedStringResource {
        LocalizedStringResource("Measure one distance with a tape and we'll correct the scale.", table: "Plan")
    }
    static var noSizeMessage: LocalizedStringResource {
        LocalizedStringResource("Mark two points, enter the distance between them, and the plan gets real sizes.", table: "Plan")
    }
    static var start: LocalizedStringResource { LocalizedStringResource("Start", table: "Plan") }
    static var export: LocalizedStringResource { LocalizedStringResource("Export plan", table: "Plan") }
    static var pngDetail: LocalizedStringResource { LocalizedStringResource("A picture", table: "Plan") }
    static var pdfDetail: LocalizedStringResource { LocalizedStringResource("A4, to scale", table: "Plan") }
    static var dxfDetail: LocalizedStringResource { LocalizedStringResource("For CAD, 1 unit = 1 mm", table: "Plan") }

    // The drawing
    static var topView: LocalizedStringResource { LocalizedStringResource("View from above", table: "Plan") }
    static var frontView: LocalizedStringResource { LocalizedStringResource("Front view", table: "Plan") }
    static var rightView: LocalizedStringResource { LocalizedStringResource("Side view", table: "Plan") }
    static func cutHeight(_ height: String) -> LocalizedStringResource {
        LocalizedStringResource("Cut at a height of \(height)", table: "Plan")
    }
    static func cutDepth(_ depth: String) -> LocalizedStringResource {
        LocalizedStringResource("Cut \(depth) from the far side", table: "Plan")
    }
    static func sheetScale(_ denominator: Int) -> LocalizedStringResource {
        LocalizedStringResource("Scale 1:\(denominator)", table: "Plan")
    }
    static var notToScale: LocalizedStringResource {
        LocalizedStringResource("Not to scale: size not set", table: "Plan")
    }
    /// For VoiceOver: the drawing in words.
    static func summary(_ view: String, _ size: String) -> LocalizedStringResource {
        LocalizedStringResource("\(view), \(size)", table: "Plan")
    }

    /// Every resource above, functions with sample arguments: the tests walk this list.
    static var all: [LocalizedStringResource] {
        [
            plan, back, drawing, unavailableTitle, unavailableMessage, nothingLeft, viewpoint, top, front, right, cut,
            picture, calibration, calibrationMessage, noSizeMessage, start, export, pngDetail, pdfDetail, dxfDetail,
            topView, frontView, rightView, cutHeight("1,20 м"), cutDepth("40 %"), sheetScale(50), notToScale,
            summary("Вид зверху", "4,20 × 3,10 м"),
        ]
    }
}

extension PlanL10n {
    /// The side's chip.
    static func title(of side: PlanSide) -> LocalizedStringResource {
        switch side {
        case .top: top
        case .front: front
        case .side: right
        }
    }

    /// The view's name on the drawing.
    static func view(of side: PlanSide) -> LocalizedStringResource {
        switch side {
        case .top: topView
        case .front: frontView
        case .side: rightView
        }
    }

    /// What the chosen format gives.
    static func detail(of format: PlanModel.Format, hasRealSize: Bool) -> LocalizedStringResource {
        switch format {
        case .png: pngDetail
        case .pdf: hasRealSize ? pdfDetail : notToScale
        case .dxf: hasRealSize ? dxfDetail : notToScale
        }
    }
}
