#if canImport(UniformTypeIdentifiers)
import Testing
import UniformTypeIdentifiers
@testable import MeshCore

/// On Apple platforms only: `ExportFormat.typeIdentifier` must agree with the system's type
/// database. MeshCore itself stays Foundation-only; this test just checks the strings.
@Suite("Type identifiers (Apple platforms)")
struct TypeIdentifierTests {
    @Test(arguments: ExportFormat.allCases)
    func matchesTheSystem(_ format: ExportFormat) {
        let system = UTType(filenameExtension: format.fileExtension)
        print("UTType probe: .\(format.fileExtension) → \(system?.identifier ?? "nil") (ours: \(format.typeIdentifier))")
        if let system, system.isDeclared {
            // A system-declared type wins: ours must be the same identifier.
            #expect(system.identifier == format.typeIdentifier)
        } else {
            // Not declared (GLB, 3MF): the app declares ours as an imported type.
            #expect([ExportFormat.glb, .threeMF].contains(format), "\(format) is expected to be system-declared")
        }
    }
}
#endif
