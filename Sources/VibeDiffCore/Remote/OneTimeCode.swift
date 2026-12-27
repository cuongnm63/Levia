import CryptoKit
import Foundation

/// The codes of an authenticator app (RFC 6238): six digits from SHA-1, a new one every 30 seconds.
public struct OneTimeCode: Sendable {
    static let period = 30
    /// In base 32, as the apps take it.
    public let secret: String
    private let key: Data

    public init?(secret: String) {
        guard let key = Self.decode(secret), key.count >= 16 else { return nil }
        self.secret = secret
        self.key = key
    }

    public static func random() -> OneTimeCode { OneTimeCode(secret: encode(RemoteSecret.bytes(20)))! }

    /// What the app reads from the QR code.
    public func address(user: String, issuer: String) -> String {
        var parts = URLComponents()
        parts.scheme = "otpauth"
        parts.host = "totp"
        parts.path = "/\(issuer):\(user)"
        parts.queryItems = [URLQueryItem(name: "secret", value: secret), URLQueryItem(name: "issuer", value: issuer)]
        return parts.string ?? ""
    }

    static func step(at date: Date) -> Int { Int(date.timeIntervalSince1970) / period }

    func code(step: Int) -> String {
        let counter = withUnsafeBytes(of: UInt64(step).bigEndian) { Data($0) }
        let digest = Array(HMAC<Insecure.SHA1>.authenticationCode(for: counter, using: SymmetricKey(data: key)))
        let start = Int(digest[digest.count - 1] & 0x0F)
        let number = digest[start..<(start + 4)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } & 0x7FFF_FFFF
        return String(format: "%06d", number % 1_000_000)
    }

    /// The step a code belongs to, one more on either side for a clock that is off; none up to `last`, which was used.
    func step(of code: String, at date: Date, after last: Int) -> Int? {
        let now = Self.step(at: date)
        var found: Int?
        for step in (now - 1)...(now + 1) where RemoteSecret.equal(Data(self.code(step: step).utf8), Data(code.utf8)) && step > last { found = step }
        return found
    }

    /// That the app was set up with this secret.
    public func accepts(_ code: String, at date: Date = .now) -> Bool { step(of: code.filter { !$0.isWhitespace }, at: date, after: 0) != nil }

    private static let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    static func encode(_ data: Data) -> String {
        var text = "", buffer = 0, bits = 0
        for byte in data {
            buffer = buffer << 8 | Int(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                text.append(letters[buffer >> bits & 31])
            }
            buffer &= (1 << bits) - 1
        }
        if bits > 0 { text.append(letters[buffer << (5 - bits) & 31]) }
        return text
    }

    static func decode(_ text: String) -> Data? {
        var data = Data(), buffer = 0, bits = 0
        for letter in text.uppercased() where letter != " " && letter != "=" {
            guard let value = letters.firstIndex(of: letter) else { return nil }
            buffer = buffer << 5 | value
            bits += 5
            if bits >= 8 {
                bits -= 8
                data.append(UInt8(buffer >> bits & 255))
            }
            buffer &= (1 << bits) - 1
        }
        return data
    }
}
