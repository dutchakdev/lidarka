import Foundation

/// The export sheet's print line (S20 «3D-друк», docs/dev/export-formats.md «Друк»). Source `en`,
/// `uk` in the String Catalog table `Export` (App/Export/Export.xcstrings); the rest of the sheet's
/// copy is in `ViewerL10n`.
///
/// Add a string here, to `all` and to the catalog: ExportStringsTests fail otherwise.
enum ExportL10n {
    /// Each resource names the table literally, so Xcode's string extraction files it here too.
    static let table = "Export"

    static var checking: LocalizedStringResource {
        LocalizedStringResource("Checking the model for printing…", table: "Export")
    }
    static var closedAlready: LocalizedStringResource {
        LocalizedStringResource("The model is closed and ready to print.", table: "Export")
    }
    static func holesClosed(_ count: Int) -> LocalizedStringResource {
        LocalizedStringResource("\(count) holes closed — the model is ready to print.", table: "Export")
    }
    static func holesLeft(_ count: Int) -> LocalizedStringResource {
        LocalizedStringResource("\(count) holes left — the slicer may not print it", table: "Export")
    }
    /// Under `holesLeft` when a hole is at the bottom: the floor tool leaves a flat cut the export caps.
    static var bottomHint: LocalizedStringResource {
        LocalizedStringResource("The bottom is open: cut it flat in Edit → Floor, and the export closes the cut.", table: "Export")
    }
    static var holesHint: LocalizedStringResource {
        LocalizedStringResource("Rescan those spots or repair the model in your slicer.", table: "Export")
    }
    static var tangled: LocalizedStringResource {
        LocalizedStringResource("Some edges join three or more triangles — the slicer may not print it", table: "Export")
    }
    static var tangledHint: LocalizedStringResource {
        LocalizedStringResource("Repair the model in your slicer before printing.", table: "Export")
    }

    /// Every resource above, functions with sample arguments: the tests walk this list.
    static var all: [LocalizedStringResource] {
        [checking, closedAlready, holesClosed(3), holesLeft(2), bottomHint, holesHint, tangled, tangledHint]
    }
}
