import Foundation
import Testing
@testable import ScanCore

@Suite("Support prompt: one gentle banner, never a nag")
struct SupportPromptTests {
    static let now = Date(timeIntervalSince1970: 1_796_000_000)
    static let day: TimeInterval = 86_400

    static func context(
        models: Int = 3, firstSession: Bool = false, busy: Bool = false, canOffer: Bool = true
    ) -> SupportPrompt.Context {
        SupportPrompt.Context(ownReadyModels: models, isFirstSession: firstSession, isBusy: busy, canOffer: canOffer)
    }

    @Test func showsAtThreeOwnReadyModels() {
        let memory = SupportPrompt.Memory()
        #expect(!SupportPrompt.shouldShow(memory, Self.context(models: 2), now: Self.now))
        #expect(SupportPrompt.shouldShow(memory, Self.context(models: 3), now: Self.now))
        #expect(SupportPrompt.shouldShow(memory, Self.context(models: 12), now: Self.now))
    }

    @Test func neverInTheFirstSessionWhileBusyOrWithoutAnOffer() {
        let memory = SupportPrompt.Memory()
        #expect(!SupportPrompt.shouldShow(memory, Self.context(firstSession: true), now: Self.now))
        #expect(!SupportPrompt.shouldShow(memory, Self.context(busy: true), now: Self.now))
        // Product still loading or unavailable, or the person already supports Lidarka.
        #expect(!SupportPrompt.shouldShow(memory, Self.context(canOffer: false), now: Self.now))
    }

    @Test func aPurchaseEndsItForGoodEvenAfterARefund() {
        let memory = SupportPrompt.Memory(supported: true)
        #expect(!SupportPrompt.shouldShow(memory, Self.context(models: 50), now: Self.now))
    }

    @Test func closingHidesItAndItComesBackOnceAfterSixtyDaysOfScanning() {
        let first = SupportPrompt.dismissed(SupportPrompt.Memory(), ownReadyModels: 3, now: Self.now)
        #expect(first.dismissals == 1)
        #expect(first.readyModelsAtDismissal == 3)
        // Hidden right away, and for 60 days even with new scans.
        #expect(!SupportPrompt.shouldShow(first, Self.context(models: 3), now: Self.now))
        #expect(!SupportPrompt.shouldShow(first, Self.context(models: 9), now: Self.now + 59 * Self.day))
        // After 60 days only if they kept scanning.
        #expect(!SupportPrompt.shouldShow(first, Self.context(models: 3), now: Self.now + 60 * Self.day))
        #expect(SupportPrompt.shouldShow(first, Self.context(models: 4), now: Self.now + 60 * Self.day))
        #expect(SupportPrompt.shouldShow(first, Self.context(models: 4), now: Self.now + 400 * Self.day))
        // Still never in a busy moment.
        #expect(!SupportPrompt.shouldShow(first, Self.context(models: 4, busy: true), now: Self.now + 60 * Self.day))

        let second = SupportPrompt.dismissed(first, ownReadyModels: 4, now: Self.now + 60 * Self.day)
        #expect(second.dismissals == SupportPrompt.maxDismissals)
        #expect(!SupportPrompt.shouldShow(second, Self.context(models: 100), now: Self.now + 1_000 * Self.day))
    }

    @Test func aBrokenMemoryStaysQuiet() {
        // One dismissal without its date (a corrupted default): don't guess, stay hidden.
        let memory = SupportPrompt.Memory(dismissals: 1, lastDismissedAt: nil, readyModelsAtDismissal: 0)
        #expect(!SupportPrompt.shouldShow(memory, Self.context(models: 10), now: Self.now))
    }

    @Test func onlyOwnReadyModelsCount() {
        let device = CaptureDevice(model: "iPhone17,2", systemVersion: "26.0", tier: .full)
        let model = ModelEntry(
            path: "models/on-device.usdz", quality: .onDevice, pipelineVersion: "lidar-tsdf-1", createdAt: Self.now,
            triangles: 1_000, dimensionsMillimetres: Dimensions(x: 10, y: 10, z: 10), textureSize: 1_024)
        func scan(_ status: ScanStatus, origin: ScanOrigin? = nil, model: ModelEntry? = model) -> LibraryScan {
            let manifest = ScanManifest(
                name: "Scan", createdAt: Self.now, mode: .quickLidar, device: device, status: status,
                models: model.map { [$0] } ?? [], origin: origin)
            return LibraryScan(
                bundle: ScanBundle(root: URL(filePath: "/tmp/\(manifest.id)")), manifest: manifest,
                usage: ScanUsage(models: 0, raw: 0, other: 0), frameCount: 0, availableModel: model, hasThumbnail: false)
        }
        let items = [
            scan(.ready), scan(.ready),
            scan(.ready, origin: .demo),
            scan(.ready, origin: .imported(fileName: "chair.obj", format: "obj")),
            scan(.processing, model: nil), scan(.captured, model: nil), scan(.failed, model: nil),
            scan(.ready, model: nil),  // its model file is gone
        ]
        #expect(SupportPrompt.ownReadyModels(in: items) == 2)
    }
}
