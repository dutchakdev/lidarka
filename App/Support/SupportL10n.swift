import Foundation

/// The copy of the voluntary supporter purchase: the Support screen, its rows in Settings and About,
/// the library's one prompt (docs/dev/support-purchase.md). Source `en`, `uk` in the String Catalog
/// table `Support` (App/Support/Support.xcstrings). The price is never here: it comes from StoreKit.
///
/// Add a string here, to `all` and to the catalog: SupportStringsTests fail otherwise.
enum SupportL10n {
    /// Each resource names the table literally, so Xcode's string extraction files it here too.
    static let table = "Support"

    // Rows (S23, S25) and the screen's title
    static var supportProject: LocalizedStringResource { LocalizedStringResource("Support the project", table: "Support") }
    static var youSupport: LocalizedStringResource { LocalizedStringResource("You support Lidarka ♥", table: "Support") }
    static var aboutDetail: LocalizedStringResource {
        LocalizedStringResource("A one-time, voluntary contribution. It unlocks nothing.", table: "Support")
    }

    // Support screen
    static var pitch: LocalizedStringResource {
        LocalizedStringResource(
            "Lidarka is free for everyone, and it stays that way. Every feature works without buying anything. If Lidarka is useful to you, a one-time contribution helps the project grow: new scan modes, AI tools to clean up and complete models.",
            table: "Support")
    }
    static func supportFor(_ price: String) -> LocalizedStringResource {
        LocalizedStringResource("Support · \(price)", table: "Support")
    }
    static var restore: LocalizedStringResource { LocalizedStringResource("Restore purchases", table: "Support") }
    static var smallPrint: LocalizedStringResource {
        LocalizedStringResource(
            "A one-time purchase. It unlocks nothing and changes nothing in the app: it only supports development.",
            table: "Support")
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
        LocalizedStringResource("Nothing changes in the app: your contribution goes into what comes next.", table: "Support")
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

    // Supporter code: a neutral entry only. No word about where codes come from (App Review 3.1.3).
    static var haveCode: LocalizedStringResource { LocalizedStringResource("Have a supporter code?", table: "Support") }
    static var codeField: LocalizedStringResource { LocalizedStringResource("Supporter code", table: "Support") }
    static var activate: LocalizedStringResource { LocalizedStringResource("Activate", table: "Support") }
    static var codeDamagedTitle: LocalizedStringResource {
        LocalizedStringResource("This code looks incomplete", table: "Support")
    }
    static var codeDamagedMessage: LocalizedStringResource {
        LocalizedStringResource("Check that it was copied whole, or open the link you received again.", table: "Support")
    }
    static var codeInvalidTitle: LocalizedStringResource { LocalizedStringResource("This code isn't valid", table: "Support") }
    static var codeInvalidMessage: LocalizedStringResource {
        LocalizedStringResource("Check it for typos and try again.", table: "Support")
    }
    static var codeUnknownKeyTitle: LocalizedStringResource {
        LocalizedStringResource("This code isn't recognised", table: "Support")
    }
    static var codeUnknownKeyMessage: LocalizedStringResource {
        LocalizedStringResource("It may need a newer version of Lidarka. Update the app and try again.", table: "Support")
    }

    // Lidarka Premium: the supporter's badge (the library's header) and Settings' first section
    /// The same word in every language: the badge reads «PREMIUM» in English and Ukrainian.
    static var premium: LocalizedStringResource { LocalizedStringResource("PREMIUM", table: "Support") }
    /// VoiceOver's name for the badge.
    static var premiumLabel: LocalizedStringResource {
        LocalizedStringResource("Lidarka Premium, thank you for supporting", table: "Support")
    }
    static var premiumHint: LocalizedStringResource {
        LocalizedStringResource("Opens Support the project", table: "Support")
    }
    /// Settings, after the badge: «PREMIUM · Дякуємо за підтримку ♥».
    static var thanksForSupport: LocalizedStringResource {
        LocalizedStringResource("Thank you for your support ♥", table: "Support")
    }

    // The library's prompt (S04)
    static var promptTitle: LocalizedStringResource {
        LocalizedStringResource("Enjoying Lidarka? Support the project", table: "Support")
    }
    static var learnMore: LocalizedStringResource { LocalizedStringResource("Learn more", table: "Support") }

    /// Every resource above, functions with sample arguments: the tests walk this list.
    static var all: [LocalizedStringResource] {
        [
            supportProject, youSupport, aboutDetail, pitch, supportFor("4,99 $"), restore, smallPrint, loadingPrice,
            unavailableTitle, unavailableMessage, tryAgain, pendingTitle, pendingMessage, thanksTitle, thanksMessage,
            purchaseFailedTitle, checkConnection, unverifiedTitle, unverifiedMessage, restoreFailedTitle,
            nothingToRestore, haveCode, codeField, activate, codeDamagedTitle, codeDamagedMessage, codeInvalidTitle,
            codeInvalidMessage, codeUnknownKeyTitle, codeUnknownKeyMessage, premium, premiumLabel, premiumHint,
            thanksForSupport, promptTitle, learnMore,
        ]
    }

    /// Resources that read the same in English and Ukrainian on purpose.
    static var sameInEveryLanguage: [LocalizedStringResource] { [premium] }
}
