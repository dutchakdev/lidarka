import Foundation
import Testing
@testable import ScanCore

@Suite("Processing policy: holds and failure codes")
struct ProcessingPolicyTests {
    @Test func runsInTheForegroundWhenCoolAndPowered() {
        #expect(ProcessingPolicy.hold(ProcessingConditions(), starting: true) == nil)
        #expect(ProcessingPolicy.hold(ProcessingConditions(thermal: .serious), starting: true) == nil)
    }

    @Test func criticalHeatHoldsEvenAnOverride() {
        let hot = ProcessingConditions(thermal: .critical, isLowPowerMode: true, allowsLowPower: true)
        #expect(ProcessingPolicy.hold(hot, starting: true) == .thermal)
        #expect(ProcessingPolicy.hold(hot, starting: false) == .thermal)
    }

    @Test func lowPowerHoldsUnlessThePersonAllowsIt() {
        var conditions = ProcessingConditions(isLowPowerMode: true)
        #expect(ProcessingPolicy.hold(conditions, starting: true) == .lowPower)
        #expect(ProcessingPolicy.hold(conditions, starting: false) == .lowPower)
        conditions.allowsLowPower = true
        #expect(ProcessingPolicy.hold(conditions, starting: true) == nil)
    }

    @Test func theBackgroundNeedsAGPUTaskToStartButNotToGoOn() {
        for allowance in [BackgroundAllowance.none, .cpu] {
            let conditions = ProcessingConditions(isForeground: false, background: allowance)
            #expect(ProcessingPolicy.hold(conditions, starting: true) == .background)
            #expect(ProcessingPolicy.hold(conditions, starting: false) == nil)
        }
        #expect(ProcessingPolicy.hold(ProcessingConditions(isForeground: false, background: .gpu), starting: true) == nil)
    }

    @Test func backgroundFailuresWithoutGPUAreInterruptionsAFewTimes() {
        #expect(ProcessingPolicy.isInterruption(backgroundedWithoutGPU: true, interruptions: 0))
        #expect(ProcessingPolicy.isInterruption(backgroundedWithoutGPU: true, interruptions: ProcessingPolicy.maxInterruptions - 1))
        #expect(!ProcessingPolicy.isInterruption(backgroundedWithoutGPU: true, interruptions: ProcessingPolicy.maxInterruptions))
        #expect(!ProcessingPolicy.isInterruption(backgroundedWithoutGPU: false, interruptions: 0))
    }

    /// The codes are a contract with the manifests already on disk: they never change.
    @Test func failureCodesAreStable() {
        #expect(ProcessingFailureCode.allCases.map(\.rawValue) == [
            "reconstruction-failed", "not-enough-images", "out-of-memory", "interrupted", "insufficient-storage", "unsupported",
        ])
        #expect(ProcessingFailureCode(failure: ScanFailure(code: "not-enough-images", at: Date())) == .notEnoughImages)
        #expect(ProcessingFailureCode(failure: ScanFailure(code: ScanFailure.captureInterrupted, at: Date())) == nil)
        #expect(ProcessingFailureCode(failure: nil) == nil)
        #expect(ProcessingFailureCode.notEnoughImages.needsMoreShots)
        #expect(!ProcessingFailureCode.notEnoughImages.canRetry)
        #expect(!ProcessingFailureCode.unsupported.canRetry)
        #expect(ProcessingFailureCode.outOfMemory.canRetry)
    }

    @Test(arguments: [
        (ReconstructionErrorKind.unsupported, ReconstructionDiagnostics(), ProcessingFailureCode.unsupported),
        (.insufficientStorage, ReconstructionDiagnostics(sawMemoryWarning: true), .insufficientStorage),
        (.invalidImages, ReconstructionDiagnostics(), .notEnoughImages),
        (.other, ReconstructionDiagnostics(frames: 100), .reconstructionFailed),
        (.other, ReconstructionDiagnostics(frames: 100, stitchingIncomplete: true), .notEnoughImages),
        (.other, ReconstructionDiagnostics(frames: 100, invalidSamples: 30, skippedSamples: 20), .notEnoughImages),
        (.other, ReconstructionDiagnostics(frames: 100, invalidSamples: 30, skippedSamples: 19), .reconstructionFailed),
        (.other, ReconstructionDiagnostics(frames: 100, sawMemoryWarning: true), .outOfMemory),
    ])
    func errorsAreClassified(_ kind: ReconstructionErrorKind, _ diagnostics: ReconstructionDiagnostics, _ code: ProcessingFailureCode) {
        #expect(ProcessingFailureCode.classify(kind, diagnostics: diagnostics) == code)
    }

    @Test func noFramesMeansNoShare() {
        #expect(ReconstructionDiagnostics(frames: 0, invalidSamples: 3).unusableShare == 0)
    }
}
