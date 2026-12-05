import CryptoKit
import Foundation
import ScanCore
import Testing
@testable import Lidarka

/// Supporter codes with the real Ed25519 (CryptoKit), the vector the Node issuer signed, and the
/// supporter status they give. TEST key only: id 200 is never a production id.
@MainActor
@Suite("Supporter codes: CryptoKit verification and status")
struct SupportCodeVerificationTests {
    /// scripts/support/test-vector.json, signed by `support-code.cjs` with a throwaway key.
    static let vector = "07402-0AJM6-SC7N7-5YR0N-6HK8Z-WRWXA-2M9KP-KA70G-005C3-P1TCE-B1604-APSKV-BB6VV-6HGWC-W1GVZ-QCVW1-ZXKFB-W29K8-S8Z03-91TD1-Q2F6K-BATYA-2MD9G-07XGC"
    static let testKeyID: UInt8 = 200
    static let testPublicKey = Data(base64Encoded: "pU2g8Ijj0J4A/Vf7EehCnQOL8Cw+eIThycoxWWNdsTw=")!
    static let testVerifier = SupportCodeVerifier.ed25519(keys: [testKeyID: testPublicKey])

    static func isolatedDefaults() -> UserDefaults {
        let name = "lidarka.tests.support.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func theNodeIssuedVectorVerifies() throws {
        let code = try Self.testVerifier.verify(Self.vector)
        #expect(code.keyID == Self.testKeyID)
        #expect(code.channel == .patreon)
        #expect(code.codeIDHex == "a1b2c3d4e5f6")
        // Typed sloppily: lower case, spaces, O for 0.
        let sloppy = Self.vector.lowercased().replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "0", with: "o")
        #expect(try Self.testVerifier.verify(sloppy) == code)
    }

    @Test func tamperingOrAnotherKeyFails() throws {
        var bytes = try #require(CrockfordBase32.decode(Self.vector))
        for index in [2, 5, 11, 40, 74] {
            var tampered = bytes
            tampered[index] ^= 0x04
            #expect(throws: SupportCodeError.invalid, "byte \(index)") {
                try Self.testVerifier.verify(CrockfordBase32.encode(tampered))
            }
        }
        bytes[1] = 201  // a key id the table doesn't have
        #expect(throws: SupportCodeError.unknownKey) { try Self.testVerifier.verify(CrockfordBase32.encode(bytes)) }
        let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        #expect(throws: SupportCodeError.invalid) {
            try SupportCodeVerifier.ed25519(keys: [Self.testKeyID: other]).verify(Self.vector)
        }
    }

    @Test func aCodeSignedHereVerifies() throws {
        let key = Curve25519.Signing.PrivateKey()
        let payload = SupportCode.payload(keyID: 9, channel: .patreon, issuedDay: 400, codeID: Data([1, 2, 3, 4, 5, 6]))
        let text = SupportCode.format(payload: payload, signature: try key.signature(for: payload))
        let code = try SupportCodeVerifier.ed25519(keys: [9: key.publicKey.rawRepresentation]).verify(text)
        #expect(code.issuedDay == 400)
    }

    @Test func productionFailsClosedAndNeverHoldsTheTestKey() {
        #expect(SupportCodeKeys.production[Self.testKeyID] == nil)
        #expect(SupportCodeKeys.production[1]?.count == 32)
        #expect(SupportCodeKeys.production.values.allSatisfy { $0.count == 32 })
        // The test vector is signed by key 200, which no production build knows.
        #expect(throws: SupportCodeError.unknownKey) { try SupportCodeVerifier.app.verify(Self.vector) }
    }

    // MARK: Status

    @Test func aValidCodeMakesASupporterAndIsRemembered() throws {
        let defaults = Self.isolatedDefaults()
        let store = SupportStore(codeVerifier: Self.testVerifier, defaults: defaults)
        #expect(!store.isSupporter)
        store.offeredCode = Self.vector
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        store.redeem(Self.vector, now: now)
        #expect(store.isSupporter)
        #expect(!store.hasPurchase)
        #expect(!store.canOffer)
        #expect(store.codeFailure == nil)
        #expect(store.offeredCode == nil)
        let record = try #require(store.redeemedCode)
        #expect(record.codeID == "a1b2c3d4e5f6")
        #expect(record.channel == SupportCode.Channel.patreon.rawValue)
        #expect(record.keyID == Self.testKeyID)
        #expect(record.redeemedAt == now)

        // The next launch re-verifies it.
        #expect(SupportStore(codeVerifier: Self.testVerifier, defaults: defaults).isSupporter)
        // A build without that key ignores it (fail closed) but keeps it stored.
        #expect(!SupportStore(codeVerifier: .ed25519(keys: [:]), defaults: defaults).isSupporter)
        #expect(RedeemedSupportCode.load(from: defaults) == record)
    }

    @Test func refusedCodesSayWhy() {
        let store = SupportStore(codeVerifier: Self.testVerifier, defaults: Self.isolatedDefaults())
        store.redeem("ABCDE-FGHJK")
        #expect(store.codeFailure == .damaged)
        var bytes = CrockfordBase32.decode(Self.vector)!
        bytes[20] ^= 1
        store.redeem(CrockfordBase32.encode(bytes))
        #expect(store.codeFailure == .invalid)
        bytes = CrockfordBase32.decode(Self.vector)!
        bytes[1] = 3
        store.redeem(CrockfordBase32.encode(bytes))
        #expect(store.codeFailure == .unknownKey)
        #expect(!store.isSupporter)
        store.clearCodeFailure()
        #expect(store.codeFailure == nil)
        store.redeem(Self.vector)
        #expect(store.isSupporter)
        #expect(store.codeFailure == nil)
    }
}
