import Foundation
import Testing
@testable import ScanCore

@Suite("scan.json manifest")
struct ScanManifestTests {
    // Whole seconds: the manifest stores times to the second.
    static let created = Date(timeIntervalSince1970: 1_796_000_000)

    static func sample(models: [ModelEntry] = []) -> ScanManifest {
        ScanManifest(
            id: UUID(uuidString: "6F1C2A3B-4D5E-4F60-8A9B-0C1D2E3F4A5B")!,
            name: "Mug",
            createdAt: created,
            mode: .object,
            device: CaptureDevice(model: "iPhone19,2", systemVersion: "27.2", tier: .full),
            models: models
        )
    }

    @Test func roundTrips() throws {
        let manifest = Self.sample(models: [
            ModelEntry(path: "models/model.usdz", quality: .onDevice, pipelineVersion: "oc-1", createdAt: Self.created),
        ])
        let decoded = try ScanManifest.decode(from: manifest.encoded())
        #expect(decoded == manifest)
    }

    @Test func writesStableSortedJSON() throws {
        let json = try #require(String(data: Self.sample().encoded(), encoding: .utf8))
        #expect(json.contains(#""mode" : "object""#))
        #expect(json.contains(#""schemaVersion" : 1"#))
        // Sorted keys: "createdAt" comes before "device", which comes before "id".
        let createdAt = try #require(json.range(of: "\"createdAt\""))
        let device = try #require(json.range(of: "\"device\""))
        #expect(createdAt.lowerBound < device.lowerBound)
    }

    @Test func ignoresUnknownKeysOfTheSameSchema() throws {
        var object = try #require(
            JSONSerialization.jsonObject(with: Self.sample().encoded()) as? [String: Any])
        object["addedByANewerBuild"] = ["anything": true]
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(try ScanManifest.decode(from: data) == Self.sample())
    }

    @Test(arguments: [0, 2, 99])
    func refusesAnUnknownSchemaVersion(version: Int) throws {
        var object = try #require(
            JSONSerialization.jsonObject(with: Self.sample().encoded()) as? [String: Any])
        object["schemaVersion"] = version
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: ScanManifestError.unsupportedSchemaVersion(version)) {
            try ScanManifest.decode(from: data)
        }
    }

    @Test(arguments: ["../outside.usdz", "/etc/passwd", "~/x.usdz", "models/../../x", "models//x", "./x", "", "a\\b"])
    func refusesAModelPathOutsideTheBundle(path: String) throws {
        let manifest = Self.sample(models: [
            ModelEntry(path: path, quality: .max, pipelineVersion: "oc-1", createdAt: Self.created),
        ])
        #expect(throws: ScanManifestError.invalidModelPath(path)) { try manifest.encoded() }
    }

    @Test(arguments: ["models/model.usdz", "model.stl", "models/lod/1.glb"])
    func acceptsRelativeModelPaths(path: String) {
        #expect(ScanManifest.isSafeRelativePath(path))
    }
}
