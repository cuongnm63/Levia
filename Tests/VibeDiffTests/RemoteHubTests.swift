import AppKit
import Foundation
import Testing
@testable import VibeDiff
@testable import VibeDiffCore

struct RemoteHubTests {
    private func hub(_ storage: MemoryStorage = MemoryStorage()) -> RemoteHub {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vibediff-remote-\(UUID().uuidString)")
        let hub = RemoteHub(storage: storage, tunnel: RemoteTunnel(folder: folder, findTailscale: { nil }))
        hub.way = .server
        return hub
    }

    private func status(_ hub: RemoteHub, _ head: String) async -> Int? {
        guard let request = WebRequest(head: Data(head.replacing("\n", with: "\r\n").utf8)), case .response(let answer) = await hub.answer(request) else { return nil }
        return answer.status
    }

    @Test func onlyItsOwnPageGetsAnAnswer() async throws {
        let hub = hub()
        hub.setPlace(domain: "diff.example.com", server: "203.0.113.7")
        let own = "Host: diff.example.com\nOrigin: https://diff.example.com"
        #expect(await status(hub, "GET / HTTP/1.1\nHost: diff.example.com") == 200)
        #expect(await status(hub, "GET / HTTP/1.1\nHost: evil.example") == 421)
        #expect(await status(hub, "GET / HTTP/1.1") == 421)
        #expect(await status(hub, "GET / HTTP/1.1\nHost: diff.example.com\nX-Forwarded-Proto: http") == 301)
        #expect(await status(hub, "GET / HTTP/1.1\nHost: diff.example.com\nX-Forwarded-Proto: https") == 200)
        #expect(await status(hub, "GET /api/session HTTP/1.1\nHost: diff.example.com") == 401)
        #expect(await status(hub, "GET /api/socket HTTP/1.1\n" + own) == 401)
        #expect(await status(hub, "GET /api/socket HTTP/1.1\nHost: diff.example.com\nOrigin: https://evil.example") == 403)
        #expect(await status(hub, "POST /api/login HTTP/1.1\nHost: diff.example.com\nOrigin: https://evil.example") == 403)
        #expect(await status(hub, "POST /api/login HTTP/1.1\n" + own) == 400)
        #expect(await status(hub, "POST /api/pair HTTP/1.1\nHost: diff.example.com\nOrigin: https://evil.example") == 403)
        #expect(await status(hub, "GET /api/pair HTTP/1.1\nHost: diff.example.com") == 404)
        _ = await hub.login.startPairing()
        #expect(await status(hub, "GET /api/pair HTTP/1.1\nHost: diff.example.com") == 204)
    }

    @Test func itStaysOffWithoutAnAddress() async {
        let storage = MemoryStorage(), hub = hub(storage)
        hub.setPlace(domain: "diff", server: "")
        await hub.turn(on: true)
        #expect(!hub.isOn && hub.problem != nil && hub.webPort == 0)
    }

    @Test func aTunnelNeedsAnAddressAndAToken() async {
        let hub = hub()
        hub.way = .cloudflare
        #expect(!hub.isComplete)
        hub.setPlace(domain: "diff.example.com", server: "")
        // Not looked for, so that no test reads the keychain.
        #expect(!hub.isComplete && !hub.hasToken && hub.domain == "diff.example.com")
        await #expect(throws: GitError.self) { try await hub.saveToken("eyJ-not-a-token") }
    }

    @Test func aPhoneChangesTheGroupsOfTheMac() throws {
        let hub = hub(), recent = RecentProjects(storage: MemoryStorage())
        recent.add([.init(path: "/tmp/coffee", openedAt: nil), .init(path: "/tmp/tea", openedAt: nil)])
        hub.recent = { recent }
        try hub.setGroup(" Drinks ", of: "/tmp/coffee")
        try hub.setGroup("Drinks", of: "/tmp/tea")
        #expect(recent.groups == ["/tmp/coffee": "Drinks", "/tmp/tea": "Drinks"])
        try hub.setGroup(nil, of: "/tmp/tea")
        try hub.renameGroup("Drinks", to: "Caf\u{E9}")
        #expect(recent.groups == ["/tmp/coffee": "Caf\u{E9}"])
        #expect(throws: GitError.self) { try hub.setGroup("Drinks", of: "/tmp/elsewhere") }
        #expect(throws: GitError.self) { try hub.setGroup("  ", of: "/tmp/tea") }
        #expect(throws: GitError.self) { try hub.renameGroup("Drinks", to: "Tea") }
        try hub.renameGroup("Caf\u{E9}", to: nil)
        #expect(recent.groups.isEmpty)
    }

    @Test func withTailscaleNoOtherNameCounts() async {
        let hub = hub()
        hub.setPlace(domain: "diff.example.com", server: "203.0.113.7")
        hub.way = .tailscale
        #expect(hub.domain.isEmpty && !hub.isServing)
        #expect(await status(hub, "GET / HTTP/1.1\nHost: diff.example.com") == 421)
    }

    @Test func aBrowserIsNamedAfterWhatItSays() {
        #expect(RemoteHub.deviceName("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Version/18.0 Mobile/15E148 Safari/604.1") == "Safari on iPhone")
        #expect(RemoteHub.deviceName("Mozilla/5.0 (Windows NT 10.0) AppleWebKit/537.36 Chrome/130.0 Safari/537.36 Edg/130.0") == "Edge on Windows")
        #expect(RemoteHub.deviceName("") == "Browser")
    }

    @Test func aDiffIsCutWhereItsLookChanges() throws {
        let diff = FileDiff(old: TextLines("let a = 1\nlet b = 2\n"), new: TextLines("let a = 1\nlet b = 3\n"), hunks: [Hunk(old: 1..<2, new: 1..<2)])
        let value = RemoteDiff.value(diff, path: "a.txt", oldPath: nil, isWhole: true)
        #expect(value["added"] == .number(1) && value["removed"] == .number(1))
        guard case .array(let rows)? = value["rows"] else { return }
        #expect(rows.count == 3)
        #expect(rows.last == .array([.string("a"), .number(2), .array([.string("let b = "), .array([.string("3"), .number(0), .bool(true)])])]))
    }

    @Test func aTerminalIsSentOnceAndThenOnlyWhatChanged() throws {
        let view = ProjectTerminalView(frame: NSRect(x: 0, y: 0, width: 600, height: 300), font: .monospacedSystemFont(ofSize: 12, weight: .regular), options: .default)
        view.feed(text: "one\r\n\u{1B}[31mtwo\u{1B}[0m")
        var feed = ScreenFeed()
        let start = feed.next(view), first = try #require(start)
        #expect(first["new"] == .bool(true))
        let same = feed.next(view)
        #expect(same == nil)
        view.feed(text: "!")
        let change = feed.next(view), second = try #require(change)
        guard case .array(let rows)? = second["rows"] else { return }
        #expect(second["new"] == nil && rows.count == 1)
    }

    @Test func aTerminalComesBackToItsSize() {
        let view = ProjectTerminalView(frame: NSRect(x: 0, y: 0, width: 600, height: 300), font: .monospacedSystemFont(ofSize: 12, weight: .regular), options: .default)
        let host = NSView(frame: view.frame)
        view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(view)
        view.paneEdges = [view.trailingAnchor.constraint(equalTo: host.trailingAnchor), view.bottomAnchor.constraint(equalTo: host.bottomAnchor)]
        NSLayoutConstraint.activate([view.topAnchor.constraint(equalTo: host.topAnchor), view.leadingAnchor.constraint(equalTo: host.leadingAnchor)] + view.paneEdges)
        host.layoutSubtreeIfNeeded()
        let before = view.terminalDimensions, one = NSObject(), other = NSObject()
        view.lend(to: ObjectIdentifier(one), cols: 40, rows: 30)
        #expect(view.terminalDimensions.cols == 40 && view.terminalDimensions.rows == 30)
        view.takeBack(from: ObjectIdentifier(other))
        #expect(view.terminalDimensions.cols == 40)
        view.takeBack(from: ObjectIdentifier(one))
        #expect(view.terminalDimensions == before)
    }
}
