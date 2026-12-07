import Foundation
import ScanCore

/// The copy of «Версії моделі» in the scan's details: source `en`, `uk` in the String Catalog table
/// `Versions` (App/Details/Versions.xcstrings). An AI cleanup version's name comes from `AIText`.
///
/// Add a string here, to `all` and to the catalog: VersionsStringsTests fail otherwise.
enum VersionsL10n {
    /// Each resource names the table literally, so Xcode's string extraction files it here too.
    static let table = "Versions"

    static var section: LocalizedStringResource { LocalizedStringResource("Model versions", table: "Versions") }
    static var original: LocalizedStringResource { LocalizedStringResource("Original", table: "Versions") }
    static var edited: LocalizedStringResource { LocalizedStringResource("Edited", table: "Versions") }
    /// An AI version changed in the editor afterwards: «AI: вирізаний предмет, змінена».
    static func editedAfter(_ name: String) -> LocalizedStringResource {
        LocalizedStringResource("\(name), edited", table: "Versions")
    }
    static var current: LocalizedStringResource { LocalizedStringResource("Current", table: "Versions") }
    static var makeCurrent: LocalizedStringResource { LocalizedStringResource("Make current", table: "Versions") }
    static var restoreOriginal: LocalizedStringResource { LocalizedStringResource("Restore original", table: "Versions") }
    static var deleteVersion: LocalizedStringResource { LocalizedStringResource("Delete version", table: "Versions") }
    static var deleteTitle: LocalizedStringResource { LocalizedStringResource("Delete this version?", table: "Versions") }
    static func deleteMessage(_ size: String) -> LocalizedStringResource {
        LocalizedStringResource("Its file (\(size)) will be deleted. The other versions stay. This can't be undone.", table: "Versions")
    }
    static var footer: LocalizedStringResource {
        LocalizedStringResource(
            "The viewer shows the current version, the editor changes it and export writes it. The original always stays.",
            table: "Versions")
    }
    static var madeCurrent: LocalizedStringResource { LocalizedStringResource("Version made current", table: "Versions") }
    static var restored: LocalizedStringResource { LocalizedStringResource("Original restored", table: "Versions") }
    static var deleted: LocalizedStringResource { LocalizedStringResource("Version deleted", table: "Versions") }
    static var notFound: LocalizedStringResource {
        LocalizedStringResource("This version is no longer in the scan.", table: "Versions")
    }
    static var originalStays: LocalizedStringResource {
        LocalizedStringResource("The original stays. To remove it, delete the scan.", table: "Versions")
    }

    /// Every resource above, functions with sample arguments: the tests walk this list.
    static var all: [LocalizedStringResource] {
        [
            section, original, edited, editedAfter("Версія 2"), current, makeCurrent, restoreOriginal,
            deleteVersion, deleteTitle, deleteMessage("12,4 МБ"), footer, madeCurrent, restored, deleted, notFound,
            originalStays,
        ]
    }

    /// A version's name: «Оригінал», «Змінена», or AI cleanup's («AI: вирізаний предмет»), with
    /// «змінена» when an AI version was edited. Without AI cleanup in the release an AI version reads
    /// as edited.
    static func name(of version: ModelVersion, ai: AIText? = AIText()) -> String {
        if let label = ai?.version(version.kind) {
            let name = String(localized: label)
            return version.isEdited ? String(localized: editedAfter(name)) : name
        }
        return String(localized: version.kind == .original ? original : edited)
    }
}
