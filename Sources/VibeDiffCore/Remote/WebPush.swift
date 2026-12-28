import CryptoKit
import Foundation

/// Where a browser takes messages while its page is closed, and what they are encrypted with.
public struct PushSubscription: Codable, Equatable, Sendable {
    let endpoint: URL, key: Data, auth: Data

    /// nil for what no browser says: the Mac sends something to this address.
    public init?(endpoint: String, key: String, auth: String) {
        guard endpoint.count <= 1000, endpoint.wholeMatch(of: /https:\/\/[a-z0-9.-]+\/[A-Za-z0-9_\-.~%\/?=&:]+/) != nil, let url = URL(string: endpoint), let host = url.host(),
              Self.services.contains(where: { host == $0 || host.hasSuffix("." + $0) }),
              let key = Data(base64URL: key), (try? P256.KeyAgreement.PublicKey(x963Representation: key)) != nil, let auth = Data(base64URL: auth), auth.count == 16 else { return nil }
        (self.endpoint, self.key, self.auth) = (url, key, auth)
    }

    static let services = ["push.apple.com", "fcm.googleapis.com", "push.services.mozilla.com", "notify.windows.com"]
}

/// Web Push: RFC 8291 for the message, RFC 8292 to say who sends it.
enum WebPush {
    static func encrypt(_ text: Data, for subscription: PushSubscription, with own: P256.KeyAgreement.PrivateKey = .init(), salt: Data = RemoteSecret.bytes(16)) throws -> Data {
        let theirs = try P256.KeyAgreement.PublicKey(x963Representation: subscription.key), mine = own.publicKey.x963Representation
        let secret = try own.sharedSecretFromKeyAgreement(with: theirs).withUnsafeBytes { SymmetricKey(data: Data($0)) }
        func derive(_ key: SymmetricKey, _ salt: Data, _ info: Data, _ count: Int) -> SymmetricKey { HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: salt, info: info, outputByteCount: count) }
        let both = derive(secret, subscription.auth, Data("WebPush: info\0".utf8) + subscription.key + mine, 32)
        let nonce = derive(both, salt, Data("Content-Encoding: nonce\0".utf8), 12).withUnsafeBytes { Data($0) }
        // 2 ends the last part, and there is only one.
        let box = try AES.GCM.seal(text + [2], using: derive(both, salt, Data("Content-Encoding: aes128gcm\0".utf8), 16), nonce: AES.GCM.Nonce(data: nonce))
        return salt + [0, 0, 16, 0, UInt8(mine.count)] + mine + box.ciphertext + box.tag
    }

    static func authorization(for endpoint: URL, key: P256.Signing.PrivateKey, at now: Date = .now) throws -> String {
        let claims = ["aud": .string("https://\(endpoint.host() ?? "")"), "exp": .number(Double(Int(now.timeIntervalSince1970) + 43_200)), "sub": .string("https://cuongnm63.github.io/VibeDiff/")] as [String: JSONValue]
        let text = Data(#"{"typ":"JWT","alg":"ES256"}"#.utf8).base64URL + "." + (try JSONEncoder().encode(JSONValue.object(claims))).base64URL
        return "vapid t=\(text).\(try key.signature(for: Data(text.utf8)).rawRepresentation.base64URL), k=\(key.publicKey.x963Representation.base64URL)"
    }
}

/// Sends messages to phones, through the push service of their browser.
public actor PushSender {
    public enum Outcome: Equatable, Sendable { case sent, gone, failed }

    private let token: KeychainToken, executable: URL, environment: @Sendable () async -> [String: String]
    private var known: P256.Signing.PrivateKey?

    public init(token: KeychainToken = KeychainToken(name: "VibeDiff Push"), executable: URL = URL(fileURLWithPath: "/usr/bin/curl"),
                environment: @escaping @Sendable () async -> [String: String] = { await LoginEnvironmentCache.environment() }) {
        (self.token, self.executable, self.environment) = (token, executable, environment)
    }

    /// `isNew`: makes one when there is none.
    private func key(isNew: Bool) async throws -> P256.Signing.PrivateKey? {
        if let known { return known }
        if let raw = await token.read().flatMap({ Data(base64URL: $0) }), let found = try? P256.Signing.PrivateKey(rawRepresentation: raw) {
            known = known ?? found
            return known
        }
        guard isNew else { return nil }
        let made = P256.Signing.PrivateKey()
        try await token.write(made.rawRepresentation.base64URL)
        known = known ?? made
        return known
    }

    /// What a browser subscribes with.
    public func publicKey() async throws -> String { try await key(isNew: true)?.publicKey.x963Representation.base64URL ?? "" }

    public func send(_ message: JSONValue, to subscription: PushSubscription) async -> Outcome {
        guard let key = try? await key(isNew: false), let text = try? JSONEncoder().encode(message), text.count <= 3000,
              let body = try? WebPush.encrypt(text, for: subscription), let authorization = try? WebPush.authorization(for: subscription.endpoint, key: key) else { return .failed }
        // The address is a secret, too: every program can read arguments.
        let settings = "url = \"\(subscription.endpoint.absoluteString)\"\nheader = \"Authorization: \(authorization)\"\n"
        let curl = ReviewTool(service: .bitbucket, executable: executable, environment: await environment())
        let answer = try? await curl.run(input: body, secret: settings) { file in
            ["--disable", "--silent", "--proto", "=https", "--globoff", "--max-time", "35", "--config", "-", "--header", "TTL: 3600", "--header", "Urgency: high",
             "--header", "Content-Encoding: aes128gcm", "--header", "Content-Type: application/octet-stream", "--write-out", "%{stderr}\n%{http_code}", "--data-binary", "@\(file!.path)"]
        }
        guard let answer, answer.status == 0, let code = answer.errors.split(separator: "\n").last.flatMap({ Int($0) }) else { return .failed }
        return (200..<300).contains(code) ? .sent : [404, 410].contains(code) ? .gone : .failed
    }
}

extension Data {
    init?(base64URL text: String) {
        let plain = text.replacing("-", with: "+").replacing("_", with: "/")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}
