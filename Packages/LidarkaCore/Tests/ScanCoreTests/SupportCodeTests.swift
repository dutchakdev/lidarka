import Foundation
import Testing
@testable import ScanCore

/// The supporter code's format, without the cryptography (no CryptoKit on Linux: a stand-in checks
/// the signature here; AppTests verify the same vector with CryptoKit Ed25519).
@Suite("Supporter codes: format, parsing, links")
struct SupportCodeTests {
    /// scripts/support/test-vector.json: TEST ONLY, key id 200, signed by a throwaway key.
    static let vector = "07402-0AJM6-SC7N7-5YR0N-6HK8Z-WRWXA-2M9KP-KA70G-005C3-P1TCE-B1604-APSKV-BB6VV-6HGWC-W1GVZ-QCVW1-ZXKFB-W29K8-S8Z03-91TD1-Q2F6K-BATYA-2MD9G-07XGC"
    static let testPublicKey = Data(base64Encoded: "pU2g8Ijj0J4A/Vf7EehCnQOL8Cw+eIThycoxWWNdsTw=")!

    @Test func base32RoundTripsAnyBytes() {
        var generator = SystemRandomNumberGenerator()
        for length in 0...80 {
            let bytes = (0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) }
            #expect(CrockfordBase32.decode(CrockfordBase32.encode(bytes)) == bytes, "\(length) bytes")
        }
        #expect(CrockfordBase32.encode([0xFF]) == "ZW")
        #expect(CrockfordBase32.encode(Array("f".utf8)) == "CR")
    }

    @Test func parsingIsTolerant() throws {
        let code = try SupportCode.parse(Self.vector)
        let plain = Self.vector.replacingOccurrences(of: "-", with: "")
        let messy = " " + plain.lowercased().replacingOccurrences(of: "0", with: "o").replacingOccurrences(of: "1", with: "l")
            .enumerated().map { $0.offset % 7 == 6 ? "\($0.element) - " : String($0.element) }.joined() + "\n"
        #expect(try SupportCode.parse(messy) == code)
        #expect(try SupportCode.parse(plain.replacingOccurrences(of: "1", with: "I")) == code)
        #expect(code.formatted == Self.vector)
    }

    @Test func theVectorsFields() throws {
        let code = try SupportCode.parse(Self.vector)
        #expect(code.keyID == 200)
        #expect(code.channel == .patreon)
        #expect(code.issuedDay == 338)
        #expect(code.codeIDHex == "a1b2c3d4e5f6")
        #expect(code.payload == SupportCode.payload(keyID: 200, channel: .patreon, issuedDay: 338, codeID: code.codeID))
        #expect(code.signature.count == 64)
        let day = Calendar(identifier: .gregorian)
        var utc = day
        utc.timeZone = TimeZone(identifier: "UTC")!
        #expect(utc.dateComponents([.year, .month, .day], from: code.issuedAt) == DateComponents(year: 2026, month: 12, day: 5))
        #expect(Self.vector.count == SupportCode.symbolCount + SupportCode.symbolCount / SupportCode.groupLength - 1)
    }

    @Test func damagedCodes() {
        let plain = Self.vector.replacingOccurrences(of: "-", with: "")
        for broken in ["", "HELLO", String(plain.dropLast(5)), plain + "00000", plain.replacingOccurrences(of: "7", with: "U"),
                       "1" + plain.dropFirst()] {
            #expect(throws: SupportCodeError.damaged) { try SupportCode.parse(broken) }
        }
    }

    /// A stand-in for Ed25519: «valid» means the signature is the one in the vector and the key the TEST key.
    static func verifier(_ keys: [UInt8: Data]) -> SupportCodeVerifier {
        let expected = try! SupportCode.parse(vector)
        return SupportCodeVerifier(keys: keys) { signature, message, key in
            signature == expected.signature && message == expected.payload && key == testPublicKey
        }
    }

    @Test func verificationUsesTheKeyTable() throws {
        #expect(try Self.verifier([200: Self.testPublicKey]).verify(Self.vector).codeIDHex == "a1b2c3d4e5f6")
        // No production key yet: fail closed.
        #expect(throws: SupportCodeError.unknownKey) { try Self.verifier([:]).verify(Self.vector) }
        #expect(throws: SupportCodeError.unknownKey) { try Self.verifier([1: Self.testPublicKey]).verify(Self.vector) }
        // A malformed table entry is not a key.
        #expect(throws: SupportCodeError.unknownKey) { try Self.verifier([200: Data(count: 31)]).verify(Self.vector) }
        #expect(throws: SupportCodeError.invalid) { try Self.verifier([200: Data(count: 32)]).verify(Self.vector) }
    }

    @Test func aTamperedByteFails() throws {
        var bytes = try #require(CrockfordBase32.decode(Self.vector))
        bytes[7] ^= 0x01  // inside the code id
        let tampered = CrockfordBase32.encode(bytes)
        #expect(throws: SupportCodeError.invalid) { try Self.verifier([200: Self.testPublicKey]).verify(tampered) }
    }

    @Test func redeemLinks() throws {
        let url = try #require(SupportLink.redeemURL(code: Self.vector))
        #expect(url.absoluteString == "lidarka://support/redeem?code=\(Self.vector)")
        #expect(SupportLink.code(from: url) == Self.vector)
        #expect(SupportLink.code(from: URL(string: "LIDARKA://Support/redeem?code=%20abc-def%20")!) == "abc-def")
        #expect(SupportLink.code(from: URL(string: "lidarka://support/redeem?ref=x&code=ABCDE")!) == "ABCDE")
        for other in ["lidarka://support/redeem", "lidarka://support/redeem?code=", "lidarka://support?code=ABC",
                      "lidarka://scan/redeem?code=ABC", "https://support/redeem?code=ABC", "file:///tmp/a.usdz"] {
            #expect(SupportLink.code(from: URL(string: other)!) == nil, "\(other)")
        }
    }
}
