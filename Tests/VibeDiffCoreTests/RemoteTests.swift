import Foundation
import Testing
@testable import VibeDiffCore

struct RemoteTests {
    private let codes = OneTimeCode(secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")!
    private let noon = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func theCodesAreThoseOfTheStandard() {
        #expect(codes.code(step: 59 / 30) == "287082")
        #expect(codes.code(step: 1_111_111_109 / 30) == "081804")
        #expect(codes.code(step: 20_000_000_000 / 30) == "353130")
        #expect(OneTimeCode(secret: "not base32!") == nil)
        #expect(OneTimeCode.random().secret != OneTimeCode.random().secret)
        #expect(codes.address(user: "ana", issuer: "VibeDiff").hasPrefix("otpauth://totp/VibeDiff:ana?secret=GEZD"))
    }

    @Test func aCodeMayBeOneStepOffButNotUsedTwice() {
        let now = OneTimeCode.step(at: noon)
        #expect(codes.step(of: codes.code(step: now - 1), at: noon, after: 0) == now - 1)
        #expect(codes.step(of: codes.code(step: now - 2), at: noon, after: 0) == nil)
        #expect(codes.step(of: codes.code(step: now), at: noon, after: now) == nil)
    }

    private func login() async -> RemoteLogin {
        let secret = codes.secret, login = RemoteLogin(state: RemoteLoginState(), secret: { secret }) { _ in }
        await login.setAccount(RemoteAccount(user: "ana", password: "a long password", rounds: 10))
        return login
    }

    private func code(_ date: Date) -> String { codes.code(step: OneTimeCode.step(at: date)) }

    @Test func allThreeHaveToBeRight() async throws {
        let login = await login()
        #expect(await login.logIn(user: "ana", password: "wrong", code: code(noon), known: nil, device: "Safari", at: noon) == .refused)
        #expect(await login.logIn(user: "bob", password: "a long password", code: code(noon), known: nil, device: "Safari", at: noon) == .refused)
        #expect(await login.logIn(user: "ana", password: "a long password", code: "000000", known: nil, device: "Safari", at: noon) == .refused)
        guard case .accepted(let session, _) = await login.logIn(user: "ana", password: "a long password", code: code(noon), known: nil, device: "Safari", at: noon) else {
            Issue.record("the right ones were refused")
            return
        }
        #expect(await login.device(session: session, at: noon)?.name == "Safari")
        #expect(await login.device(session: session + "x", at: noon) == nil)
        // Seen by somebody over the shoulder.
        #expect(await login.logIn(user: "ana", password: "a long password", code: code(noon), known: nil, device: "Safari", at: noon) == .refused)
    }

    @Test func aSessionEndsWhenItIsNotUsedOrRemoved() async {
        let login = await login()
        guard case .accepted(let session, _) = await login.logIn(user: "ana", password: "a long password", code: code(noon), known: nil, device: "Safari", at: noon) else { return }
        #expect(await login.device(session: session, at: noon + 6 * 86400) != nil)
        #expect(await login.device(session: session, at: noon + 14 * 86400) == nil)
        let later = noon + 86400
        guard case .accepted(let second, _) = await login.logIn(user: "ana", password: "a long password", code: code(later), known: nil, device: "Chrome", at: later),
              let device = await login.device(session: second, at: later) else { return }
        await login.remove(device.id)
        #expect(await login.device(session: second, at: later) == nil)
    }

    @Test func strangersWaitWhileAKnownBrowserDoesNot() async {
        let login = await login()
        guard case .accepted(_, let known) = await login.logIn(user: "ana", password: "a long password", code: code(noon), known: nil, device: "Safari", at: noon) else { return }
        for _ in 0..<5 { _ = await login.logIn(user: "ana", password: "wrong", code: "000000", known: nil, device: "", at: noon) }
        let later = noon + 40
        guard case .wait = await login.logIn(user: "ana", password: "a long password", code: code(later), known: nil, device: "", at: later) else {
            Issue.record("a stranger may go on trying")
            return
        }
        guard case .accepted = await login.logIn(user: "ana", password: "a long password", code: code(later), known: known, device: "Safari", at: later) else {
            Issue.record("the known browser was kept out")
            return
        }
    }

    @Test func aRequestIsReadStrictly() {
        func request(_ text: String) -> WebRequest? { WebRequest(head: Data(text.replacing("\n", with: "\r\n").utf8)) }
        let read = request("GET /api/session?x=1 HTTP/1.1\nHost: a.example\nCookie: one=1; two=2")
        #expect(read?.path == "/api/session")
        #expect(read?.cookie("two") == "2")
        #expect(request("GET / HTTP/1.1\nHost: a.example\nHost: b.example") == nil)
        #expect(request("GET http://a.example/ HTTP/1.1") == nil)
        #expect(request("POST / HTTP/1.1\nTransfer-Encoding: chunked")?.bodyLength == nil)
        #expect(request("POST / HTTP/1.1\nContent-Length: -1")?.bodyLength == nil)
    }

    @Test func thePageHasAllItsFiles() throws {
        let page = try #require(WebPage.file("/")), text = String(decoding: page.body, as: UTF8.self)
        for match in text.matches(of: /(?:src|href)="(\/[^"]+)"/) { #expect(WebPage.file(String(match.1)) != nil, "\(match.1)") }
        #expect(WebPage.file("/../remote.js") == nil)
    }

    @MainActor @Test func onlyNamesGoIntoTheSettings() throws {
        let place = try #require(RemoteTunnel.Place(domain: " Diff.Example.com ", server: "203.0.113.7:2222"))
        #expect(place.domain == "diff.example.com" && place.server == "203.0.113.7" && place.port == 2222)
        for (domain, server) in [("localhost", "a.example"), ("a.example {", "a.example"), ("a.example", "-oProxyCommand=x"), ("a.example", "root@a.example"), ("a.example", "a.example:0"), ("a.example", "a b")] {
            #expect(RemoteTunnel.Place(domain: domain, server: server) == nil, "\(domain) \(server)")
        }
        let arguments = RemoteTunnel.sshArguments(place, key: "/k", knownHosts: "/a folder/hosts", to: 5000)
        #expect(arguments.suffix(2) == ["--", "vibediff@203.0.113.7"])
        #expect(arguments.contains("127.0.0.1:8443:127.0.0.1:5000"))
        #expect(arguments.contains("UserKnownHostsFile=\"/a folder/hosts\""))
        #expect(RemoteTunnel.caddyfile(place, storage: "/s", tlsPort: 5000, webPort: 47820).contains("reverse_proxy 127.0.0.1:47820"))
        #expect(RemoteTunnel.setUp(publicKey: "ssh-ed25519 KEY").contains("restrict,port-forwarding,permitlisten=\"127.0.0.1:8443\",permitopen=\"127.0.0.1:1\" ssh-ed25519 KEY"))
    }

    @Test func theServerAnswersAndASocketTalksBack() async throws {
        let server = try WebServer(port: 0) { request in
            guard request.path == "/socket" else { return .response(WebResponse(200, Data(request.body.reversed()))) }
            return .socket { socket in while let data = await socket.receive() { guard await socket.send(data) else { return } } }
        }
        let port = try await server.start()
        defer { server.stop() }
        var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(port)/")))
        request.httpMethod = "POST"
        request.httpBody = Data("abc".utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        #expect(String(decoding: data, as: UTF8.self) == "cba")
        let task = URLSession.shared.webSocketTask(with: try #require(URL(string: "ws://127.0.0.1:\(port)/socket")))
        task.resume()
        defer { task.cancel() }
        let long = String(repeating: "giỏ hàng ", count: 9000)
        for text in ["hi", long] {
            try await task.send(.string(text))
            guard case .string(let answer) = try await task.receive() else { continue }
            #expect(answer == text)
        }
    }
}
