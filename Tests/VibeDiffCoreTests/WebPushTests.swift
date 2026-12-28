import CryptoKit
import Foundation
import Testing
import VibeDiffTestSupport
@testable import VibeDiffCore

struct WebPushTests {
    private static let key = "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4", auth = "BTBZMqHH6r4Tts7J_aSIgg"
    private func subscription(_ endpoint: String = "https://web.push.apple.com/QOabc-1_2") throws -> PushSubscription { try #require(PushSubscription(endpoint: endpoint, key: Self.key, auth: Self.auth)) }

    /// The example of RFC 8291, appendix A.
    @Test func aMessageIsEncryptedAsTheStandardSays() throws {
        let own = try P256.KeyAgreement.PrivateKey(rawRepresentation: #require(Data(base64URL: "yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw")))
        let sealed = try WebPush.encrypt(Data("When I grow up, I want to be a watermelon".utf8), for: subscription(), with: own, salt: #require(Data(base64URL: "DGv6ra1nlYgDCS1FRnbzlw")))
        #expect(sealed.base64URL == "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN")
    }

    @Test func onlyAPushServiceIsWrittenTo() {
        for bad in ["http://web.push.apple.com/a", "https://evil.example/a", "https://push.apple.com.evil.example/a", "https://fcm.googleapis.com/a\"\nurl=x", "https://me@web.push.apple.com/a", "https://web.push.apple.com:22/a"] {
            #expect(PushSubscription(endpoint: bad, key: Self.key, auth: Self.auth) == nil, "\(bad)")
        }
        #expect(PushSubscription(endpoint: "https://fcm.googleapis.com/fcm/send/a:b", key: Self.key, auth: Self.auth) != nil)
        #expect(PushSubscription(endpoint: "https://fcm.googleapis.com/a", key: "AAAA", auth: Self.auth) == nil)
    }

    @Test func theSenderSignsForTheService() throws {
        let key = P256.Signing.PrivateKey(), text = try WebPush.authorization(for: #require(URL(string: "https://web.push.apple.com/secret")), key: key)
        let parts = try #require(text.wholeMatch(of: /vapid t=(.+)\.(.+)\.(.+), k=(.+)/)), claims = try JSONDecoder().decode(JSONValue.self, from: #require(Data(base64URL: String(parts.2))))
        #expect(claims["aud"] == .string("https://web.push.apple.com") && !text.contains("secret"))
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: #require(Data(base64URL: String(parts.3))))
        #expect(key.publicKey.isValidSignature(signature, for: Data("\(parts.1).\(parts.2)".utf8)))
        #expect(Data(base64URL: String(parts.4)) == key.publicKey.x963Representation)
    }

    @Test func aPhoneThatIsGoneIsSaidSo() async throws {
        let curl = try FakeGitHub("curl"), folder = try TemporaryFolder(), keychain = folder.url.appending(path: "test.keychain").path(percentEncoded: false)
        let security = Process()
        security.executableURL = URL(filePath: "/usr/bin/security")
        security.arguments = ["create-keychain", "-p", "x", keychain]
        try security.run()
        security.waitUntilExit()
        let environment = curl.environment
        let sender = PushSender(token: KeychainToken(name: "VibeDiff Push Test", keychain: keychain), executable: curl.executable) { environment }
        let message = JSONValue.object(["title": .string("tea")]), subscription = try subscription()
        // Nobody can have subscribed without a key.
        #expect(await sender.send(message, to: subscription) == .failed)
        let key = try await sender.publicKey()
        #expect(Data(base64URL: key)?.count == 65)
        #expect(try await sender.publicKey() == key)
        try curl.answer("aes128gcm", "", errors: "\n201")
        #expect(await sender.send(message, to: subscription) == .sent)
        let calls = try String(contentsOf: curl.folder.url.appending(path: "calls"), encoding: .isoLatin1), settings = try String(contentsOf: curl.folder.url.appending(path: "settings"), encoding: .utf8)
        #expect(!calls.contains("web.push.apple.com") && !calls.contains("vapid") && settings.contains("url = \"https://web.push.apple.com/QOabc-1_2\""))
        try curl.answer("aes128gcm", "", errors: "\n410")
        #expect(await sender.send(message, to: subscription) == .gone)
    }

    @Test func aPhoneKeepsWhereItsMessagesGo() async throws {
        // One that was paired before there were messages.
        let old = Data(#"{"devices":[{"id":"a","name":"Safari on iPhone","since":0,"seen":0,"key":"AA=="}]}"#.utf8)
        let login = RemoteLogin(state: try JSONDecoder().decode(RemoteLoginState.self, from: old)) { _ in }, push = try subscription()
        #expect(await login.devices().first?.push == nil)
        await login.setPush(push, of: "a")
        let state = await login.state
        #expect(try PropertyListDecoder().decode(RemoteLoginState.self, from: PropertyListEncoder().encode(state)).devices.first?.push == push)
        await login.setPush(nil, of: "a")
        #expect(await login.devices().first?.push == nil)
    }
}
