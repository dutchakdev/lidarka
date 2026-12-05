import CryptoKit
import Foundation
import ScanCore

/// The public keys that sign supporter codes: `key id → raw 32-byte Ed25519 public key`, base64, as
/// `node scripts/support/support-code.cjs keygen --key-id N` prints it. Only public halves live here;
/// the private keys never leave the owner's machine. To rotate, add a new id and keep the old ones:
/// codes never expire. docs/dev/support-purchase.md, «Ранбук власника».
enum SupportCodeKeys {
    /// TODO(owner): run `keygen --key-id 1` once and paste the printed public key here. Until then the
    /// table is empty and every code is rejected (fail closed).
    static let key1: String? = nil

    static var production: [UInt8: Data] {
        let entries: [UInt8: String?] = [1: key1]
        return entries.compactMapValues { $0.flatMap { Data(base64Encoded: $0) } }
    }
}

extension SupportCodeVerifier {
    /// CryptoKit Ed25519 over a key table.
    static func ed25519(keys: [UInt8: Data]) -> SupportCodeVerifier {
        SupportCodeVerifier(keys: keys) { signature, message, key in
            guard let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: key) else { return false }
            return publicKey.isValidSignature(signature, for: message)
        }
    }

    /// This build's verifier: the production keys.
    static let app = ed25519(keys: SupportCodeKeys.production)
}

/// A supporter code activated on this device, in UserDefaults (`AppSettings.Key.supportRedeemedCode`).
/// UserDefaults rather than the Keychain: the code is not a secret and unlocks nothing, the app
/// already declares UserDefaults (CA92.1), and it is re-verified at every launch. A reinstall forgets
/// it; pasting the code again restores it on any device.
struct RedeemedSupportCode: Codable, Equatable, Sendable {
    /// The code as formatted, so the next launch can verify it again.
    var code: String
    var codeID: String
    var channel: UInt8
    var keyID: UInt8
    var redeemedAt: Date

    init(code: SupportCode, redeemedAt: Date) {
        self.code = code.formatted
        codeID = code.codeIDHex
        channel = code.channel.rawValue
        keyID = code.keyID
        self.redeemedAt = redeemedAt
    }

    static func load(from defaults: UserDefaults) -> RedeemedSupportCode? {
        guard let data = defaults.data(forKey: AppSettings.Key.supportRedeemedCode) else { return nil }
        return try? JSONDecoder().decode(RedeemedSupportCode.self, from: data)
    }

    func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: AppSettings.Key.supportRedeemedCode)
    }
}
