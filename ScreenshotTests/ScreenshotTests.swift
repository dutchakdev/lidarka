import ScanCore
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
///
/// Two 1.0 variants (docs/dev/screenshots.md, «Два варіанти»): the screens as built, and the App
/// Store set once more with AI cleanup switched off (`-LKScreenshotAI no`, `-noai` at the end of the
/// name; light, portrait). A build without AI cleanup skips the AI screens.
final class ScreenshotTests: XCTestCase {
    enum Route: String {
        case library, details, viewer, export, settings, about, support, roadmap, processing
        case onboarding1, onboarding2, onboarding3, limited
        case ai, versions
        case plan, scale, photos, camera, unsized

        /// The least time to let the screen settle: the viewer loads a model, the export sheet
        /// waits for it, then slides up; the AI sheet too; the versions scroll into view.
        var settle: TimeInterval {
            switch self {
            case .viewer, .unsized, .photos, .camera: 4
            case .plan, .scale: 6
            case .export, .ai: 5
            case .details: 2.5
            case .versions: 3
            default: 1.5
            }
        }
    }

    enum Variant {
        /// As built (`ReleaseScope.current`): with AI cleanup while 1.0 has it.
        case asBuilt
        /// `-LKScreenshotAI no`: AI cleanup switched off for the launch; the name ends in `-noai`.
        case withoutAI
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
    @MainActor func testPlan() { shoot(.plan) }
    @MainActor func testScale() { shoot(.scale) }
    @MainActor func testPhotos() { shoot(.photos) }
    @MainActor func testPhotoCamera() { shoot(.camera) }
    @MainActor func testUnsized() { shoot(.unsized) }
    // A supporter (`-LKScreenshotSupporter yes`, Patron and Hero): the HERO ♥ badge, Settings' thanks, «Для
    // підтримувачів» and the roadmap. Design review only: the App Store set stays the non-supporter one.
    @MainActor func testLibrarySupporter() { shoot(.library, supporter: true) }
    @MainActor func testSettingsSupporter() { shoot(.settings, supporter: true) }
    @MainActor func testSupportSupporter() { shoot(.support, supporter: true) }
    @MainActor func testRoadmapSupporter() { shoot(.roadmap, supporter: true) }
    // AI cleanup (with it in the build): «Синій диван»'s finished run and its model versions.
    @MainActor func testAICleanupSupporter() throws {
        try Self.requireAICleanup()
        shoot(.ai, supporter: true)
    }
    @MainActor func testVersionsSupporter() throws {
        try Self.requireAICleanup()
        shoot(.versions, supporter: true)
    }
    // The 1.0 variant without AI cleanup: the App Store set, the purchase's review screenshot and
    // the supporters' section. Not the roadmap: by design it names AI as a plan.
    @MainActor func testLibraryWithoutAI() { shoot(.library, variant: .withoutAI) }
    @MainActor func testViewerWithoutAI() { shoot(.viewer, variant: .withoutAI) }
    @MainActor func testExportWithoutAI() { shoot(.export, variant: .withoutAI) }
    @MainActor func testDetailsWithoutAI() { shoot(.details, variant: .withoutAI) }
    @MainActor func testProcessingWithoutAI() { shoot(.processing, variant: .withoutAI) }
    @MainActor func testSupportWithoutAI() { shoot(.support, variant: .withoutAI) }
    @MainActor func testSupportSupporterWithoutAI() { shoot(.support, supporter: true, variant: .withoutAI) }

    /// The AI screens need AI cleanup in the build (`ReleaseScope.aiProcessing`): without it, skipped.
    private static func requireAICleanup() throws {
        guard ReleaseScope.current.aiProcessing else {
            throw XCTSkip("AI cleanup is not in this build (ReleaseScope.aiProcessing): no AI screens")
        }
    }

    // MARK: - Shooting

    @MainActor
    private func shoot(_ route: Route, supporter: Bool = false, variant: Variant = .asBuilt) {
        let device = Self.device
        // The variant without AI: the store's theme only (light), no landscape layout review.
        let appearances = variant == .withoutAI ? ["light"] : Self.appearances
        for locale in Self.locales {
            for appearance in appearances {
                capture(
                    route, supporter: supporter, variant: variant, device: device, locale: locale, appearance: appearance,
                    orientation: .portrait)
            }
        }
        if UIDevice.current.userInterfaceIdiom == .pad, variant == .asBuilt {
            capture(
                route, supporter: supporter, variant: variant, device: "\(device)-landscape", locale: "uk", appearance: "light",
                orientation: .landscapeLeft)
        }
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    private func capture(
        _ route: Route, supporter: Bool, variant: Variant, device: String, locale: String, appearance: String,
        orientation: UIDeviceOrientation
    ) {
        let name = "\(device)-\(locale)-\(appearance)-\(route.rawValue)\(supporter ? "-supporter" : "")"
            + (variant == .withoutAI ? "-noai" : "")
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
            if variant == .withoutAI {
                app.launchArguments += [ReleaseScope.screenshotAIFlag, "no"]
            }
            app.launchEnvironment = ["LK_SCREENSHOT_CACHE": Self.cacheToken, "TZ": "Europe/Kyiv"]
            app.launch()
            guard app.wait(for: .runningForeground, timeout: 60) else {
                XCTFail("\(name): the app did not come to the foreground")
                return
            }
            if route == .support, !supporter {
                // Shot anyway: the picture shows what came instead (the «unavailable» banner, the thanks).
                for tier in Self.tiers where !Self.priceButton(tier, in: app).waitForExistence(timeout: 20) {
                    XCTFail("\(name): no price button for the \(tier) tier (SupportStore.showScreenshotOffer)")
                }
            }
            if route == .library, supporter, !Self.supporterBadge(in: app).waitForExistence(timeout: 20) {
                XCTFail("\(name): no supporter's badge in the library's header")
            }
            if route == .support, supporter, !Self.suggestButton(in: app).waitForExistence(timeout: 20) {
                XCTFail("\(name): no «Suggest a feature» in the supporters' section")
            }
            if route == .ai, supporter, variant == .asBuilt, !Self.text(in: app, "Object cut out", "Предмет вирізано").waitForExistence(timeout: 60) {
                XCTFail("\(name): no «Object cut out» in the AI cleanup sheet")
            }
            if route == .versions, variant == .asBuilt, !Self.text(in: app, "AI: object cut out", "AI: вирізаний предмет").waitForExistence(timeout: 60) {
                XCTFail("\(name): no AI version in «Model versions»")
            }
            Thread.sleep(forTimeInterval: route.settle)
            if variant == .withoutAI, Self.aiCleanupText(in: app).exists {
                XCTFail("\(name): AI cleanup on a screen of the variant without it: «\(Self.aiCleanupText(in: app).label)»")
            }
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

    /// The support tiers, cheapest first.
    static let tiers = SupportTier.allCases.map(\.rawValue)

    /// A tier's price button on the offer: `SupportTiers.buyIdentifier`, whatever the language and the price.
    @MainActor
    private static func priceButton(_ tier: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["support.buy.\(tier)"]
    }

    /// The library header's badge: `SupporterHeaderBadge.identifier`, whatever the tier and the language.
    @MainActor
    private static func supporterBadge(in app: XCUIApplication) -> XCUIElement {
        app.buttons["support.badge"]
    }

    /// An element whose label starts with this, in English or Ukrainian: a text, or a row that
    /// combines its texts («Версії моделі»).
    @MainActor
    private static func text(in app: XCUIApplication, _ english: String, _ ukrainian: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", english, ukrainian)).firstMatch
    }

    /// Anything that names AI cleanup or its early access, in either language (as
    /// `ReleaseScopeTextTests.aiPatterns` does for the code).
    @MainActor
    private static func aiCleanupText(in app: XCUIApplication) -> XCUIElement {
        let names = ["AI cleanup", "AI-обробк", "early access", "ранній доступ", "Neural Engine", "AI: "]
        let format = names.map { _ in "label CONTAINS[c] %@" }.joined(separator: " OR ")
        return app.descendants(matching: .any).matching(NSPredicate(format: format, argumentArray: names)).firstMatch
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
