import SwiftUI

@main
struct LidarkaApp: App {
    @State private var library: LibraryModel
    @State private var probe: DeviceProbe
    @State private var processing: ProcessingRunner
    private let start: AppStart

    init() {
        #if DEBUG || LIDARKA_INTERNAL
        // Internal builds only: the screenshot mode's fixture library and start screen.
        if let fixture = ScreenshotFixture.launch() {
            _library = State(initialValue: fixture.library)
            _probe = State(initialValue: fixture.probe)
            _processing = State(initialValue: fixture.processing)
            start = fixture.start
            return
        }
        #endif
        _library = State(initialValue: LibraryModel(root: LibraryLocation.scans))
        _probe = State(initialValue: DeviceProbe.current())
        _processing = State(initialValue: ProcessingRunner.live(root: LibraryLocation.scans))
        start = AppStart()
    }

    var body: some Scene {
        WindowGroup {
            RootView(library: library, probe: probe, processing: processing, start: start)
        }
    }
}
