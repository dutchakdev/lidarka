import Foundation

/// A supporter code: proof that the owner thanked someone outside the app, checked offline by an
/// Ed25519 signature (docs/dev/support-purchase.md, «Код підтримки»). It unlocks nothing, like the
/// purchase. Issued by `scripts/support/support-code.cjs`; this file and that tool share the format.
///
/// Bytes: payload (11) + Ed25519 signature over the payload (64) = 75 bytes, written in Crockford
/// base32 without padding (120 symbols), in groups of 5 joined by dashes.
///
/// | Offset | Size | Field |
/// |---|---|---|
/// | 0 | 1 | version (1) |
/// | 1 | 1 | key id: which public key signed it |
/// | 2 | 1 | channel (1 = Patreon) |
/// | 3 | 2 | issued day, big-endian: days since 2026-01-01 UTC |
/// | 5 | 6 | random code id |
///
/// Verification lives behind `SupportCodeVerifier.isValidSignature` so the codec stays portable; the
/// app passes CryptoKit's `Curve25519.Signing.PublicKey.isValidSignature`.
public struct SupportCode: Equatable, Sendable {
    public static let version: UInt8 = 1
    public static let payloadLength = 11
    public static let signatureLength = 64
    public static let byteLength = payloadLength + signatureLength
    /// 75 bytes = 600 bits = 120 symbols of 5 bits.
    public static let symbolCount = byteLength * 8 / 5
    public static let groupLength = 5
    /// Day 0 of `issuedDay`: 2026-01-01 00:00 UTC.
    public static let epoch = Date(timeIntervalSince1970: 1_767_225_600)

    /// Where the person supported the project. An open set: a newer issuer may add channels.
    public struct Channel: RawRepresentable, Hashable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let patreon = Channel(rawValue: 1)
    }

    public let keyID: UInt8
    public let channel: Channel
    public let issuedDay: UInt16
    /// 6 random bytes: the code's identity in the owner's issue log.
    public let codeID: Data
    public let payload: Data
    public let signature: Data

    public var issuedAt: Date { Self.epoch.addingTimeInterval(TimeInterval(issuedDay) * 86_400) }
    /// The code id as 12 lowercase hex digits, as the issue log writes it.
    public var codeIDHex: String { codeID.map { String(format: "%02x", $0) }.joined() }

    /// Reads a code as a person typed or pasted it: any case, spaces and dashes anywhere, O for 0,
    /// I and L for 1 (Crockford). Checks the shape only; `SupportCodeVerifier` checks the signature.
    public static func parse(_ text: String) throws(SupportCodeError) -> SupportCode {
        guard let bytes = CrockfordBase32.decode(text), bytes.count == byteLength else { throw .damaged }
        let data = Data(bytes)
        guard data[0] == version else { throw .damaged }
        return SupportCode(
            keyID: data[1], channel: Channel(rawValue: data[2]),
            issuedDay: UInt16(data[3]) << 8 | UInt16(data[4]),
            codeID: data.subdata(in: 5..<payloadLength),
            payload: data.subdata(in: 0..<payloadLength),
            signature: data.subdata(in: payloadLength..<byteLength))
    }

    /// The payload a signer signs (the issuer tool builds the same bytes).
    public static func payload(keyID: UInt8, channel: Channel, issuedDay: UInt16, codeID: Data) -> Data {
        precondition(codeID.count == 6, "the code id is 6 bytes")
        return Data([version, keyID, channel.rawValue, UInt8(issuedDay >> 8), UInt8(issuedDay & 0xFF)]) + codeID
    }

    /// Payload + signature as the person sees it: `ABCDE-FGHJK-…`.
    public static func format(payload: Data, signature: Data) -> String {
        let symbols = CrockfordBase32.encode([UInt8](payload + signature))
        return stride(from: 0, to: symbols.count, by: groupLength).map { start in
            let from = symbols.index(symbols.startIndex, offsetBy: start)
            let to = symbols.index(from, offsetBy: min(groupLength, symbols.count - start))
            return String(symbols[from..<to])
        }.joined(separator: "-")
    }

    public var formatted: String { Self.format(payload: payload, signature: signature) }
}

public enum SupportCodeError: Error, Equatable, Sendable {
    /// Wrong length, a symbol that isn't base32, or an unknown version: copied incompletely.
    case damaged
    /// Signed by a key this build doesn't know (a newer key, or no production key yet).
    case unknownKey
    /// The signature doesn't match: a typo or a made-up code.
    case invalid
}

/// Checks a code's signature against the build's key table (`keyID → raw 32-byte Ed25519 public
/// key`). Keys rotate by adding an id; codes never expire. An empty table rejects every code.
public struct SupportCodeVerifier: Sendable {
    public typealias SignatureCheck = @Sendable (_ signature: Data, _ message: Data, _ publicKey: Data) -> Bool

    public let keys: [UInt8: Data]
    let isValidSignature: SignatureCheck

    public init(keys: [UInt8: Data], isValidSignature: @escaping SignatureCheck) {
        self.keys = keys
        self.isValidSignature = isValidSignature
    }

    public func verify(_ text: String) throws(SupportCodeError) -> SupportCode {
        let code = try SupportCode.parse(text)
        guard let key = keys[code.keyID], key.count == 32 else { throw .unknownKey }
        guard isValidSignature(code.signature, code.payload, key) else { throw .invalid }
        return code
    }
}

/// `lidarka://support/redeem?code=<code>`: the link a supporter gets with their code. Opening it
/// shows the Support screen with the code filled in; activating is always the person's tap.
public enum SupportLink {
    public static let scheme = "lidarka"

    /// The code in a redeem link, or nil for any other URL.
    public static func code(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == scheme, components.host?.lowercased() == "support",
              components.path.lowercased() == "/redeem",
              let code = components.queryItems?.first(where: { $0.name == "code" })?.value?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !code.isEmpty
        else { return nil }
        return code
    }

    public static func redeemURL(code: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "support"
        components.path = "/redeem"
        components.queryItems = [URLQueryItem(name: "code", value: code)]
        return components.url
    }
}

/// Crockford's base32 (https://www.crockford.com/base32.html), no check symbol, no padding: the
/// bits are read big-endian, 5 at a time; a last partial group is padded with zero bits.
public enum CrockfordBase32 {
    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    public static func encode(_ bytes: [UInt8]) -> String {
        var symbols: [Character] = []
        symbols.reserveCapacity((bytes.count * 8 + 4) / 5)
        var buffer: UInt32 = 0
        var bits = 0
        for byte in bytes {
            buffer = buffer << 8 | UInt32(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                symbols.append(alphabet[Int(buffer >> UInt32(bits) & 0x1F)])
            }
        }
        if bits > 0 {
            symbols.append(alphabet[Int(buffer << UInt32(5 - bits) & 0x1F)])
        }
        return String(symbols)
    }

    /// Decodes whole bytes; nil for a symbol outside the alphabet or non-zero padding bits.
    /// Dashes and whitespace are skipped; case is ignored; O → 0, I and L → 1.
    public static func decode(_ text: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        var buffer: UInt32 = 0
        var bits = 0
        for character in text {
            if character == "-" || character.isWhitespace { continue }
            guard let value = value(of: character) else { return nil }
            buffer = (buffer << 5 | UInt32(value)) & 0xFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8(buffer >> UInt32(bits) & 0xFF))
            }
        }
        // The leftover bits are padding: they must be zero.
        guard buffer & ((1 << UInt32(bits)) - 1) == 0 else { return nil }
        return bytes
    }

    static func value(of character: Character) -> UInt8? {
        switch character.uppercased() {
        case "O": return 0
        case "I", "L": return 1
        case let upper:
            guard upper.count == 1, let index = alphabet.firstIndex(of: Character(upper)) else { return nil }
            return UInt8(index)
        }
    }
}
