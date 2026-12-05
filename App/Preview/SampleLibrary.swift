#if DEBUG
import Foundation
import ScanCore
import SwiftUI

/// A seeded library on disk for `#Preview`s and the app tests: one scan per state the library
/// shows (sheet 3's examples). Debug builds only; release builds never see sample data.
enum SampleLibrary {
    /// Fixed so previews and tests read the same dates.
    static let now = Date(timeIntervalSince1970: 1_796_486_400)  // 2026-12-05 16:00 UTC

    struct Sample {
        var name: String
        var mode: CaptureMode
        var status: ScanStatus
        var daysAgo: Double
        var frames: Int
        var model: ModelQuality?
        var failure: String?
    }

    static let samples: [Sample] = [
        Sample(name: "Голова, етюд", mode: .object, status: .processing, daysAgo: 0, frames: 186, model: nil),
        Sample(name: "Керамічна ваза", mode: .object, status: .ready, daysAgo: 17, frames: 186, model: .max),
        Sample(name: "Настільна лампа", mode: .object, status: .ready, daysAgo: 40, frames: 120, model: .onDevice),
        Sample(name: "Вітальня", mode: .room, status: .ready, daysAgo: 45, frames: 0, model: .onDevice),
        Sample(name: "Кросівок", mode: .object, status: .captured, daysAgo: 26, frames: 96, model: nil),
        Sample(name: "Чашка", mode: .object, status: .failed, daysAgo: 30, frames: 24, model: nil,
               failure: "reconstruction-failed"),
        Sample(name: "Стіл у саду", mode: .quickLidar, status: .ready, daysAgo: 60, frames: 0, model: .preview),
        Sample(name: "Скан 5 гру 14:32", mode: .object, status: .captured, daysAgo: 0, frames: 42, model: nil,
               failure: ScanFailure.captureInterrupted),
    ]

    /// Writes the samples into a new temporary folder and returns it. Frames and models are small
    /// placeholder files: sizes read as kilobytes.
    static func make(
        in root: URL = FileManager.default.temporaryDirectory
            .appending(path: "lk-sample-\(UUID().uuidString)", directoryHint: .isDirectory),
        samples: [Sample] = SampleLibrary.samples
    ) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for sample in samples {
            try write(sample, in: root)
        }
        return root
    }

    @discardableResult
    static func write(_ sample: Sample, in root: URL) throws -> ScanBundle {
        let created = now.addingTimeInterval(-sample.daysAgo * 86_400 - 3_600)
        var manifest = ScanManifest(
            name: sample.name, createdAt: created, mode: sample.mode,
            device: CaptureDevice(model: "iPhone19,2", systemVersion: "27.2", tier: .full),
            status: sample.status,
            capture: sample.frames > 0 && sample.failure != ScanFailure.captureInterrupted
                ? CaptureStats(frames: sample.frames, passes: 3, durationSeconds: 312) : nil,
            failure: sample.failure.map { ScanFailure(code: $0, at: created) })
        let bundle = try ScanBundle.create(in: root, manifest: manifest)
        for index in 0..<sample.frames {
            try Data(count: 2_048).write(to: bundle.imagesURL.appending(path: String(format: "%04d.heic", index)))
        }
        if let quality = sample.model {
            let entry = ModelEntry(
                path: bundle.newModelPath(quality: quality, fileExtension: "usdz", existing: []),
                quality: quality, pipelineVersion: "1.2.0", createdAt: created,
                triangles: 248_316, dimensionsMillimetres: Dimensions(x: 144, y: 144, z: 246),
                accuracyMillimetres: quality == .max ? 2 : 4, textureSize: 4_096)
            try Data(count: 16_384).write(to: bundle.url(of: entry))
            manifest.models = [entry]
            try bundle.write(manifest)
        }
        return bundle
    }

    /// A library model over a fresh sample library, for previews.
    @MainActor
    static func model() -> LibraryModel {
        let root = (try? make()) ?? FileManager.default.temporaryDirectory
        return LibraryModel(root: root, readDeviceStorage: {
            DeviceStorage(total: 128_000_000_000, available: 1_800_000_000)
        })
    }

    static let fullProbe = DeviceProbe(
        model: "iPhone19,2", systemVersion: "27.2",
        capabilities: DeviceCapabilities(
            hasLiDAR: true, supportsObjectCapture: true, supportsRoomPlan: true, supportsNativeSplatRendering: true))

    static let limitedProbe = DeviceProbe(
        model: "iPhone18,4", systemVersion: "27.2",
        capabilities: DeviceCapabilities(
            hasLiDAR: false, supportsObjectCapture: false, supportsRoomPlan: false, supportsNativeSplatRendering: true))
}

#Preview("Library") {
    LibraryScreen()
        .environment(SampleLibrary.model())
        .environment(\.deviceProbe, SampleLibrary.fullProbe)
}

#Preview("Library · dark") {
    LibraryScreen()
        .environment(SampleLibrary.model())
        .environment(\.deviceProbe, SampleLibrary.fullProbe)
        .preferredColorScheme(.dark)
}

#Preview("Library · empty") {
    LibraryScreen()
        .environment(LibraryModel(root: (try? SampleLibrary.make(samples: [])) ?? FileManager.default.temporaryDirectory))
        .environment(\.deviceProbe, SampleLibrary.fullProbe)
}

#Preview("Library · limited (S27)") {
    LibraryScreen()
        .environment(SampleLibrary.model())
        .environment(\.deviceProbe, SampleLibrary.limitedProbe)
}

#Preview("Library · AX5") {
    LibraryScreen()
        .environment(SampleLibrary.model())
        .environment(\.deviceProbe, SampleLibrary.fullProbe)
        .dynamicTypeSize(.accessibility5)
}

#Preview("Onboarding") {
    OnboardingView(probe: SampleLibrary.fullProbe) {}
}

#Preview("Onboarding · no LiDAR") {
    OnboardingView(probe: SampleLibrary.limitedProbe) {}
}

#Preview("Details") {
    @Previewable @State var model = SampleLibrary.model()
    Color.clear
        .sheet(isPresented: .constant(true)) {
            if let item = model.items.first(where: { $0.manifest.name == "Керамічна ваза" }) {
                ScanDetailsSheet(id: item.id)
            }
        }
        .environment(model)
        .task { await model.refresh() }
}

#Preview("Settings") {
    NavigationStack {
        SettingsScreen()
    }
    .environment(SampleLibrary.model())
    .environment(\.deviceProbe, SampleLibrary.fullProbe)
}

#Preview("Storage") {
    let model = SampleLibrary.model()
    NavigationStack {
        StorageScreen(library: model.library)
    }
    .environment(model)
}

#Preview("About") {
    NavigationStack {
        AboutScreen(version: "1.0", build: "202612051432")
    }
}
#endif
