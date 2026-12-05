#if canImport(UniformTypeIdentifiers)
import Testing
import UniformTypeIdentifiers
@testable import MeshCore

/// On Apple platforms only: `ExportFormat.typeIdentifier` must agree with the system's type
/// database. MeshCore itself stays Foundation-only; this test just checks the strings.
@Suite("Type identifiers (Apple platforms)")
struct TypeIdentifierTests {
    /// USDZ, OBJ, STL and PLY are declared by the system: ours must be the same identifiers.
    @Test(arguments: [ExportFormat.usdz, .obj, .stl, .ply])
    func systemDeclared(_ format: ExportFormat) throws {
        let system = try #require(UTType(filenameExtension: format.fileExtension))
        #expect(system.isDeclared)
        #expect(system.identifier == format.typeIdentifier)
    }

    /// GLB and 3MF are not system types; whatever an installed app declares depends on the
    /// machine (the build Mac had org.khronos.glb and com.shapr3d.3d-manufacturing.3mf), so this
    /// only logs it. The app declares ours as imported types.
    @Test(arguments: [ExportFormat.glb, .threeMF])
    func declaredByTheApp(_ format: ExportFormat) {
        let found = UTType(filenameExtension: format.fileExtension)
        print("UTType probe: .\(format.fileExtension) → \(found?.identifier ?? "nil"), declared \(found?.isDeclared ?? false) (ours: \(format.typeIdentifier))")
        #expect(!format.typeIdentifier.hasPrefix("public.") && !format.typeIdentifier.hasPrefix("com.apple."))
    }
}
#endif
