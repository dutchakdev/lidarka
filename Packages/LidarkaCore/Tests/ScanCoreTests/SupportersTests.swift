import Foundation
import Testing
@testable import ScanCore

@Suite("Supporters' section: who sees it, the experimental switches")
struct SupportersSectionTests {
    @Test func onlyASupporterSeesTheSection() {
        #expect(!SupportEntry(owned: []).showsSupportersSection)
        for tier in SupportTier.allCases {
            #expect(SupportEntry(owned: [tier]).showsSupportersSection, "\(tier)")
        }
    }

    @Test func anExperimentalFeatureRunsForASupporterWhoTurnedItOnOnceItShips() {
        let feature = PremiumFeature.aiRefinement
        #expect(feature.settingKey == "experimental.aiRefinement")
        #expect(feature.isActive(isSupporter: true, isOn: true, shipped: [feature]))
        #expect(!feature.isActive(isSupporter: true, isOn: false, shipped: [feature]))
        #expect(!feature.isActive(isSupporter: false, isOn: true, shipped: [feature]))
        // Not in this build: a stale switch from a test build turns nothing on.
        #expect(!feature.isActive(isSupporter: true, isOn: true, shipped: []))
    }
}

@Suite("«Запропонувати функцію»: the email")
struct FeatureRequestMailTests {
    static let footer = FeatureRequestMail.Footer(version: "0.7.0", build: "202612061200", commit: "b31276e", device: "iPhone19,2")

    @Test func theBodyIsThePromptAndTheBuildFooterOnly() {
        let mail = FeatureRequestMail(subject: "Lidarka: feature request", prompt: "Which feature?", footer: Self.footer)
        #expect(FeatureRequestMail.recipient == "lidarka@aws.ci")
        #expect(mail.subject == "Lidarka: feature request")
        #expect(mail.body == "Which feature?\n\n\n\n—\nLidarka 0.7.0 (202612061200)\nCommit b31276e\nDevice iPhone19,2")
        #expect(Self.footer.lines.count == 3)
    }

    @Test func theMailtoLinkCarriesTheSameMailEncoded() throws {
        let mail = FeatureRequestMail(
            subject: "Lidarka: запит на функцію", prompt: "Яку функцію? A & B = C + D?", footer: Self.footer)
        let url = try #require(mail.mailtoURL)
        let text = url.absoluteString
        #expect(text.hasPrefix("mailto:lidarka@aws.ci?subject="))
        let ascii = text.unicodeScalars.allSatisfy { $0.isASCII }
        #expect(ascii)
        let query = try #require(text.split(separator: "?", maxSplits: 1).last)
        let fields = Dictionary(uniqueKeysWithValues: query.split(separator: "&").map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1)
            return (String(parts[0]), String(parts[1]).removingPercentEncoding ?? "")
        })
        #expect(fields.count == 2)
        #expect(fields["subject"] == mail.subject)
        #expect(fields["body"]?.replacingOccurrences(of: "\r\n", with: "\n") == mail.body)
        #expect(fields["body"]?.contains("\r\n") == true)
    }
}

@Suite("The supporters' roadmap source")
struct RoadmapTests {
    static func source(now: String = #"[{"title": {"en": "One", "uk": "Один"}, "detail": {"en": "First", "uk": "Перший"}}]"#,
                       next: String = #"[{"title": {"en": "Two", "uk": "Два"}, "detail": {"en": "Second", "uk": "Другий"}}]"#,
                       later: String = #"[{"title": {"en": "Three", "uk": "Три"}, "detail": {"en": "Third", "uk": "Третій"}}]"#) -> Data {
        Data(#"{"now": \#(now), "next": \#(next), "later": \#(later)}"#.utf8)
    }

    @Test func readsEachStageInTheLanguageAsked() throws {
        let uk = try Roadmap(json: Self.source(), language: "uk")
        #expect(uk.language == "uk")
        #expect(uk.items(.now) == [Roadmap.Item(id: "now-0", title: "Один", detail: "Перший")])
        #expect(uk.items(.later).map(\.title) == ["Три"])
        let en = try Roadmap(json: Self.source(), language: "en")
        #expect(en.items(.next).map(\.title) == ["Two"])
        // Any other language reads English.
        #expect(try Roadmap(json: Self.source(), language: "pl").language == "en")
        #expect(Roadmap.Stage.allCases == [.now, .next, .later])
    }

    @Test func aBrokenSourceSaysWhatIsWrong() {
        #expect(throws: Roadmap.ReadError.emptyStage(.next)) {
            try Roadmap(json: Self.source(next: "[]"), language: "en")
        }
        // A missing translation fails whichever language is asked for.
        #expect(throws: Roadmap.ReadError.missingText(stage: .later, item: 0, field: "detail", language: "uk")) {
            try Roadmap(json: Self.source(later: #"[{"title": {"en": "T", "uk": "Т"}, "detail": {"en": "D"}}]"#), language: "en")
        }
        #expect(throws: Roadmap.ReadError.missingText(stage: .now, item: 0, field: "title", language: "en")) {
            try Roadmap(json: Self.source(now: #"[{"title": {"en": " ", "uk": "Т"}, "detail": {"en": "D", "uk": "Д"}}]"#), language: "uk")
        }
        #expect(throws: Roadmap.ReadError.hasADate(stage: .now, item: 0, language: "uk")) {
            try Roadmap(json: Self.source(now: #"[{"title": {"en": "T", "uk": "Т"}, "detail": {"en": "D", "uk": "Навесні 2027"}}]"#), language: "en")
        }
        #expect(throws: Roadmap.ReadError.self) {
            try Roadmap(json: Data("{}".utf8), language: "en")
        }
    }

    /// One plan item, worded for a build with the part and for one without (`ReleaseScope`).
    @Test func anItemCanDependOnAReleaseSwitch() throws {
        let now = #"[{"title": {"en": "One", "uk": "Один"}, "detail": {"en": "D", "uk": "Д"}}, "#
            + #"{"title": {"en": "AI is here", "uk": "AI є"}, "detail": {"en": "D", "uk": "Д"}, "with": "aiProcessing"}, "#
            + #"{"title": {"en": "AI is coming", "uk": "AI буде"}, "detail": {"en": "D", "uk": "Д"}, "without": "aiProcessing"}]"#
        let on = try Roadmap(json: Self.source(now: now), language: "en", scope: .everything)
        #expect(on.items(.now).map(\.title) == ["One", "AI is here"])
        #expect(on.items(.now).map(\.id) == ["now-0", "now-1"])
        let off = try Roadmap(
            json: Self.source(now: now), language: "uk", scope: ReleaseScope(roomMode: false, macApp: false, aiProcessing: false))
        #expect(off.items(.now).map(\.title) == ["Один", "AI буде"])
        // The id follows the source's order, whatever is left out.
        #expect(off.items(.now).map(\.id) == ["now-0", "now-2"])
    }

    @Test func aSwitchThatIsNoneIsAnError() {
        let now = #"[{"title": {"en": "T", "uk": "Т"}, "detail": {"en": "D", "uk": "Д"}, "with": "teleport"}]"#
        #expect(throws: Roadmap.ReadError.unknownSwitch(stage: .now, item: 0, name: "teleport")) {
            try Roadmap(json: Self.source(now: now), language: "en")
        }
        // A stage left with nothing in this build is as broken as an empty one.
        let only = #"[{"title": {"en": "T", "uk": "Т"}, "detail": {"en": "D", "uk": "Д"}, "without": "aiProcessing"}]"#
        #expect(throws: Roadmap.ReadError.emptyStage(.now)) {
            try Roadmap(json: Self.source(now: only), language: "en", scope: .everything)
        }
    }

    @Test func versionsAreNotDates() {
        #expect(!Roadmap.hasAYear("Lidarka 1.0, then 1.x"))
        #expect(!Roadmap.hasAYear("≤ 10 s, 500 MB, 3MF"))
        #expect(Roadmap.hasAYear("in 2027"))
        #expect(Roadmap.hasAYear("1999"))
    }
}
