import Foundation

/// The copy of the voluntary supporter purchase: the Support screen, its rows in Settings and About,
/// the library's one prompt, the supporters' section and its roadmap (docs/dev/support-purchase.md).
/// Source `en`, `uk` in the String Catalog table `Support` (App/Support/Support.xcstrings). The price
/// is never here: it comes from StoreKit.
///
/// Add a string here, to `all` and to the catalog: SupportStringsTests fail otherwise.
enum SupportL10n {
    /// Each resource names the table literally, so Xcode's string extraction files it here too.
    static let table = "Support"

    // Rows (S23, S25) and the screen's title
    static var supportProject: LocalizedStringResource { LocalizedStringResource("Support the project", table: "Support") }
    static var youSupport: LocalizedStringResource { LocalizedStringResource("You support Lidarka ♥", table: "Support") }
    static var aboutDetail: LocalizedStringResource {
        LocalizedStringResource("A one-time, voluntary contribution. Every core feature stays free.", table: "Support")
    }

    // Support screen
    static var pitch: LocalizedStringResource {
        LocalizedStringResource(
            "Lidarka is free for everyone, and it stays that way. Every core feature works without buying anything. If Lidarka is useful to you, a one-time contribution helps the project grow: new scan modes, AI tools to clean up and complete models.",
            table: "Support")
    }
    static func supportFor(_ price: String) -> LocalizedStringResource {
        LocalizedStringResource("Support · \(price)", table: "Support")
    }
    static var restore: LocalizedStringResource { LocalizedStringResource("Restore purchases", table: "Support") }
    static var smallPrint: LocalizedStringResource {
        LocalizedStringResource(
            "A one-time purchase that supports development. Every core feature stays free.", table: "Support")
    }
    /// Under the pitch, for someone who hasn't supported yet: what supporters see, and nothing to come.
    static var supportersSee: LocalizedStringResource {
        LocalizedStringResource("Supporters see the roadmap and can suggest a feature.", table: "Support")
    }
    static var loadingPrice: LocalizedStringResource { LocalizedStringResource("Loading the price…", table: "Support") }
    static var unavailableTitle: LocalizedStringResource {
        LocalizedStringResource("Support isn't available right now", table: "Support")
    }
    static var unavailableMessage: LocalizedStringResource {
        LocalizedStringResource("The App Store didn't answer. Everything in Lidarka works without it.", table: "Support")
    }
    static var tryAgain: LocalizedStringResource { LocalizedStringResource("Try again", table: "Support") }
    static var pendingTitle: LocalizedStringResource { LocalizedStringResource("Waiting for approval", table: "Support") }
    static var pendingMessage: LocalizedStringResource {
        LocalizedStringResource("Someone in your family needs to approve the purchase. We'll say thanks as soon as they do.", table: "Support")
    }
    static var thanksTitle: LocalizedStringResource {
        LocalizedStringResource("Thank you! You support Lidarka.", table: "Support")
    }
    static var thanksMessage: LocalizedStringResource {
        LocalizedStringResource("Your contribution goes into what comes next.", table: "Support")
    }
    static var purchaseFailedTitle: LocalizedStringResource {
        LocalizedStringResource("Couldn't complete the purchase", table: "Support")
    }
    static var checkConnection: LocalizedStringResource {
        LocalizedStringResource("Check the connection and try again.", table: "Support")
    }
    static var unverifiedTitle: LocalizedStringResource {
        LocalizedStringResource("The App Store couldn't confirm the purchase", table: "Support")
    }
    static var unverifiedMessage: LocalizedStringResource {
        LocalizedStringResource("If you were charged, tap Restore purchases.", table: "Support")
    }
    static var restoreFailedTitle: LocalizedStringResource {
        LocalizedStringResource("Couldn't restore purchases", table: "Support")
    }
    static var nothingToRestore: LocalizedStringResource {
        LocalizedStringResource("No purchases to restore", table: "Support")
    }

    // The supporter's badge (the library's header) and Settings' first section
    /// The same in every language: the badge reads «SUPPORTER ♥» in English and Ukrainian.
    static var badge: LocalizedStringResource { LocalizedStringResource("SUPPORTER ♥", table: "Support") }
    /// VoiceOver's name for the badge.
    static var badgeLabel: LocalizedStringResource {
        LocalizedStringResource("Lidarka supporter, thank you", table: "Support")
    }
    static var badgeHint: LocalizedStringResource {
        LocalizedStringResource("Opens For supporters", table: "Support")
    }
    /// Settings, after the badge: «SUPPORTER ♥ · Дякуємо за підтримку».
    static var thanksForSupport: LocalizedStringResource {
        LocalizedStringResource("Thank you for your support", table: "Support")
    }

    // The supporters' section: a supporter's «Підтримати проєкт»
    static var forSupporters: LocalizedStringResource { LocalizedStringResource("For supporters", table: "Support") }
    static var experimentalFeatures: LocalizedStringResource {
        LocalizedStringResource("Experimental features", table: "Support")
    }
    /// No experimental feature is in this build: one calm line, no future feature named.
    static var experimentalAppearHere: LocalizedStringResource {
        LocalizedStringResource("Experimental features will appear here", table: "Support")
    }
    static var suggestFeature: LocalizedStringResource { LocalizedStringResource("Suggest a feature", table: "Support") }
    static var suggestFeatureDetail: LocalizedStringResource {
        LocalizedStringResource("An email to the developer from your own mail app. Lidarka sends nothing itself.", table: "Support")
    }
    /// No mail account and no mail app: the address to copy.
    static var writeTo: LocalizedStringResource {
        LocalizedStringResource("No mail app is set up. Write to this address:", table: "Support")
    }
    static var copyAddress: LocalizedStringResource { LocalizedStringResource("Copy the address", table: "Support") }
    static var addressCopied: LocalizedStringResource { LocalizedStringResource("Address copied", table: "Support") }
    /// The feature request's subject and prompt; the footer (version, build, commit, device) is not translated.
    static var mailSubject: LocalizedStringResource { LocalizedStringResource("Lidarka: feature request", table: "Support") }
    static var mailPrompt: LocalizedStringResource {
        LocalizedStringResource("Which feature would you like in Lidarka, and what would you use it for?", table: "Support")
    }
    static var roadmap: LocalizedStringResource { LocalizedStringResource("Roadmap", table: "Support") }
    static var roadmapNote: LocalizedStringResource {
        LocalizedStringResource(
            "This is a plan, not a promise: it changes as we go. It isn't what your support buys: every regular feature stays free for everyone.",
            table: "Support")
    }
    static var stageNow: LocalizedStringResource { LocalizedStringResource("Now", table: "Support") }
    static var stageNext: LocalizedStringResource { LocalizedStringResource("Next", table: "Support") }
    static var stageLater: LocalizedStringResource { LocalizedStringResource("Later", table: "Support") }

    // The library's prompt (S04)
    static var promptTitle: LocalizedStringResource {
        LocalizedStringResource("Enjoying Lidarka? Support the project", table: "Support")
    }
    static var learnMore: LocalizedStringResource { LocalizedStringResource("Learn more", table: "Support") }

    /// Every resource above, functions with sample arguments: the tests walk this list.
    static var all: [LocalizedStringResource] {
        [
            supportProject, youSupport, aboutDetail, pitch, supportFor("4,99 $"), restore, smallPrint, supportersSee,
            loadingPrice, unavailableTitle, unavailableMessage, tryAgain, pendingTitle, pendingMessage, thanksTitle,
            thanksMessage, purchaseFailedTitle, checkConnection, unverifiedTitle, unverifiedMessage, restoreFailedTitle,
            nothingToRestore, badge, badgeLabel, badgeHint, thanksForSupport, forSupporters, experimentalFeatures,
            experimentalAppearHere, suggestFeature, suggestFeatureDetail, writeTo, copyAddress, addressCopied,
            mailSubject, mailPrompt, roadmap, roadmapNote, stageNow, stageNext, stageLater, promptTitle, learnMore,
        ]
    }

    /// Resources that read the same in English and Ukrainian on purpose.
    static var sameInEveryLanguage: [LocalizedStringResource] { [badge] }
}
