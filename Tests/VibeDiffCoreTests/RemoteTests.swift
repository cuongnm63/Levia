import CryptoKit
import Foundation
import Testing
import VibeDiffTestSupport
@testable import VibeDiffCore

struct RemoteTests {
    private let noon = Date(timeIntervalSince1970: 1_800_000_000)
    private let host = "diff.example.com"

    private func paired(_ login: RemoteLogin, _ key: P256.Signing.PrivateKey) async throws -> String {
        let code = await login.startPairing(at: noon)
        let request = try #require(await login.pair(code: code, key: key.publicKey.x963Representation, name: "Safari on iPhone", at: noon))
        await login.answer(request.id, isAllowed: true, at: noon)
        return request.id
    }

    private func logIn(_ login: RemoteLogin, _ id: String, _ key: P256.Signing.PrivateKey, pin: String? = nil, at now: Date) async throws -> RemoteLogin.Answer {
        let challenge = await login.challenge(at: now)
        let signature = try key.signature(for: RemoteLogin.text(challenge, host: host)).rawRepresentation
        return await login.logIn(device: id, challenge: challenge, signature: signature, pin: pin, host: host, at: now)
    }

    @Test func aPictureIsKeptForADay() throws {
        let folder = try TemporaryFolder(), pictures = RemotePictures(folder: folder.url.appending(path: "p"))
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1])
        let name = try #require(try pictures.keep(png)), path = try #require(pictures.path(of: name))
        #expect(try Data(contentsOf: URL(filePath: path)) == png && path.hasSuffix(".png"))
        #expect(try pictures.keep(Data("<svg>".utf8)) == nil)
        #expect(try pictures.keep(png + Data(count: 4 << 20)) == nil)
        #expect(pictures.path(of: "../\(name)") == nil && pictures.path(of: "\(UUID().uuidString).png") == nil)
        let next = try #require(try pictures.keep(Data([0xFF, 0xD8, 0xFF, 0]), at: .now + 90_000))
        #expect(pictures.path(of: name) == nil && pictures.path(of: next)?.hasSuffix(".jpg") == true)
        #expect(RemotePictures.marks(in: "a[Image#1]b[Image#12][Image]") == ["[Image#1]", "[Image#12]"])
    }

    @Test func aPhoneIsPairedOnlyWithTheCodeAndTheUsersWord() async throws {
        let login = RemoteLogin(state: RemoteLoginState()) { _ in }, key = P256.Signing.PrivateKey(), mine = key.publicKey.x963Representation
        #expect(await login.pair(code: "ABCDEFGH", key: mine, name: "", at: noon) == nil)
        let code = await login.startPairing(at: noon)
        #expect(await login.pair(code: code, key: Data([1, 2]), name: "", at: noon) == nil)
        #expect(await login.pair(code: code, key: mine, name: "", at: noon + 601) == nil)
        let typed = code.prefix(4).lowercased() + " " + code.suffix(4)
        let request = try #require(await login.pair(code: typed, key: mine, name: "Safari on iPhone", at: noon))
        #expect(await login.pairing(request.id) == .waiting)
        // Good for one phone.
        #expect(await login.pair(code: code, key: mine, name: "", at: noon) == nil)
        #expect(await login.devices().isEmpty)
        await login.answer(request.id, isAllowed: false, at: noon)
        #expect(await login.pairing(request.id) == .refused)
        #expect(await login.devices().isEmpty)
        let id = try await paired(login, key)
        #expect(await login.pairing(id) == .accepted)
    }

    @Test func aCodeCannotBeGuessed() async {
        let login = RemoteLogin(state: RemoteLoginState()) { _ in }, key = P256.Signing.PrivateKey().publicKey.x963Representation
        let code = await login.startPairing(at: noon)
        for _ in 0..<RemoteLogin.wrongCodes { _ = await login.pair(code: "00000000", key: key, name: "", at: noon) }
        #expect(await login.pair(code: code, key: key, name: "", at: noon) == nil)
    }

    @Test func onlyThePhonesOwnKeyLetsItIn() async throws {
        let login = RemoteLogin(state: RemoteLoginState()) { _ in }, key = P256.Signing.PrivateKey(), id = try await paired(login, key)
        #expect(try await logIn(login, id, P256.Signing.PrivateKey(), at: noon) == .refused)
        #expect(try await logIn(login, "another", key, at: noon) == .unknown)
        let challenge = await login.challenge(at: noon), signature = try key.signature(for: RemoteLogin.text(challenge, host: host)).rawRepresentation
        #expect(await login.logIn(device: id, challenge: challenge, signature: signature, pin: nil, host: "evil.example", at: noon) == .refused)
        #expect(await login.logIn(device: id, challenge: challenge, signature: signature, pin: nil, host: host, at: noon + 61) == .refused)
        guard case .accepted(let session) = await login.logIn(device: id, challenge: challenge, signature: signature, pin: nil, host: host, at: noon) else {
            Issue.record("the right key was refused")
            return
        }
        #expect(await login.logIn(device: id, challenge: challenge, signature: signature, pin: nil, host: host, at: noon) == .refused)
        #expect(await login.device(session: session, at: noon)?.id == id)
        #expect(await login.device(session: session + "x", at: noon) == nil)
        await login.remove(id)
        #expect(await login.device(session: session, at: noon) == nil)
        #expect(try await logIn(login, id, key, at: noon) == .unknown)
    }

    @Test func aPINIsAskedForAndItsTriesAreCounted() async throws {
        let login = RemoteLogin(state: RemoteLoginState()) { _ in }, key = P256.Signing.PrivateKey(), id = try await paired(login, key)
        guard case .accepted(let before) = try await logIn(login, id, key, at: noon) else { return }
        await login.setPIN("482913")
        #expect(await login.device(session: before, at: noon) == nil)
        #expect(try await logIn(login, id, key, at: noon) == .needsPIN(isWrong: false))
        guard case .accepted(let session) = try await logIn(login, id, key, pin: "482913", at: noon) else {
            Issue.record("the right PIN was refused")
            return
        }
        #expect(await login.device(session: session, at: noon + 600) != nil)
        #expect(await login.device(session: session, at: noon + 600 + RemoteLogin.idleWithPIN) == nil)
        for _ in 0..<RemoteLogin.freeTries { #expect(try await logIn(login, id, key, pin: "000000", at: noon) == .needsPIN(isWrong: true)) }
        #expect(try await logIn(login, id, key, pin: "482913", at: noon) == .wait(seconds: 60))
        guard case .accepted = try await logIn(login, id, key, pin: "482913", at: noon + 61) else {
            Issue.record("still kept out after the wait")
            return
        }
        #expect(RemoteLogin.isPIN("012345") && !RemoteLogin.isPIN("12345") && !RemoteLogin.isPIN("12345a"))
    }

    @Test func pairedPhonesOutliveTheApp() async throws {
        let login = RemoteLogin(state: RemoteLoginState()) { _ in }, key = P256.Signing.PrivateKey(), id = try await paired(login, key)
        let kept = try PropertyListDecoder().decode(RemoteLoginState.self, from: PropertyListEncoder().encode(await login.state))
        guard case .accepted = try await logIn(RemoteLogin(state: kept) { _ in }, id, key, at: noon) else {
            Issue.record("the phone has to be paired again")
            return
        }
    }

    @Test func theManifestCarriesOnlyACode() {
        func start(_ code: String?) -> JSONValue? { (try? JSONDecoder().decode(JSONValue.self, from: WebPage.manifest(code: code).body))?["start_url"] }
        #expect(start("K7QF2M9X") == .string("/?pair=K7QF2M9X"))
        #expect(start("a\"b") == .string("/"))
        #expect(start(nil) == .string("/"))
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
        for match in text.matches(of: /(?:src|href)="(\/[^"]+)"/) where match.1 != "/remote.webmanifest" { #expect(WebPage.file(String(match.1)) != nil, "\(match.1)") }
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

    @MainActor @Test func tailscaleSaysTheNameOrWhatIsMissing() {
        func host(_ state: String, _ more: String = "") -> String? { try? RemoteTunnel.tailnetHost(Data("{\"BackendState\":\"\(state)\"\(more)}".utf8)) }
        let name = ",\"Self\":{\"DNSName\":\"Mac.tail1234.ts.net.\"}", certificate = ",\"CertDomains\":[\"mac.tail1234.ts.net\"]"
        #expect(host("Running", name + certificate) == "mac.tail1234.ts.net")
        #expect(host("Running", name) == nil)
        #expect(host("Running", name + ",\"CertDomains\":null") == nil)
        #expect(host("Stopped", name + certificate) == nil)
        #expect(host("NeedsLogin") == nil)
        #expect((try? RemoteTunnel.tailnetHost(Data())) == nil)
        #expect(host("Running", ",\"Self\":{\"DNSName\":\"a b.ts.net\"},\"CertDomains\":[\"a b.ts.net\"]") == nil)
    }

    @MainActor @Test func tailscaleServesUntilItIsTurnedOff() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vibediff-tailscale-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let program = folder.appending(path: "tailscale"), log = folder.appending(path: "log")
        try """
        #!/bin/sh
        echo "$TAILSCALE_BE_CLI $*" >> '\(log.path)'
        [ "$1" = status ] && echo '{"BackendState":"Running","Self":{"DNSName":"mac.tail1234.ts.net."},"CertDomains":["mac.tail1234.ts.net"]}' && exit
        exec sleep 30
        """.write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        let tunnel = RemoteTunnel(folder: folder.appending(path: "new"), findTailscale: { program })
        var asked: [String] = []
        tunnel.reaches = { host, _ in
            asked.append(host)
            // The program has to have started.
            for _ in 0..<100 where (try? String(contentsOf: log, encoding: .utf8))?.contains("serve") != true { try? await Task.sleep(for: .milliseconds(50)) }
            return true
        }
        tunnel.start(.tailscale, webPort: 47820)
        for _ in 0..<200 where tunnel.state != .connected { try await Task.sleep(for: .milliseconds(50)) }
        #expect(tunnel.state == .connected && tunnel.host == "mac.tail1234.ts.net" && asked == ["mac.tail1234.ts.net"])
        #expect(try String(contentsOf: log, encoding: .utf8) == "1 status --json --peers=false\n1 serve --https=443 http://127.0.0.1:47820\n")
        // For the next start, should this one not end as it should.
        #expect(try Int(String(contentsOf: folder.appending(path: "new/processes"), encoding: .utf8)) != nil)
        tunnel.stop()
        #expect(tunnel.state == .off && tunnel.host == nil)
    }

    @MainActor @Test func theTokenIsFoundInTheCommandAroundIt() {
        let token = Data("{\"a\":\"account\",\"t\":\"tunnel\",\"s\":\"c2VjcmV0\"}".utf8).base64EncodedString()
        #expect(RemoteTunnel.tunnelToken(in: " \(token)\n") == token)
        #expect(RemoteTunnel.tunnelToken(in: "brew install cloudflared && sudo cloudflared service install \(token)") == token)
        #expect(RemoteTunnel.tunnelToken(in: "invented-token") == nil)
        #expect(RemoteTunnel.tunnelToken(in: Data("{\"alg\":\"none\",\"typ\":\"JWT\"}".utf8).base64EncodedString()) == nil)
    }

    @MainActor @Test func theTokenOfATunnelIsNoArgument() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vibediff-cloudflare-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let program = folder.appending(path: "cloudflared"), log = folder.appending(path: "log")
        try "#!/bin/sh\necho \"$TUNNEL_TOKEN $HOME $*\" > '\(log.path)'\nexec sleep 30\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        let own = folder.appending(path: "new"), tunnel = RemoteTunnel(folder: own, findTailscale: { nil })
        tunnel.findCloudflared = { program }
        tunnel.reaches = { _, _ in
            for _ in 0..<100 where !FileManager.default.fileExists(atPath: log.path) { try? await Task.sleep(for: .milliseconds(50)) }
            return true
        }
        func state(_ port: UInt16) async throws -> RemoteTunnel.State {
            tunnel.start(.cloudflare(domain: "diff.example.com"), webPort: port)
            for _ in 0..<200 where tunnel.state == .connecting { try await Task.sleep(for: .milliseconds(50)) }
            return tunnel.state
        }
        #expect(try await state(RemoteTunnel.pagePort) == .failed("Set the token of the tunnel first."))
        tunnel.cloudflareToken = { "invented" }
        #expect(try await state(5000) != .connected)
        #expect(try await state(RemoteTunnel.pagePort) == .connected && tunnel.host == "diff.example.com")
        #expect(try String(contentsOf: log, encoding: .utf8) == "invented \(own.path) \(RemoteTunnel.cloudflareArguments(folder: own).joined(separator: " "))\n")
        tunnel.stop()

        try "#!/bin/sh\necho 'The token is not valid.' >&2\necho \"See 'cloudflared tunnel run --help'.\" >&2\nexit 1\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        tunnel.reaches = { _, _ in
            try? await Task.sleep(for: .milliseconds(500))
            return false
        }
        #expect(try await state(RemoteTunnel.pagePort) == .failed("cloudflared ended: The token is not valid."))
        tunnel.stop()
    }

    @Test func whatIsSentIsPacked() throws {
        let long = Data(String(repeating: "giỏ hàng ", count: 9000).utf8), hello = Data([0xF2, 0x48, 0xCD, 0xC9, 0xC9, 0x07, 0x00])
        for data in [long, Data(), Data("a".utf8), Data((0..<70_000).map { _ in UInt8.random(in: 0...255) })] {
            let small = try #require(Deflate.message(data))
            #expect(Deflate.unpack(message: small, limit: 1 << 20) == data)
        }
        #expect(try #require(Deflate.message(long)).count < long.count / 20)
        // The example of RFC 7692.
        #expect(Deflate.unpack(message: hello, limit: 5) == Data("Hello".utf8) && Deflate.unpack(message: hello, limit: 4) == nil)
        #expect(Deflate.unpack(message: Data([0xFF, 0xFF, 0xFF]), limit: 100) == nil)
        #expect(Deflate.unpack(message: try #require(Deflate.message(Data(count: 5 << 20))), limit: 4 << 20) == nil)

        func request(_ line: String) throws -> WebRequest { try #require(WebRequest(head: Data("GET / HTTP/1.1\r\n\(line)".utf8))) }
        #expect(try request("Sec-WebSocket-Extensions: permessage-deflate; client_max_window_bits").packsMessages)
        #expect(try !request("Sec-WebSocket-Extensions: permessage-deflate; server_max_window_bits=10").packsMessages && !request("Host: a").packsMessages)
        let page = try #require(WebPage.file("/remote.js")), packed = page.packed(for: try request("Accept-Encoding: gzip, deflate, br"))
        #expect(packed.body.starts(with: [0x1F, 0x8B]) && packed.body.count < page.body.count / 2 && packed.headers.contains { $0 == ("Content-Encoding", "gzip") })
        for line in ["Accept-Encoding: gzip;q=0, br", "Host: a"] { #expect(page.packed(for: try request(line)).body == page.body) }
        #expect(WebPage.file("/remote.png")?.packed(for: try request("Accept-Encoding: gzip")).headers.contains { $0.0 == "Content-Encoding" } == false)

        var bytes = Data([0xC1, 0x87, 0, 0, 0, 0]) + hello
        var same = bytes
        #expect(throws: WebFrame.Broken.self) { try WebFrame.take(from: &same) }
        #expect(try WebFrame.take(from: &bytes, mayBePacked: true) == WebFrame(isPacked: true, code: .text, payload: hello))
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
        request.httpBody = Data(String(repeating: "abc", count: 9000).utf8)
        let (much, answer) = try await URLSession.shared.data(for: request)
        #expect(much.count == 27_000 && much.starts(with: Data("cba".utf8)) && (answer as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Encoding") == "gzip")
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
