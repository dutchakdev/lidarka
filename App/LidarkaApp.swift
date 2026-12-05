import SwiftUI

@main
struct LidarkaApp: App {
    @State private var library: LibraryModel
    @State private var probe: DeviceProbe
    @State private var processing: ProcessingRunner
    @State private var support: SupportStore
    private let start: AppStart

    init() {
        AppSession.begin()
        // The on-device journal and MetricKit (docs/dev/diagnostics.md), before anything logs.
        AppDiagnostics.start()
        let support = SupportStore()
        _support = State(initialValue: support)
        #if DEBUG || LIDARKA_INTERNAL
        // Internal builds only: the screenshot mode's fixture library, start screen and supporter
        // offer, without StoreKit.
        if let fixture = ScreenshotFixture.launch(support: support) {
            _library = State(initialValue: fixture.library)
            _probe = State(initialValue: fixture.probe)
            _processing = State(initialValue: fixture.processing)
            start = fixture.start
            return
        }
        #endif
        // The supporter purchase listens to Transaction.updates from launch (docs/dev/support-purchase.md).
        support.start()
        _library = State(initialValue: LibraryModel(root: LibraryLocation.scans))
        _probe = State(initialValue: DeviceProbe.current())
        _processing = State(initialValue: ProcessingRunner.live(root: LibraryLocation.scans))
        start = AppStart()
    }

    var body: some Scene {
        WindowGroup {
            RootView(library: library, probe: probe, processing: processing, support: support, start: start)
        }
    }
}
