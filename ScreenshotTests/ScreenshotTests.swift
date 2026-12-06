import XCTest

/// The screenshot run (docs/dev/screenshots.md): every screen of the fixture library
/// (`App/Internal/ScreenshotFixture.swift`) in each language and appearance, one launch per
/// picture, attached to the result bundle as `<device>-<locale>-<appearance>-<screen>` (a supporter's
/// screens end in `-supporter`).
/// `scripts/ci/screens.sh` runs it on each Simulator and exports the PNGs.
///
/// The device's part of the name comes from `LK_SCREENS_DEVICE` (passed by screens.sh as
/// `TEST_RUNNER_LK_SCREENS_DEVICE`: `iphone69`, `ipad13`); without it, `iphone` or `ipad`. On an
/// iPad every screen is shot once more in landscape (`<device>-landscape`, Ukrainian, light) for
/// the layout review.
final class ScreenshotTests: XCTestCase {
    enum Route: String {
        case library, details, viewer, export, settings, about, support, roadmap, processing
        case onboarding1, onboarding2, onboarding3, limited

        /// The least time to let the screen settle: the viewer loads a model, the export sheet
        /// waits for it, then slides up.
        var settle: TimeInterval {
            switch self {
            case .viewer: 4
            case .export: 5
            case .details: 2.5
            default: 1.5
            }
        }
    }

    static let locales = ["uk", "en"]
    static let appearances = ["light", "dark"]
    /// One token per run: the app caches the fixture's models and thumbnails under it.
    private static let cacheToken = UUID().uuidString

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor func testLibrary() { shoot(.library) }
    @MainActor func testDetails() { shoot(.details) }
    @MainActor func testViewer() { shoot(.viewer) }
    @MainActor func testExport() { shoot(.export) }
    @MainActor func testSettings() { shoot(.settings) }
    @MainActor func testAbout() { shoot(.about) }
    @MainActor func testSupport() { shoot(.support) }
    @MainActor func testProcessing() { shoot(.processing) }
    @MainActor func testOnboarding1() { shoot(.onboarding1) }
    @MainActor func testOnboarding2() { shoot(.onboarding2) }
    @MainActor func testOnboarding3() { shoot(.onboarding3) }
    @MainActor func testLimited() { shoot(.limited) }
    // A supporter (`-LKScreenshotSupporter yes`): the SUPPORTER ♥ badge, Settings' thanks, «Для
    // підтримувачів» and the roadmap. Design review only: the App Store set stays the non-supporter one.
    @MainActor func testLibrarySupporter() { shoot(.library, supporter: true) }
    @MainActor func testSettingsSupporter() { shoot(.settings, supporter: true) }
    @MainActor func testSupportSupporter() { shoot(.support, supporter: true) }
    @MainActor func testRoadmapSupporter() { shoot(.roadmap, supporter: true) }

    // MARK: - Shooting

    @MainActor
    private func shoot(_ route: Route, supporter: Bool = false) {
        let device = Self.device
        for locale in Self.locales {
            for appearance in Self.appearances {
                capture(route, supporter: supporter, device: device, locale: locale, appearance: appearance, orientation: .portrait)
            }
        }
        if UIDevice.current.userInterfaceIdiom == .pad {
            capture(
                route, supporter: supporter, device: "\(device)-landscape", locale: "uk", appearance: "light",
                orientation: .landscapeLeft)
        }
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    private func capture(
        _ route: Route, supporter: Bool, device: String, locale: String, appearance: String, orientation: UIDeviceOrientation
    ) {
        let name = "\(device)-\(locale)-\(appearance)-\(route.rawValue)\(supporter ? "-supporter" : "")"
        XCTContext.runActivity(named: name) { activity in
            XCUIDevice.shared.orientation = orientation
            let app = XCUIApplication()
            app.launchArguments = [
                "-LKScreenshotFixture", appearance,
                "-LKScreenshotRoute", route.rawValue,
                "-LKScreenshotSupporter", supporter ? "yes" : "no",
                "-AppleLanguages", "(\(locale))",
                "-AppleLocale", locale == "uk" ? "uk_UA" : "en_US",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL",
            ]
            app.launchEnvironment = ["LK_SCREENSHOT_CACHE": Self.cacheToken, "TZ": "Europe/Kyiv"]
            app.launch()
            guard app.wait(for: .runningForeground, timeout: 60) else {
                XCTFail("\(name): the app did not come to the foreground")
                return
            }
            if route == .support, !supporter, !Self.priceButton(in: app).waitForExistence(timeout: 20) {
                // Shot anyway: the picture shows what came instead (the «unavailable» banner, the thanks).
                XCTFail("\(name): no «Support · <price>» button (SupportStore.showScreenshotOffer)")
            }
            if route == .library, supporter, !Self.supporterBadge(in: app).waitForExistence(timeout: 20) {
                XCTFail("\(name): no SUPPORTER ♥ badge in the library's header")
            }
            if route == .support, supporter, !Self.suggestButton(in: app).waitForExistence(timeout: 20) {
                XCTFail("\(name): no «Suggest a feature» in the supporters' section")
            }
            Thread.sleep(forTimeInterval: route.settle)
            let shot = Self.stableScreenshot()
            let attachment = orientation.isLandscape
                ? XCTAttachment(uniformTypeIdentifier: "public.png", name: name, payload: Self.upright(shot.image), userInfo: nil)
                : XCTAttachment(screenshot: shot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            activity.add(attachment)
            app.terminate()
        }
    }

    /// The offer's «Support · $4.99» / «Підтримати · 4,99 $»: the only button with the middle dot,
    /// whatever the language and the price.
    @MainActor
    private static func priceButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", " · ")).firstMatch
    }

    /// The library header's badge: its VoiceOver label, «Lidarka supporter, thank you» / «Підтримувач Lidarka, дякуємо».
    @MainActor
    private static func supporterBadge(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "Lidarka supporter", "Підтримувач Lidarka")).firstMatch
    }

    /// The supporters' section's «Suggest a feature» / «Запропонувати функцію».
    @MainActor
    private static func suggestButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "Suggest a feature", "Запропонувати функцію")).firstMatch
    }

    /// The screen once two shots in a row are the same (animations done, thumbnails loaded), or
    /// the last one after `timeout`.
    @MainActor
    private static func stableScreenshot(timeout: TimeInterval = 10) -> XCUIScreenshot {
        var last = XCUIScreen.main.screenshot()
        var lastData = last.pngRepresentation
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.6)
            let next = XCUIScreen.main.screenshot()
            let data = next.pngRepresentation
            if data == lastData { return next }
            last = next
            lastData = data
        }
        return last
    }

    /// A landscape shot comes as portrait pixels with an EXIF turn (orientation 8); this draws it
    /// the right way round, 8-bit sRGB, so its PNG is 2752 × 2064 for any viewer or script.
    @MainActor
    private static func upright(_ image: UIImage) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: image.size, format: format).pngData { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    @MainActor
    private static var device: String {
        let given = ProcessInfo.processInfo.environment["LK_SCREENS_DEVICE"] ?? ""
        if !given.isEmpty, given.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber) }) {
            return given
        }
        return UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
    }
}
