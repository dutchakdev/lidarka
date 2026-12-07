import Foundation

// The supporters' section («Для підтримувачів», docs/dev/support-purchase.md): what a supporter sees
// in place of the old thank-you state. Its experimental features, «Запропонувати функцію» (an email
// the person sends from their own mail app) and the roadmap. The owner's decisions of 2026-12-06.

extension SupportEntry {
    /// The supporters' section, the roadmap and «Запропонувати функцію»: supporters only. Everyone
    /// else sees the offer, with one line saying what supporters see.
    public var showsSupportersSection: Bool { self == .supporter }
}

extension PremiumFeature {
    /// The UserDefaults key of the supporter's own switch for an experimental feature in the
    /// supporters' section; unset reads as `isOnByDefault`.
    public var settingKey: String { "experimental.\(rawValue)" }

    /// The supporter's switch: what they set, else `isOnByDefault`.
    public func isOn(stored: Bool?) -> Bool {
        stored ?? isOnByDefault
    }

    /// An experimental feature runs only for a supporter whose switch is on, and only once it is in
    /// the build (`shipped`).
    public func isActive(isSupporter: Bool, isOn: Bool, shipped: [PremiumFeature]) -> Bool {
        isUnlocked(isSupporter: isSupporter) && isOn && shipped.contains(self)
    }
}

/// «Запропонувати функцію»: the email a supporter sends from their own mail app to the project's
/// address. The app sends nothing itself. The body is a short prompt and a footer with the app's
/// version and build, the commit and the device model: nothing else about the person or the device.
public struct FeatureRequestMail: Equatable, Sendable {
    /// The project's address: feature requests, and questions about privacy (the privacy policy).
    public static let recipient = "lidarka@aws.ci"

    /// What the footer says about the build, and the only facts the email carries.
    public struct Footer: Equatable, Sendable {
        public var version: String
        public var build: String
        public var commit: String
        /// The hardware model identifier, e.g. `iPhone19,2`.
        public var device: String

        public init(version: String, build: String, commit: String, device: String) {
            self.version = version
            self.build = build
            self.commit = commit
            self.device = device
        }

        /// «Lidarka 0.7.0 (1)», «Commit 1a2b3c4», «Device iPhone19,2».
        public var lines: [String] {
            ["Lidarka \(version) (\(build))", "Commit \(commit)", "Device \(device)"]
        }
    }

    public var subject: String
    public var body: String

    /// The prompt, room to write, then the footer under a dash.
    public init(subject: String, prompt: String, footer: Footer) {
        self.subject = subject
        body = ([prompt, "", "", "", "—"] + footer.lines).joined(separator: "\n")
    }

    /// The fallback when no mail account is set up in the system composer: a `mailto:` link
    /// (RFC 6068) with the same subject and body. Line breaks become CRLF; every byte outside the
    /// unreserved set is percent-encoded, so Cyrillic, `&` and `=` survive.
    public var mailtoURL: URL? {
        let crlf = body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        return URL(string: "mailto:\(Self.recipient)?subject=\(Self.encode(subject))&body=\(Self.encode(crlf))")
    }

    static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }
}

/// The supporters' roadmap: «Зараз / Далі / Пізніше», no dates. One bundled source,
/// `App/Support/Roadmap.json`, holds every item in every language side by side:
///
///     { "now": [ { "title": { "en": "…", "uk": "…" }, "detail": { "en": "…", "uk": "…" } } ],
///       "next": [ … ], "later": [ … ] }
///
/// Reading checks the whole source, not only the language asked for: every stage has items, every
/// item has a title and a detail in each of `languages`, and no text carries a year. The content
/// follows docs/02-product-plan.md; the screen says it is a plan, not a promise.
///
/// An item may depend on a `ReleaseScope` switch: `"with": "aiProcessing"` shows it only in a build
/// with that part, `"without": "aiProcessing"` only in one without (the same plan item, worded for
/// what this build has). Switches: `roomMode`, `macApp`, `aiProcessing`.
public struct Roadmap: Equatable, Sendable {
    public enum Stage: String, CaseIterable, Sendable, Identifiable {
        case now, next, later
        public var id: String { rawValue }
    }

    public struct Item: Equatable, Hashable, Sendable, Identifiable {
        /// `<stage>-<position>`, stable while the source keeps its order.
        public let id: String
        public let title: String
        public let detail: String
    }

    public enum ReadError: Error, Equatable {
        case unreadable(String)
        case emptyStage(Stage)
        case missingText(stage: Stage, item: Int, field: String, language: String)
        case hasADate(stage: Stage, item: Int, language: String)
        /// `with` or `without` names no `ReleaseScope` switch.
        case unknownSwitch(stage: Stage, item: Int, name: String)
    }

    /// The languages every item must have; the first is the fallback.
    public static let languages = ["en", "uk"]

    public let language: String
    public let stages: [Stage: [Item]]

    public func items(_ stage: Stage) -> [Item] { stages[stage] ?? [] }

    /// The roadmap in `language` (`en` for any other language) for the build's `scope`, after
    /// checking the whole source.
    public init(json: Data, language: String, scope: ReleaseScope = .current) throws(ReadError) {
        let source: Source
        do {
            source = try JSONDecoder().decode(Source.self, from: json)
        } catch {
            throw .unreadable(String(describing: error))
        }
        let chosen = Self.languages.contains(language) ? language : Self.languages[0]
        var stages: [Stage: [Item]] = [:]
        for stage in Stage.allCases {
            let entries = source.entries(stage)
            guard !entries.isEmpty else { throw .emptyStage(stage) }
            for (index, entry) in entries.enumerated() {
                for name in [entry.with, entry.without].compactMap({ $0 }) where Self.switchIsOn(name, in: scope) == nil {
                    throw .unknownSwitch(stage: stage, item: index, name: name)
                }
                for code in Self.languages {
                    for (field, texts) in [("title", entry.title), ("detail", entry.detail)] {
                        let text = texts[code]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        guard !text.isEmpty else {
                            throw .missingText(stage: stage, item: index, field: field, language: code)
                        }
                        guard !Self.hasAYear(text) else { throw .hasADate(stage: stage, item: index, language: code) }
                    }
                }
            }
            let shown = entries.enumerated().filter { _, entry in
                entry.with.map { Self.switchIsOn($0, in: scope) == true } ?? true
                    && entry.without.map { Self.switchIsOn($0, in: scope) == false } ?? true
            }
            guard !shown.isEmpty else { throw .emptyStage(stage) }
            stages[stage] = shown.map { index, entry in
                Item(id: "\(stage.rawValue)-\(index)", title: entry.title[chosen] ?? "", detail: entry.detail[chosen] ?? "")
            }
        }
        self.language = chosen
        self.stages = stages
    }

    /// A `ReleaseScope` switch by its name; nil for a name that is none.
    static func switchIsOn(_ name: String, in scope: ReleaseScope) -> Bool? {
        switch name {
        case "roomMode": scope.roomMode
        case "macApp": scope.macApp
        case "aiProcessing": scope.aiProcessing
        default: nil
        }
    }

    /// A four-digit number from 1900 to 2099: the roadmap promises no dates.
    static func hasAYear(_ text: String) -> Bool {
        text.components(separatedBy: CharacterSet.decimalDigits.inverted).contains { run in
            run.count == 4 && (run.hasPrefix("19") || run.hasPrefix("20"))
        }
    }

    private struct Source: Decodable {
        struct Entry: Decodable {
            let title: [String: String]
            let detail: [String: String]
            /// Shown only with this `ReleaseScope` switch on, or only with it off.
            let with: String?
            let without: String?
        }

        let now: [Entry]
        let next: [Entry]
        let later: [Entry]

        func entries(_ stage: Stage) -> [Entry] {
            switch stage {
            case .now: now
            case .next: next
            case .later: later
            }
        }
    }
}
