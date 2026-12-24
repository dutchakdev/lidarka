#if DEBUG || LIDARKA_INTERNAL
import Foundation
import ScanCore
import UIKit
import os

/// The screenshot mode (docs/dev/screenshots.md): an internal tool, compiled out of App Store
/// builds with the rest of `App/Internal`. The launch arguments, as the UI tests
/// (`ScreenshotTests/`) pass them:
///
///     -LKScreenshotFixture light|dark   seeds the fixture library and pins what the screens show
///     -LKScreenshotRoute <screen>       opens that screen at once (`Route`; default: library)
///     -LKScreenshotSupporter yes        a supporter of `supporterTiers` (HERO ♥ badge, «Для підтримувачів»
///                                       with the tiers); default: not yet
///     -LKScreenshotAI no                the 1.0 variant without AI cleanup (`ReleaseScope.screenshotVariant`,
///                                       Debug builds); default: as built
///
/// The seed pins the appearance (the in-app setting), the dates (a fixed «now» and the Kyiv
/// time zone) and the fixture's names in the app's language (`-AppleLanguages (uk)` or `(en)`);
/// every other setting goes back to its default. The library lives in its own folder,
/// `tmp/ScreenshotFixture`, wiped and written again at each launch: the real library
/// (`Documents/Scans`) is never read or touched. Processing is a stand-in held at 42 %, the
/// device can scan (the Simulator has no LiDAR) except on the `limited` screen, nothing asks
/// for a permission, and StoreKit is never asked: the support screen offers the four tiers at
/// `tierPrices` to someone who hasn't supported yet, or shows a supporter «Для підтримувачів».
enum ScreenshotFixture {
    static let fixtureFlag = "-LKScreenshotFixture"
    static let routeFlag = "-LKScreenshotRoute"
    static let supporterFlag = "-LKScreenshotSupporter"

    enum Appearance: String, CaseIterable, Sendable {
        case light, dark
    }

    /// The screens a launch can open directly. The raw values are the screenshot names' last part.
    enum Route: String, CaseIterable, Sendable {
        case library, details, viewer, export, settings, about, processing
        case onboarding1, onboarding2, onboarding3
        /// S27: the library of a device without LiDAR.
        case limited
        /// «Підтримати проєкт» with the four tiers and their prices (`tierPrices`): the In-App
        /// Purchases' review screenshot.
        case support
        /// «Родмап»: the supporters' roadmap (with `-LKScreenshotSupporter yes`).
        case roadmap
        /// «AI-обробка» in the viewer of «Синій диван» (`FixtureAICleanup`): a supporter sees the
        /// finished run («Предмет вирізано»), someone else the early access.
        case ai
        /// «Синій диван»'s details at «Версії моделі»: the original and the AI version, current.
        case versions
        /// «План» of «Вітальня» from above, cut at 1.2 m.
        case plan
        /// The editor's «Масштаб» on the vase with two points marked.
        case scale
        /// «3D із фото» with a dozen photos picked.
        case photos
        /// Its camera with a dozen slots filled (`FixturePhotoCamera`).
        case camera
        /// The viewer of a model from photos whose size isn't set (`FixtureLibrary.fromPhotos`).
        case unsized

        /// The library has a model from photos too (only here).
        var showsPhotoModel: Bool { self == .unsized }

        /// The library has «Синій диван» too (only here: the other screens stay as they were).
        var showsAICleanup: Bool { self == .ai || self == .versions }

        var onboardingPage: Int? {
            switch self {
            case .onboarding1: 0
            case .onboarding2: 1
            case .onboarding3: 2
            default: nil
            }
        }
    }

    struct Request: Equatable, Sendable {
        var appearance: Appearance
        var route: Route
        /// The person supports Lidarka (`-LKScreenshotSupporter yes`) with `supporterTiers`: the
        /// library's HERO ♥ badge, Settings' «HERO ♥ · Дякуємо за підтримку», «Для підтримувачів» in
        /// place of the offer (Patron and Hero marked theirs), the roadmap.
        var supporter = false
    }

    /// What the app starts with in this mode (`LidarkaApp.init`).
    struct Launch {
        var library: LibraryModel
        var probe: DeviceProbe
        var processing: ProcessingRunner
        var start: AppStart
    }

    /// This launch's request, or nil: the app runs as usual.
    static let request: Request? = parse(ProcessInfo.processInfo.arguments)

    /// The fixture's «now»: 16:30 on 5 December 2026, Kyiv time (14:30 UTC).
    static let now = Date(timeIntervalSince1970: 1_796_481_000)
    static let timeZone = TimeZone(identifier: "Europe/Kyiv") ?? .gmt

    /// `AppClock` reads it: the pinned «now» in this mode, else nil.
    static let pinnedNow: Date? = request == nil ? nil : now

    /// Each tier's price in cents, as in `App/Lidarka.storekit` and App Store Connect. UI tests launch
    /// the app without StoreKit Test (xcodebuild doesn't hand a scheme's or a test plan's StoreKit
    /// configuration to an app that XCUITest launches), so this mode shows the offer itself
    /// (`SupportStore.showScreenshotOffer`).
    static let tierPriceCents: [SupportTier: Int] = [.patron: 99, .supporter: 499, .hero: 999, .magnate: 9_900]

    /// The fixture supporter's tiers: a Patron who moved up to Hero, so the badge reads HERO ♥ and
    /// two tiers are marked theirs.
    static let supporterTiers: Set<SupportTier> = [.patron, .hero]

    /// A price as StoreKit shows a USD price in the app's language: «$9.99», «9,99 $».
    static func price(cents: Int, locale: Locale = .current) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: "USD").presentation(.narrow).locale(locale))
    }

    /// Every tier's price in the app's language.
    static func tierPrices(locale: Locale = .current) -> [SupportTier: String] {
        tierPriceCents.mapValues { price(cents: $0, locale: locale) }
    }

    static let logger = Logger(subsystem: "com.dutchakdev.lidarka", category: "screenshots")

    static func parse(_ arguments: [String]) -> Request? {
        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
            return arguments[index + 1]
        }
        guard let raw = value(after: fixtureFlag), let appearance = Appearance(rawValue: raw) else { return nil }
        let route = value(after: routeFlag).flatMap(Route.init(rawValue:)) ?? .library
        return Request(appearance: appearance, route: route, supporter: value(after: supporterFlag) == "yes")
    }

    /// Seeds the fixture and returns what the app starts with; nil without the launch argument.
    /// The supporter store never asks StoreKit here: it shows the offer of someone who hasn't
    /// supported yet, at `tierPrices`, or a supporter's section.
    @MainActor
    static func launch(support: SupportStore) -> Launch? {
        guard let request else { return nil }
        pinTime()
        pinSettings(request)
        if request.supporter {
            support.showScreenshotSupporter(owned: supporterTiers, prices: tierPrices())
        } else {
            support.showScreenshotOffer(prices: tierPrices())
        }

        let real = DeviceProbe.current()
        let limited = request.route == .limited
        let probe = DeviceProbe(
            model: real.model, systemVersion: real.systemVersion,
            capabilities: DeviceCapabilities(
                hasLiDAR: !limited, supportsObjectCapture: !limited, supportsRoomPlan: !limited,
                supportsNativeSplatRendering: true))

        let root = FileManager.default.temporaryDirectory.appending(path: "ScreenshotFixture", directoryHint: .isDirectory)
        let scans = root.appending(path: "Scans", directoryHint: .isDirectory)
        var opening = Self.start(for: request.route)
        do {
            if FileManager.default.fileExists(atPath: root.path) {
                try FileManager.default.removeItem(at: root)
            }
            try FileManager.default.createDirectory(at: scans, withIntermediateDirectories: true)
            let device = CaptureDevice(model: real.model, systemVersion: real.systemVersion, tier: .full)
            try FixtureLibrary.seed(
                in: scans, scans: limited ? FixtureLibrary.limited : FixtureLibrary.full, device: device,
                language: FixtureLibrary.Language.current)
            if request.route.showsPhotoModel {
                try FixtureLibrary.seed(
                    in: scans, scans: [FixtureLibrary.fromPhotos], device: device, language: FixtureLibrary.Language.current)
            }
            if request.route == .photos || request.route == .camera {
                opening.photos = try FixtureLibrary.photoSamples(
                    in: root.appending(path: "Photos", directoryHint: .isDirectory))
            }
            if request.route.showsAICleanup {
                let run = try FixtureAICleanup.seed(in: scans, device: device, language: FixtureLibrary.Language.current)
                // Only a supporter can have run it; someone else sees the early access.
                if request.supporter { opening.aiCleanup?.result = run }
            }
        } catch {
            logger.error("screenshots: the fixture could not be written: \(String(describing: error), privacy: .public)")
        }

        let library = LibraryModel(root: scans, readDeviceStorage: {
            DeviceStorage(total: 256_000_000_000, available: 118_400_000_000)
        })
        let processing = FixtureProcessing.runner(
            root: scans, journal: root.appending(path: "Processing", directoryHint: .isDirectory))
        return Launch(library: library, probe: probe, processing: processing, start: opening)
    }

    /// The start screen of a route; the viewer never turns the model (a still screenshot).
    static func start(for route: Route) -> AppStart {
        var start = AppStart(turntable: false)
        let vase = FixtureLibrary.vaseID
        switch route {
        case .library, .limited: break
        case .details: start.details = vase
        case .viewer: start.path = [.viewer(vase)]
        case .export:
            start.path = [.viewer(vase)]
            start.export = vase
        case .settings: start.path = [.settings]
        case .about: start.path = [.settings, .about]
        case .support: start.path = [.settings, .support]
        case .roadmap: start.path = [.settings, .support, .roadmap]
        case .ai:
            start.path = [.viewer(FixtureAICleanup.sofaID)]
            start.aiCleanup = AICleanupStart(scan: FixtureAICleanup.sofaID)
        case .versions:
            start.details = FixtureAICleanup.sofaID
            start.detailsShowsVersions = true
        case .processing: start.path = [.processing]
        case .plan:
            start.path = [.viewer(FixtureLibrary.roomID)]
            start.plan = FixtureLibrary.roomID
        case .scale:
            start.path = [.viewer(vase)]
            start.scale = vase
            start.scaleMarks = FixtureLibrary.vaseMarks
        case .photos: break  // `launch` adds the pictures
        case .camera: start.showsPhotoCamera = true
        case .unsized: start.path = [.viewer(FixtureLibrary.fromPhotos.id)]
        case .onboarding1, .onboarding2, .onboarding3: start.onboardingPage = route.onboardingPage ?? 0
        }
        return start
    }

    /// Kyiv time for every formatter, so «Сьогодні 14:32» reads the same on any Mac.
    private static func pinTime() {
        setenv("TZ", timeZone.identifier, 1)
        NSTimeZone.resetSystemTimeZone()
        NSTimeZone.default = timeZone
    }

    /// Every setting back to its default, then onboarding and the appearance as the route needs.
    private static func pinSettings(_ request: Request) {
        let defaults = UserDefaults.standard
        if let domain = Bundle.main.bundleIdentifier {
            defaults.removePersistentDomain(forName: domain)
        }
        defaults.set(request.route.onboardingPage == nil, forKey: AppSettings.Key.onboardingDone)
        defaults.set(request.appearance.rawValue, forKey: AppSettings.Key.appearance)
        // The stand-in queue never asks; this keeps a live notifier from asking too.
        defaults.set(true, forKey: LocalNotifier.askedKey)
        // The library's support prompt stays out of the screenshots: closed for good.
        defaults.set(SupportPrompt.maxDismissals, forKey: AppSettings.Key.supportPromptDismissals)
    }
}
#endif
