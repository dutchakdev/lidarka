import Foundation
import Testing
@testable import MeshCore

@Suite("Export options, formats and presets")
struct ExportOptionsTests {
    @Test func unitScalesFromMeters() {
        #expect(ExportUnit.millimeters.scaleFromMeters == 1000)
        #expect(ExportUnit.centimeters.scaleFromMeters == 100)
        #expect(ExportUnit.meters.scaleFromMeters == 1)
        #expect(abs(ExportUnit.inches.scaleFromMeters * 0.0254 - 1) < 1e-6)
        #expect(ExportUnit.allCases.map(\.rawValue) == ["mm", "cm", "m", "in"])  // the app's `units` setting
        #expect(ExportUnit.allCases.map(\.threeMFName) == ["millimeter", "centimeter", "meter", "inch"])
    }

    @Test func zUpTurnsUpIntoZAndFrontIntoMinusY() {
        let transform = ExportTransform(upAxis: .z)
        #expect(transform.point([0, 1, 0]) == [0, 0, 1])  // up
        #expect(transform.point([0, 0, 1]) == [0, -1, 0])  // towards the viewer → Blender's front
        #expect(transform.point([1, 0, 0]) == [1, 0, 0])
    }

    @Test func zUpKeepsHandednessSoWindingStaysOutward() throws {
        let cube = try Fixtures.cube()
        let turned = ExportTransform(upAxis: .z).apply(to: cube)
        #expect(Fixtures.signedVolume(turned) > 0)
        let normals = try #require(turned.normals)
        for triangle in 0..<turned.triangleCount {
            let (a, b, c) = turned.triangle(triangle)
            let expected = normals[Int(turned.indices[triangle * 3])]
            #expect(distanceBetween(faceNormal(a, b, c), expected) < 1e-6)
        }
    }

    @Test func centringMovesTheBoundsCentreToTheOrigin() throws {
        let cube = try Fixtures.cube()  // stands on the floor: centre (0, 0.05, 0)
        let options = ExportOptions(unit: .millimeters, upAxis: .z, centerAtOrigin: true)
        let moved = options.transform(for: cube.bounds).apply(to: cube)
        let bounds = try #require(moved.bounds)
        #expect(bounds.min == [-50, -50, -50] && bounds.max == [50, 50, 50])

        let kept = ExportOptions(unit: .millimeters, upAxis: .z, centerAtOrigin: false).transform(for: cube.bounds).apply(to: cube)
        #expect(kept.bounds?.min.z == 0 && kept.bounds?.max.z == 100)  // the floor stays at z = 0
    }

    @Test func transformedBoxMatchesTheTransformedMesh() throws {
        let sphere = try Fixtures.bumpySphere(rings: 6, segments: 12)
        let transform = ExportOptions(unit: .inches, upAxis: .z, centerAtOrigin: false).transform(for: sphere.bounds)
        let box = transform.apply(to: try #require(sphere.bounds))
        let actual = try #require(transform.apply(to: sphere).bounds)
        #expect(distanceBetween(box.min, actual.min) < 1e-4 && distanceBetween(box.max, actual.max) < 1e-4)
    }

    @Test func formatsFixWhatTheirSpecsFix() {
        let options = ExportOptions(unit: .millimeters, upAxis: .z)
        #expect(options.resolved(for: .glb).unit == .meters && options.resolved(for: .glb).upAxis == .y)
        #expect(options.resolved(for: .usdz).unit == .meters && options.resolved(for: .usdz).upAxis == .y)
        let yUp = ExportOptions(unit: .centimeters, upAxis: .y)
        #expect(yUp.resolved(for: .threeMF).upAxis == .z && yUp.resolved(for: .threeMF).unit == .centimeters)
        #expect(options.resolved(for: .stl) == options && options.resolved(for: .obj) == options)
    }

    @Test func formatFacts() {
        #expect(ExportFormat.allCases.map(\.displayName) == ["USDZ", "GLB", "OBJ", "STL", "3MF", "PLY"])
        #expect(ExportFormat.allCases.map(\.fileExtension) == ["usdz", "glb", "obj", "stl", "3mf", "ply"])
        #expect(ExportFormat.allCases.filter { !$0.requiresMesh } == [.ply])
        #expect(ExportFormat.allCases.filter(\.isMultiFile) == [.obj])
        #expect(ExportFormat.allCases.filter(\.carriesTexture) == [.usdz, .glb, .obj])
        #expect(ExportFormat.allCases.filter { !$0.hasPortableWriter } == [.usdz])
        #expect(Set(ExportFormat.allCases.map(\.typeIdentifier)).count == 6)
    }

    @Test func presetsMatchTheExportSheet() {
        #expect(ExportPreset.print3D.formats == [.threeMF, .stl])
        #expect(ExportPreset.arWeb.formats == [.usdz, .glb])
        #expect(ExportPreset.gameEditor.formats == [.glb, .obj])
        #expect(ExportPreset.pointCloud.formats == [.ply])
        #expect(ExportPreset.rawData.formats.isEmpty)
        #expect(ExportPreset.print3D.defaultOptions.unit == .millimeters && ExportPreset.print3D.defaultOptions.upAxis == .z)
        #expect(ExportPreset.arWeb.defaultOptions.textureSize == .twoK)
        // Defaults never contradict the formats' fixed values.
        for preset in ExportPreset.allCases {
            for format in preset.formats where format.fixedUpAxis != nil {
                #expect(preset.defaultOptions.resolved(for: format).upAxis == format.fixedUpAxis)
            }
        }
    }

    @Test func textureSizeKeepsAspectAndNeverEnlarges() {
        #expect(TextureSize.twoK.targetPixelSize(width: 8192, height: 4096) == (2048, 1024))
        #expect(TextureSize.fourK.targetPixelSize(width: 2048, height: 2048) == (2048, 2048))
        #expect(TextureSize.original.targetPixelSize(width: 8192, height: 8192) == (8192, 8192))
        #expect(TextureSize.oneK.targetPixelSize(width: 3000, height: 1) == (1024, 1))
    }

    @Test func optionsRoundTripThroughCodable() throws {
        let options = ExportOptions(unit: .inches, upAxis: .z, centerAtOrigin: false, textureSize: .fourK, targetTriangleCount: 120_000)
        let decoded = try JSONDecoder().decode(ExportOptions.self, from: JSONEncoder().encode(options))
        #expect(decoded == options)
    }
}

private func distanceBetween(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
    ((a - b) * (a - b)).sum().squareRoot()
}

@Suite("Export file names")
struct ExportFileNameTests {
    @Test func theDesignExample() {
        #expect(ExportFileName.make(from: "Керамічна ваза") == "keramichna-vaza")
        #expect(ExportFileName.make(from: "Керамічна ваза", format: .usdz) == "keramichna-vaza.usdz")
    }

    /// Examples from the 2010 resolution's table.
    @Test(arguments: [
        ("Алушта", "alushta"), ("Андрій", "andrii"), ("Борщагівка", "borshchahivka"), ("Вінниця", "vinnytsia"),
        ("Гадяч", "hadiach"), ("Згурський", "zghurskyi"), ("Ґалаґан", "galagan"), ("Ґорґани", "gorgany"),
        ("Донецьк", "donetsk"), ("Рівне", "rivne"), ("Есмань", "esman"), ("Єнакієве", "yenakiieve"),
        ("Гаєвич", "haievych"), ("Короп'є", "koropie"), ("Житомир", "zhytomyr"), ("Закарпаття", "zakarpattia"),
        ("Медвин", "medvyn"), ("Іванків", "ivankiv"), ("Їжакевич", "yizhakevych"), ("Кадиївка", "kadyivka"),
        ("Мар'їне", "marine"), ("Йосипівка", "yosypivka"), ("Стрий", "stryi"), ("Олексій", "oleksii"),
        ("Київ", "kyiv"), ("Миколаїв", "mykolaiv"), ("Наталія", "nataliia"), ("Одеса", "odesa"),
        ("Решетилівка", "reshetylivka"), ("Тернопіль", "ternopil"), ("Ужгород", "uzhhorod"), ("Уляна", "uliana"),
        ("Харків", "kharkiv"), ("Біла Церква", "bila-tserkva"), ("Чернівці", "chernivtsi"), ("Шостка", "shostka"),
        ("Щербухи", "shcherbukhy"), ("Гоща", "hoshcha"), ("Юрій", "yurii"), ("Корюківка", "koriukivka"),
        ("Яготин", "yahotyn"), ("Костянтин", "kostiantyn"), ("Знам'янка", "znamianka"), ("Феодосія", "feodosiia"),
        ("Розгон", "rozghon"), ("Згорани", "zghorany"),
    ])
    func officialTable(_ ukrainian: String, _ latin: String) {
        #expect(ExportFileName.make(from: ukrainian) == latin)
    }

    @Test func wordStartsRestartTheInitialForms() {
        #expect(ExportFileName.make(from: "стара ялинка") == "stara-yalynka")
        #expect(ExportFileName.make(from: "Мар’яна і Юлія") == "mariana-i-yuliia")  // typographic apostrophe
    }

    @Test func safeOnEveryFileSystem() {
        #expect(ExportFileName.make(from: "  Ваза №3 / (фінал)!!  ") == "vaza-3-final")
        #expect(ExportFileName.make(from: "Café Crème") == "cafe-creme")
        #expect(ExportFileName.make(from: "my_scan.v2") == "my-scan-v2")
        #expect(ExportFileName.make(from: "") == "scan")
        #expect(ExportFileName.make(from: "🏺 …") == "scan")
        #expect(ExportFileName.make(from: "CON") == "con-scan")
        // Cyrillic shared with Ukrainian follows the Ukrainian table (и → y).
        #expect(ExportFileName.make(from: "Объёмный эскиз") == "obyomnyi-eskyz")
    }

    @Test func longTitlesAreCutAtAWordBoundary() {
        let name = ExportFileName.make(from: String(repeating: "Керамічна ваза ", count: 10))
        #expect(name.count <= ExportFileName.maxLength)
        #expect(!name.hasSuffix("-") && name.hasPrefix("keramichna-vaza-keramichna"))
        #expect(name.hasSuffix("vaza") || name.hasSuffix("keramichna"))
    }

    @Test func isIdempotent() {
        for title in ["Керамічна ваза", "Café", "CON", "a--b"] {
            let once = ExportFileName.make(from: title)
            #expect(ExportFileName.make(from: once) == once)
        }
    }
}
